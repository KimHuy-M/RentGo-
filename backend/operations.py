"""Release 1 rental operations. All writes share the request transaction."""
from backend.app import app, db, user, booking, transition, require, Body, digest, hasher
from fastapi import Depends, HTTPException, Response, UploadFile, File
from pydantic import Field, AwareDatetime, SecretStr
from typing import Literal
from datetime import timedelta
from decimal import Decimal, ROUND_HALF_UP
from uuid import UUID
import io, logging, secrets, warnings
from PIL import Image
from pypdf import PdfReader
from psycopg.types.json import Jsonb

class Note(Body):
    reason:str=Field(min_length=3,max_length=1500,pattern=r'\S')
def admin(u): require('admin' in u['roles'])
def owner(b,u): require(b['owner_id']==u['id'] and 'owner' in u['roles'])
def visible(b,u): require(u['id'] in (b['customer'],b['owner_id']) or 'admin' in u['roles'])
def event(c,i,actor,kind,note):
    c.execute('INSERT INTO booking_event(booking_id,actor,kind,reason) VALUES(%s,%s,%s,%s)',(i,actor,kind,note))
def notify(c,p,i,msg):
    c.execute('INSERT INTO notification(recipient,body,link) VALUES(%s,%s,%s)',(p,msg,'/bookings/'+str(i)))
def deadline(b): return b['pickup']+timedelta(minutes=b['grace_minutes'])
def due(c,i):
    return c.execute('SELECT net_due FROM rental_balance WHERE id=%s',(i,)).fetchone()['net_due']
def live(b,*states): require(b['status'] in states,'Wrong booking state',409)
def access(c,p,actor,lock,why):
    require(c.execute('UPDATE account SET locked=%s WHERE id=%s',(lock,p)).rowcount,'Account missing',404)
    c.execute('DELETE FROM session_token WHERE person=%s',(p,))
    c.execute('INSERT INTO access_event(person,actor,action,reason) VALUES(%s,%s,%s,%s)',(p,actor,'lock' if lock else 'unlock',why))
class Access(Note):
    locked:bool
@app.put('/api/admin/accounts/{p}/access')
def manage(p:UUID,x:Access,u=Depends(user),c=Depends(db)):
    admin(u);require(p!=u['id'])
    access(c,p,u['id'],x.locked,x.reason)
    return {'locked':x.locked}

def check_deadline(c,i):
    """ST-06 at the pickup deadline (R01: lock if a cancellation fee is unpaid), otherwise reconfirmation reminders."""
    b=booking(c,i)
    if b['clock']>=deadline(b):
        if b['status']=='ST-02':
            require(c.execute("UPDATE cancellation SET state='expired' WHERE booking_id=%s AND state='pending'",(i,)).rowcount,'Missing pending fee',409)
            access(c,b['customer'],None,True,'Unpaid cancellation '+str(i))
        transition(c,b,{'id':None},'ST-06','Pickup deadline expired')
    elif b['status']=='ST-01':
        for kind,minutes,p in [('Please reconfirm pickup',120,b['customer']),('Reconfirmation missed',30,b['owner_id'])]:
            if b['clock']<b['pickup']-timedelta(minutes=minutes):continue
            if c.execute("SELECT 1 FROM reminder WHERE booking_id=%s AND pickup=%s AND kind='confirmed'",(i,b['pickup'])).fetchone():continue
            if c.execute('INSERT INTO reminder VALUES(%s,%s,%s) ON CONFLICT DO NOTHING',(i,kind,b['pickup'])).rowcount:
                notify(c,p,i,kind);event(c,i,None,kind,None)
def tick(c):
    rows=c.execute("""SELECT id FROM booking WHERE status IN ('ST-01','ST-02')
        AND pickup<=now()+interval '2 hours' ORDER BY id FOR UPDATE SKIP LOCKED""").fetchall()
    for row in rows:
        # A savepoint per booking: one inconsistent booking is logged and skipped instead of blocking the rest.
        try:
            with c.transaction():
                check_deadline(c,row['id'])
        except Exception:
            logging.getLogger('rentgo.worker').exception('Deadline check failed for booking %s',row['id'])
    c.execute('DELETE FROM recovery WHERE expires<=now()')
    c.execute('DELETE FROM session_token WHERE expires<=now()')
    c.execute('DELETE FROM throttle WHERE started<now()-interval \'1 day\'')
    c.execute("""WITH expired AS (UPDATE document SET deleted_at=now() WHERE delete_after<=now() AND hold IS FALSE AND deleted_at IS NULL
        AND NOT EXISTS(SELECT FROM support_case s WHERE s.booking_id=document.booking_id AND s.state<>'closed') RETURNING id)
        DELETE FROM private_file WHERE document_id IN (SELECT id FROM expired)""")
@app.post('/api/bookings/{i}/reconfirm')
def confirm(i:UUID,u=Depends(user),c=Depends(db)):
    b=booking(c,i);require(b['customer']==u['id']);live(b,'ST-01')
    require(b['clock']<deadline(b),'Expired',409)
    if c.execute("INSERT INTO reminder VALUES(%s,'confirmed',%s) ON CONFLICT DO NOTHING",(i,b['pickup'])).rowcount:
        event(c,i,u['id'],'confirmed',None);notify(c,b['owner_id'],i,'Pickup confirmed')
class Grace(Note):
    minutes:int=Field(ge=1)
@app.post('/api/bookings/{i}/grace-request')
def request_grace(i:UUID,x:Grace,u=Depends(user),c=Depends(db)):
    b=booking(c,i)
    require(u['id']==b['customer'])
    live(b,'ST-01')
    require(x.minutes<=120,'Ask the Owner about a longer exception',409)
    require(b['clock']<deadline(b) and b['grace_minutes']<x.minutes<(b['dropoff']-b['pickup']).total_seconds()/60,'Invalid grace',409)
    event(c,i,u['id'],'customer_grace_request',str(x.minutes)+' '+x.reason)
    notify(c,b['owner_id'],i,f'Customer requests {x.minutes} minutes of pickup grace. Open Rentals to adjust grace if approved.')
    return {'pending_owner':True}

@app.post('/api/bookings/{i}/grace')
def grace(i:UUID,x:Grace,u=Depends(user),c=Depends(db)):
    b=booking(c,i);live(b,'ST-01')
    require(b['clock']<deadline(b) and b['grace_minutes']<x.minutes<(b['dropoff']-b['pickup']).total_seconds()/60,'Invalid grace',409)
    if x.minutes>120 and 'admin' not in u['roles']:
        owner(b,u);event(c,i,u['id'],'grace_request',str(x.minutes)+' '+x.reason)
        return {'pending_admin':True}
    if x.minutes>120:
        admin(u)
        require(c.execute("SELECT 1 FROM booking_event WHERE booking_id=%s AND actor=%s AND kind='grace_request' AND split_part(reason,' ',1)=%s",(i,b['owner_id'],str(x.minutes))).fetchone(),'Owner request required',409)
    else:owner(b,u)
    c.execute('UPDATE booking SET grace_minutes=%s,grace_admin=%s WHERE id=%s',(x.minutes,u['id'] if x.minutes>120 else None,i))
    return transition(c,b,u,b['status'],'Grace updated',x.reason)
@app.get('/api/bookings/{i}/cancellation-quote')
def quote(i:UUID,u=Depends(user),c=Depends(db)):
    b = booking(c,i)
    visible(b,u)

    return {
        'fee': str(
            (b['total'] * b['fee_percent'] / 100)
            .quantize(Decimal('.01'), rounding=ROUND_HALF_UP)
        ),
        # P01 Option B: requests are allowed until the effective pickup deadline, even inside 24 hours.
        'eligible': b['status'] == 'ST-01' and b['clock'] < deadline(b)
    }
@app.get('/api/bookings/{i}/timeline')
def timeline(i:UUID,u=Depends(user),c=Depends(db)):
    b=booking(c,i);visible(b,u)
    return c.execute("SELECT kind,at_time,after_data,CASE WHEN kind IN ('customer_grace_request','grace_request') THEN reason END AS request_detail FROM booking_event WHERE booking_id=%s ORDER BY id",(i,)).fetchall()

def inspect_file(data):
    try:
        if data.startswith(b'%PDF-'):
            pdf=PdfReader(io.BytesIO(data),strict=True)
            if pdf.is_encrypted or not 1<=len(pdf.pages)<=5:raise ValueError()
            return 'application/pdf',len(pdf.pages)
        with warnings.catch_warnings():
            warnings.simplefilter('error',Image.DecompressionBombWarning)
            with Image.open(io.BytesIO(data)) as im:
                mime={'PNG':'image/png','JPEG':'image/jpeg'}[im.format];im.verify()
            with Image.open(io.BytesIO(data)) as im:im.load()
            return mime,None
    except Exception:raise HTTPException(422,'Use a valid JPEG, PNG or unencrypted PDF of up to five pages')
def doc_access(c,b,u):
    if u['id'] in (b['customer'],b['owner_id']):return True
    return 'admin' in u['roles'] and bool(c.execute('SELECT 1 FROM support_case WHERE booking_id=%s AND handler=%s',(b['id'],u['id'])).fetchone())
@app.post('/api/bookings/{i}/documents')
def upload(i:UUID,kind:str,reason:str='',file:UploadFile=File(...),u=Depends(user),c=Depends(db)):
    data=file.file.read(10485761);require(len(data)<=10485760,'File exceeds 10 MB',413)
    mime,pages=inspect_file(data);require(file.content_type==mime,'Incorrect content type',422)
    b=booking(c,i);require(u['id'] in (b['customer'],b['owner_id']));live(b,'ST-01','ST-03')
    require(0<len(kind.strip())<=64 and (u['id']==b['customer'] or reason.strip()),'Kind and owner evidence reason required',422)
    d=c.execute('INSERT INTO document(booking_id,uploader,kind,object_key,mime,bytes,pages) VALUES(%s,%s,%s,%s,%s,%s,%s) RETURNING id',(i,u['id'],kind,secrets.token_hex(24),mime,len(data),pages)).fetchone()['id']
    c.execute('INSERT INTO private_file VALUES(%s,%s)',(d,data))
    event(c,i,u['id'],'Document added '+str(d),reason)
    return {'id':d}
@app.get('/api/bookings/{i}/documents')
def documents(i:UUID,u=Depends(user),c=Depends(db)):
    require(doc_access(c,booking(c,i),u))
    return c.execute('SELECT id,kind,mime,created_at FROM document WHERE booking_id=%s AND deleted_at IS NULL ORDER BY created_at DESC',(i,)).fetchall()
@app.get('/api/bookings/{i}/documents/{d}')
def download(i:UUID,d:UUID,u=Depends(user),c=Depends(db)):
    b=booking(c,i)
    row=c.execute('SELECT mime FROM document WHERE id=%s AND booking_id=%s AND deleted_at IS NULL',(d,i)).fetchone()
    require(row,'Missing file',404);ok=doc_access(c,b,u)
    c.execute('INSERT INTO download_log(document_id,actor,allowed) VALUES(%s,%s,%s)',(d,u['id'],ok))
    if not ok:return Response(status_code=403)
    data=c.execute('SELECT body FROM private_file WHERE document_id=%s',(d,)).fetchone()
    require(data,'Missing content',404)
    return Response(bytes(data['body']),media_type=row['mime'],headers={'Content-Disposition':'attachment','Cache-Control':'no-store','X-Content-Type-Options':'nosniff'})

class Cash(Note):
    kind:Literal['received','refunded','damage_charge','late_charge']
    amount:Decimal=Field(gt=0,max_digits=12,decimal_places=2)
    replaces:int|None=None
def record(c,b,u,kind,amount,reason):
    i=b['id'];balance=due(c,i)
    if kind=='received':require(amount<=balance,'Exceeds outstanding amount',409)
    if kind=='refunded':require(amount<=-balance,'Exceeds refund due',409)
    c.execute('INSERT INTO ledger(booking_id,actor,kind,amount,reason) VALUES(%s,%s,%s,%s,%s)',(i,u['id'],kind,amount,reason))
    event(c,i,u['id'],kind+' '+str(amount),reason)
@app.post('/api/bookings/{i}/cash')
def cash(i:UUID,x:Cash,u=Depends(user),c=Depends(db)):
    b=booking(c,i);owner(b,u);live(b,'ST-03','ST-04')
    if x.replaces is not None:
        require(c.execute('INSERT INTO ledger(booking_id,actor,kind,amount,reason,reverses) SELECT booking_id,%s,kind,amount,%s,id FROM ledger WHERE id=%s AND booking_id=%s AND kind=%s AND reverses IS NULL',(u['id'],x.reason,x.replaces,i,x.kind)).rowcount,'Invalid correction',409)
    record(c,b,u,x.kind,x.amount,x.reason);notify(c,b['customer'],i,'Cash record updated')
    return {'net_due':str(due(c,i))}
@app.get('/api/bookings/{i}/cash')
def receipts(i:UUID,u=Depends(user),c=Depends(db)):
    b=booking(c,i);visible(b,u)
    return c.execute('SELECT * FROM ledger WHERE booking_id=%s ORDER BY id',(i,)).fetchall()
class Exchange(Note):
    original:Literal['NID','passport']
    verified:Literal[True]
    condition:str=Field(min_length=2)
    cash:Decimal=Field(ge=0,max_digits=12,decimal_places=2)
    partial_agreement:str=''
@app.post('/api/bookings/{i}/handover/{stage}')
def exchange(i:UUID,stage:Literal['pickup','return'],x:Exchange,u=Depends(user),c=Depends(db)):
    b=booking(c,i);owner(b,u)
    if stage=='pickup':
        live(b,'ST-01');require(b['pickup']<=b['clock']<deadline(b),'Outside pickup window',409)
        v=c.execute('SELECT category FROM vehicle WHERE id=%s FOR UPDATE',(b['vehicle_id'],)).fetchone()
        require(not c.execute("SELECT 1 FROM booking WHERE vehicle_id=%s AND status='ST-03'",(b['vehicle_id'],)).fetchone(),'Previous vehicle return outstanding',409)
        needed={x.original}|{r['kind'] for r in c.execute('SELECT kind FROM requirement WHERE vehicle_id=%s AND required',(b['vehicle_id'],))}
        if v['category']=='car':needed.add('license')
        have={r['kind'] for r in c.execute('SELECT kind FROM document WHERE booking_id=%s AND deleted_at IS NULL',(i,))}
        require(needed<=have,'Missing required documents',409)
    else:
        live(b,'ST-03')
        require(c.execute("SELECT 1 FROM handover WHERE booking_id=%s AND kind='pickup' AND original_kind=%s",(i,x.original)).fetchone(),'Return the original document',409)
    if x.cash:record(c,b,u,'received',x.cash,x.reason)
    balance=due(c,i)
    if stage=='pickup' and balance>0:
        require(x.partial_agreement.strip(),'Owner approval required',409)
        c.execute("INSERT INTO arrangement(booking_id,approved_by,kind,amount,agreement) VALUES(%s,%s,'partial pickup',%s,%s)",(i,u['id'],balance,x.partial_agreement))
    c.execute('INSERT INTO handover VALUES(%s,%s,%s,%s,true,%s,%s,now())',(i,stage,u['id'],x.condition,x.original,x.reason))
    return dict(transition(c,b,u,'ST-03' if stage=='pickup' else 'ST-04',stage,x.reason),net_due=str(balance))
class Change(Note):
    vehicle:UUID
    pickup:AwareDatetime
    dropoff:AwareDatetime
    channel:Literal['phone','Telegram']
    evidence:UUID
@app.post('/api/bookings/{i}/change')
def change(i:UUID,x:Change,u=Depends(user),c=Depends(db)):
    b=booking(c,i);owner(b,u);live(b,'ST-01','ST-03')
    active=b['status']=='ST-03'
    if active:require(x.vehicle==b['vehicle_id'] and x.pickup==b['pickup'] and x.dropoff>b['dropoff'],'Only extension allowed',409)
    else:require(b['clock']<deadline(b) and x.pickup>b['clock'],'Pickup expired',409)
    require(c.execute("SELECT 1 FROM document WHERE id=%s AND booking_id=%s AND kind='consent' AND deleted_at IS NULL",(x.evidence,i)).fetchone(),'Attach consent evidence',409)
    list(c.execute('SELECT id FROM vehicle WHERE id IN (%s,%s) ORDER BY id FOR UPDATE',(b['vehicle_id'],x.vehicle)))
    v = c.execute("""
    SELECT v.rate, f.percent
    FROM vehicle v
    JOIN fee_policy f ON f.vehicle_id = v.id
    WHERE v.id = %s
      AND v.owner_id = %s
      AND v.listing = 'published'
      AND v.operational = 'available'
      AND f.state = 'approved'
""", (x.vehicle, u['id'])).fetchone()
    require(v,'Vehicle unavailable',409)
    for kind,t in [('pickup',x.pickup),('return',x.dropoff)]:
        if active and kind=='pickup':continue
        require(c.execute("""SELECT 1 FROM hours WHERE vehicle_id=%s AND kind=%s AND weekday=extract(isodow FROM (%s AT TIME ZONE 'Asia/Phnom_Penh')) AND (%s AT TIME ZONE 'Asia/Phnom_Penh')::time BETWEEN opens AND closes""",(x.vehicle,kind,t,t)).fetchone(),'Outside hours',409)
    require(not c.execute("""SELECT 1 FROM closure WHERE vehicle_id=%s AND period && daterange((%s AT TIME ZONE 'Asia/Phnom_Penh')::date,(%s AT TIME ZONE 'Asia/Phnom_Penh')::date,'[]')""",(x.vehicle,b['dropoff'] if active else x.pickup,x.dropoff)).fetchone(),'Vehicle closure',409)
    same=x.vehicle==b['vehicle_id']
    rate=b['rate'] if same else v['rate']
    percent=b['fee_percent'] if same else v['percent']
    row=c.execute("""UPDATE booking SET vehicle_id=%s,pickup=%s,dropoff=%s,rate=%s,fee_percent=%s,long_rental_consent=%s,
        grace_minutes=CASE WHEN pickup=%s THEN grace_minutes ELSE 15 END,grace_admin=CASE WHEN pickup=%s THEN grace_admin END WHERE id=%s RETURNING total""",(x.vehicle,x.pickup,x.dropoff,rate,percent,str(x.evidence),x.pickup,x.pickup,i)).fetchone()
    transition(c,b,u,b['status'],'Rental changed',x.channel+' '+str(x.evidence)+' '+x.reason)
    return row
class Review(Body):
    stars:int=Field(ge=1,le=5)
    body:str=Field(max_length=2000)
@app.post('/api/bookings/{i}/review')
def review(i:UUID,x:Review,u=Depends(user),c=Depends(db)):
    b=booking(c,i);require(b['customer']==u['id']);live(b,'ST-04')
    c.execute('INSERT INTO review(booking_id,stars,body) VALUES(%s,%s,%s)',(i,x.stars,x.body))
    return {'published':True}
@app.get('/api/vehicles/{v}/reviews')
def reviews(v:UUID,c=Depends(db)):
    return c.execute('SELECT stars,body,r.created_at FROM review r JOIN booking b ON b.id=r.booking_id WHERE vehicle_id=%s AND NOT hidden',(v,)).fetchall()
class Report(Note):
    kind:Literal['refund','damage','unpaid','review','correction','other']
@app.post('/api/bookings/{i}/reports')
def report(i:UUID,x:Report,u=Depends(user),c=Depends(db)):
    b=booking(c,i);visible(b,u)
    if x.kind=='review':owner(b,u)
    return c.execute('INSERT INTO support_case(booking_id,review_id,reporter,kind,details) VALUES(%s,%s,%s,%s,%s) RETURNING id',(i,i if x.kind=='review' else None,u['id'],x.kind,x.reason)).fetchone()
@app.get('/api/reports')
def reports(u=Depends(user),c=Depends(db)):
    return c.execute('SELECT * FROM support_case WHERE reporter=%s OR %s ORDER BY id DESC',(u['id'],'admin' in u['roles'])).fetchall()
class Resolution(Note):
    channel:Literal['phone','Telegram','internal']
    close:bool=False
    hide_review:bool|None=None
@app.post('/api/admin/reports/{case_id}')
def resolve(case_id:int,x:Resolution,u=Depends(user),c=Depends(db)):
    admin(u)
    r=c.execute('SELECT * FROM support_case WHERE id=%s FOR UPDATE',(case_id,)).fetchone()
    require(r and r['state']!='closed','Case unavailable',409)
    if r['kind']=='refund' and x.close:require(x.channel!='internal','Record owner contact',409)
    if x.hide_review is not None:
        require(r['kind']=='review','Wrong case type',409)
        c.execute('UPDATE review SET hidden=%s WHERE booking_id=%s',(x.hide_review,r['booking_id']))
    c.execute('INSERT INTO case_note(case_id,actor,channel,notes) VALUES(%s,%s,%s,%s)',(case_id,u['id'],x.channel,x.reason))
    c.execute('UPDATE support_case SET handler=%s,state=%s,outcome=%s WHERE id=%s',(u['id'],'closed' if x.close else 'open',x.reason,case_id))
    if x.close and r['booking_id']:
        # P06: identity files stay at least 90 days after a dispute closes.
        c.execute("UPDATE document SET delete_after=greatest(delete_after,now()+interval '90 days') WHERE booking_id=%s AND delete_after IS NOT NULL AND deleted_at IS NULL",(r['booking_id'],))
    notify(c,r['reporter'],r['booking_id'],'Report updated')
    return {'closed':x.close}

import os, httpx, psycopg
from fastapi import Request
def limit(key):
    with psycopg.connect(os.environ['DATABASE_URL']) as conn:
        hits=conn.execute("""INSERT INTO rentgo.throttle AS t VALUES(%s,now(),1)
        ON CONFLICT(key) DO UPDATE SET hits=CASE WHEN t.started<now()-interval '15 minutes' THEN 1 ELSE t.hits+1 END,
        started=CASE WHEN t.started<now()-interval '15 minutes' THEN now() ELSE t.started END RETURNING hits""",(digest(key),)).fetchone()[0]
    require(hits<=10,'Try again later',429)
class Recovery(Body):
    phone:str=Field(pattern=r'^\+[1-9][0-9]{7,14}$')
def deliver(kind,payload):
    url=os.getenv('RENTGO_'+kind+'_URL','')
    key=os.getenv('RENTGO_'+kind+'_KEY','')
    require(url.startswith('https://') and key,'Delivery service unavailable',503)
    try:
        httpx.post(url,json=payload,headers={'Authorization':'Bearer '+key},timeout=5).raise_for_status()
    except httpx.HTTPError:raise HTTPException(503,'Delivery unavailable')
@app.post('/api/auth/recover',status_code=202)
def recover(x:Recovery,request:Request,c=Depends(db)):
    limit('recover'+x.phone);limit('source'+request.client.host)
    require(os.getenv('RENTGO_SMS_URL') and os.getenv('RENTGO_SMS_KEY'),'Recovery unavailable',503)
    r=c.execute('SELECT id FROM account WHERE phone=%s FOR UPDATE',(x.phone,)).fetchone()
    if r:
        code=secrets.token_urlsafe(24)
        c.execute("INSERT INTO recovery VALUES(%s,%s,now()+interval '10 minutes') ON CONFLICT(person) DO UPDATE SET digest=excluded.digest,expires=excluded.expires",(r['id'],digest(code)))
        deliver('SMS',{'phone':x.phone,'code':code,'expires_minutes':10})
    return {'message':'If registered, check your phone'}
class Reset(Body):
    code:SecretStr
    password:SecretStr=Field(min_length=12,max_length=128)
@app.post('/api/auth/reset')
def reset(x:Reset,c=Depends(db)):
    r=c.execute('DELETE FROM recovery WHERE digest=%s AND expires>now() RETURNING person',(digest(x.code.get_secret_value()),)).fetchone()
    require(r,'Invalid or expired code',400)
    c.execute('UPDATE account SET password_hash=%s WHERE id=%s',(hasher.hash(x.password.get_secret_value()),r['person']))
    c.execute('DELETE FROM session_token WHERE person=%s',(r['person'],))
    return {'reset':True}
class Device(Body):
    token:str=Field(min_length=10,max_length=4096)
@app.put('/api/device')
def device(x:Device,u=Depends(user),c=Depends(db)):
    c.execute('INSERT INTO device VALUES(%s,%s) ON CONFLICT(token) DO UPDATE SET person=excluded.person',(x.token,u['id']))
    return {'registered':True}
@app.delete('/api/device')
def remove_device(x:Device,u=Depends(user),c=Depends(db)):
    c.execute('DELETE FROM device WHERE person=%s AND token=%s',(u['id'],x.token))
    return {'removed':True}
def push(c):
    direct=os.getenv('RENTGO_DIRECT_PUSH')=='1'
    if not direct and not os.getenv('RENTGO_PUSH_URL'):return
    for n in c.execute("""SELECT * FROM notification WHERE sent_at IS NULL AND attempts<5 AND EXISTS(SELECT FROM device WHERE person=recipient) ORDER BY id LIMIT 20 FOR UPDATE SKIP LOCKED""").fetchall():
        sent=True
        for d in c.execute('SELECT token FROM device WHERE person=%s',(n['recipient'],)).fetchall():
            try:
                if direct:
                    from backend.push_delivery import send
                    send(d['token'])
                else:
                    deliver('PUSH',{'token':d['token'],'message':'RentGo update','id':n['id']})
            except Exception as exc:
                logging.warning('Delivery failed for notification %s (%s)',n['id'],type(exc).__name__)
                sent=False
        c.execute('UPDATE notification SET attempts=attempts+1,sent_at=CASE WHEN %s THEN now() END WHERE id=%s',(sent,n['id']))

class Reprice(Note):
    total:Decimal=Field(gt=0,max_digits=12,decimal_places=2)
    evidence:UUID
    due_at:AwareDatetime
@app.post('/api/bookings/{i}/agreed-price')
def reprice(i:UUID,x:Reprice,u=Depends(user),c=Depends(db)):
    b=booking(c,i);owner(b,u);live(b,'ST-03','ST-04')
    require(c.execute("SELECT 1 FROM document WHERE id=%s AND booking_id=%s AND kind='consent' AND deleted_at IS NULL",(x.evidence,i)).fetchone(),'Consent required',409)
    previous=c.execute("SELECT amount FROM arrangement WHERE booking_id=%s AND kind='agreed total' ORDER BY id DESC LIMIT 1",(i,)).fetchone()
    old=previous['amount'] if previous else b['total']
    require(x.total<old,'Only an agreed reduction is supported',409)
    c.execute("INSERT INTO arrangement(booking_id,approved_by,kind,amount,due_at,agreement) VALUES(%s,%s,'agreed total',%s,%s,%s)",(i,u['id'],x.total,x.due_at,str(x.evidence)+' '+x.reason))
    c.execute("INSERT INTO ledger(booking_id,actor,kind,amount,reason) VALUES(%s,%s,'price_credit',%s,%s)",(i,u['id'],old-x.total,x.reason))
    event(c,i,u['id'],'Agreed price reduction',x.reason)
    notify(c,b['customer'],i,'Agreed price and Cash balance updated')
    return {'net_due':str(due(c,i))}
class Availability(Body):
    state:Literal['available','maintenance']
@app.put('/api/vehicles/{v}/availability')
def availability(v:UUID,x:Availability,u=Depends(user),c=Depends(db)):
    require('owner' in u['roles'])
    require(c.execute('UPDATE vehicle SET operational=%s WHERE id=%s AND owner_id=%s',(x.state,v,u['id'])).rowcount)
    return {'state':x.state}
class Intervention(Note):
    action:Literal['cancel','restore']
    evidence:UUID
@app.post('/api/admin/bookings/{i}/intervene')
def intervene(i:UUID,x:Intervention,u=Depends(user),c=Depends(db)):
    admin(u);b=booking(c,i)
    require(c.execute('SELECT 1 FROM document WHERE id=%s AND booking_id=%s AND deleted_at IS NULL',(x.evidence,i)).fetchone(),'Evidence required',409)
    require(not c.execute('SELECT 1 FROM ledger WHERE booking_id=%s',(i,)).fetchone(),'Resolve Cash history separately',409)
    if x.action=='cancel':
        live(b,'ST-01','ST-02')
        c.execute("UPDATE cancellation SET state='waived',reason=%s,settled_at=now() WHERE booking_id=%s AND state='pending'",(x.reason,i))
        target='ST-05'
    else:
        live(b,'ST-06','ST-05')
        require(b['clock']<deadline(b),'Cannot restore past the deadline without rescheduling',409)
        require(c.execute("SELECT 1 FROM vehicle WHERE id=%s AND listing='published' AND operational='available' FOR UPDATE",(b['vehicle_id'],)).fetchone(),'Unavailable',409)
        target='ST-01'
    return transition(c,b,u,target,'Admin intervention',str(x.evidence)+' '+x.reason)
