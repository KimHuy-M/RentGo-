import os, secrets, hashlib
from uuid import UUID
from decimal import Decimal, ROUND_HALF_UP
from datetime import timedelta,time
from typing import Literal
import psycopg
from psycopg.rows import dict_row
from argon2 import PasswordHasher
from argon2.exceptions import VerificationError,InvalidHashError
from fastapi import FastAPI,Depends,HTTPException,Response
from fastapi.encoders import ENCODERS_BY_TYPE
from fastapi.security import HTTPBearer
from fastapi.responses import JSONResponse
from fastapi.exceptions import RequestValidationError
from pydantic import BaseModel,Field,ConfigDict,AwareDatetime,SecretStr

# Money and percentages are NUMERIC in PostgreSQL. FastAPI would turn them into JSON floats (12.0);
# send exact decimal strings ("12.00") instead so clients never do floating-point arithmetic on Cash.
ENCODERS_BY_TYPE[Decimal]=str
app=FastAPI(title="RentGo development API",version="0.1")
auth=HTTPBearer()
hasher=PasswordHasher()
dummy=hasher.hash(secrets.token_urlsafe())
def digest(s): return hashlib.sha256(s.encode()).hexdigest()
def require(ok,msg="Forbidden",code=403):
    if not ok: raise HTTPException(code,msg)
def db():
    with psycopg.connect(os.environ['DATABASE_URL'],row_factory=dict_row) as c:
        c.execute("SET LOCAL search_path=rentgo,public")
        yield c
@app.exception_handler(RequestValidationError)
async def invalid(request,exc):
    # Name the fields (never echo the submitted values, which may include passwords).
    fields=sorted({str(e['loc'][-1]) for e in exc.errors() if e.get('loc')})
    return JSONResponse({'detail':'Invalid request fields'+(': '+', '.join(fields) if fields else '')},422)
@app.exception_handler(psycopg.Error)
async def conflict(request,exc):
    if exc.sqlstate and exc.sqlstate[:2] in ('23','P0','40'):
        return JSONResponse({'detail':'Conflict or unavailable request'},409)
    return JSONResponse({'detail':'Database unavailable'},503)
class Body(BaseModel):
    model_config=ConfigDict(extra='forbid')
class Credentials(Body):
    phone:str=Field(pattern=r'^\+[1-9][0-9]{7,14}$')
    password:SecretStr=Field(min_length=12,max_length=128)
class Signup(Credentials):
    name:str=Field(min_length=1,max_length=100)
    uses_telegram:bool=False
    telegram_phone:str|None=Field(default=None,pattern=r'^\+[1-9][0-9]{7,14}$')
def roles(c,i):
    return [r['role'] for r in c.execute('SELECT role FROM membership WHERE person=%s',(i,))]
def user(token=Depends(auth),c=Depends(db)):
    row=c.execute('SELECT id,display_name,phone,uses_telegram,telegram_phone FROM account JOIN session_token ON person=id WHERE digest=%s AND expires>now() AND NOT locked FOR SHARE OF account',(digest(token.credentials),)).fetchone()
    require(row,'Sign in again',401)
    return dict(row,roles=roles(c,row['id']))
@app.post('/api/auth/register',status_code=201)
def register(x:Signup,c=Depends(db)):
    require(x.name.strip(),'Name required',422)
    i=c.execute('INSERT INTO account(phone,password_hash,display_name,uses_telegram,telegram_phone) VALUES(%s,%s,%s,%s,%s) RETURNING id',(x.phone,hasher.hash(x.password.get_secret_value()),x.name.strip(),x.uses_telegram,x.telegram_phone)).fetchone()['id']
    c.execute("INSERT INTO membership(person,role) VALUES(%s,'customer')",(i,))
    return {'id':i}
@app.post('/api/auth/login')
def login(x:Credentials,response:Response,c=Depends(db)):
    operations.limit('login'+x.phone)
    r=c.execute('SELECT id,password_hash,locked FROM account WHERE phone=%s',(x.phone,)).fetchone()
    try: hasher.verify(r['password_hash'] if r else dummy,x.password.get_secret_value())
    except (VerificationError,InvalidHashError): raise HTTPException(401,'Invalid credentials')
    require(r and not r['locked'],'Invalid credentials',401)
    token=secrets.token_urlsafe(32)
    c.execute('INSERT INTO session_token(digest,person) VALUES(%s,%s)',(digest(token),r['id']))
    response.headers['Cache-Control']='no-store'
    return dict(access_token=token,token_type='bearer',expires_in=43200)
@app.post('/api/auth/logout')
def logout(token=Depends(auth),c=Depends(db)):
    c.execute('DELETE FROM session_token WHERE digest=%s',(digest(token.credentials),))
    return {'signed_out':True}
@app.get('/api/me')
def me(u=Depends(user)): return u
@app.put('/api/admin/owners/{person}')
def grant(person:UUID,u=Depends(user),c=Depends(db)):
    require('admin' in u['roles'])
    c.execute("INSERT INTO membership VALUES(%s,'owner',%s) ON CONFLICT DO NOTHING",(person,u['id']))
    return roles(c,person)
class Window(Body):
    weekday:int=Field(ge=1,le=7)
    kind:Literal['pickup','return']
    opens:time
    closes:time
class Listing(Body):
    name:str=Field(min_length=1,max_length=120)
    category:Literal['car','motorcycle','bicycle']
    location:str=Field(min_length=1,max_length=200)
    rate:Decimal=Field(gt=0,max_digits=12,decimal_places=2)
    percent:Decimal=Field(ge=0,le=100,decimal_places=2)
    hours:list[Window]=Field(min_length=2,max_length=56)
@app.post('/api/vehicles',status_code=201)
def submit(x:Listing,u=Depends(user),c=Depends(db)):
    require('owner' in u['roles'])
    require({w.kind for w in x.hours}=={'pickup','return'},'Both schedules required',422)
    v=c.execute("INSERT INTO vehicle(owner_id,name,category,location,rate,listing) VALUES(%s,%s,%s,%s,%s,'pending') RETURNING id",(u['id'],x.name,x.category,x.location,x.rate)).fetchone()['id']
    for w in x.hours:
        c.execute('INSERT INTO hours VALUES(%s,%s,%s,%s,%s)',(v,w.weekday,w.kind,w.opens,w.closes))
    c.execute('INSERT INTO fee_policy(vehicle_id,percent) VALUES(%s,%s)',(v,x.percent))
    return {'id':v}
@app.get('/api/vehicles')
def listings(u=Depends(user),c=Depends(db)):
    # One row per vehicle: the approved percentage, plus any revision waiting for Admin review.
    return c.execute("""SELECT v.*,
            (SELECT percent FROM fee_policy WHERE vehicle_id=v.id AND state='approved') AS percent,
            (SELECT percent FROM fee_policy WHERE vehicle_id=v.id AND state='pending') AS pending_percent
        FROM vehicle v
        WHERE (v.listing='published' AND v.operational='available' AND EXISTS(SELECT FROM fee_policy WHERE vehicle_id=v.id AND state='approved'))
           OR v.owner_id=%s OR %s
        ORDER BY v.created_at DESC""",(u['id'],'admin' in u['roles'])).fetchall()
@app.post('/api/admin/vehicles/{v}/approve')
def approve(v:UUID,u=Depends(user),c=Depends(db)):
    require('admin' in u['roles'])
    row=c.execute("UPDATE vehicle SET listing='published' WHERE id=%s AND listing='pending' AND owner_id<>%s RETURNING owner_id",(v,u['id'])).fetchone()
    require(row,'Cannot approve',409)
    require(c.execute("UPDATE fee_policy SET state='approved',reviewer=%s,reviewed_at=now() WHERE vehicle_id=%s AND state='pending'",(u['id'],v)).rowcount==1,'Missing policy',409)
    c.execute("INSERT INTO listing_review(vehicle_id,admin_id,decision) VALUES(%s,%s,'approved')",(v,u['id']))
    c.execute('INSERT INTO notification(recipient,body,link) VALUES(%s,%s,%s)',(row['owner_id'],'Listing published','/vehicles/'+str(v)))
    return {'listing':'published'}
class Reservation(Body):
    vehicle:UUID
    pickup:AwareDatetime
    dropoff:AwareDatetime
@app.post('/api/bookings',status_code=201)
def reserve(x:Reservation,u=Depends(user),c=Depends(db)):
    return c.execute('SELECT reserve(%s,%s,%s,%s) AS id',(u['id'],x.vehicle,x.pickup,x.dropoff)).fetchone()
@app.get('/api/bookings')
def bookings(u=Depends(user),c=Depends(db)):
    return c.execute('SELECT b.*,r.net_due,v.name AS vehicle_name,v.category,v.owner_id FROM booking b JOIN vehicle v ON v.id=b.vehicle_id LEFT JOIN rental_balance r ON r.id=b.id WHERE b.customer=%s OR v.owner_id=%s OR %s ORDER BY b.created_at DESC',(u['id'],u['id'],'admin' in u['roles'])).fetchall()
def booking(c,i):
    b=c.execute('SELECT b.*,v.owner_id,statement_timestamp() AS clock FROM booking b JOIN vehicle v ON v.id=b.vehicle_id WHERE b.id=%s FOR UPDATE OF b',(i,)).fetchone()
    require(b,'Unknown booking',404)
    return b
# Same wording as the app's status chips (mobile/lib/format.dart).
STATUS_LABELS={'ST-01':'Cash Reservation Approved','ST-02':'Pending Cancellation','ST-03':'Active',
               'ST-04':'Completed','ST-05':'Cancelled','ST-06':'No-show'}
def transition(c,b,u,status,kind,reason=None):
    c.execute('UPDATE booking SET status=%s WHERE id=%s',(status,b['id']))
    if status in ('ST-04','ST-05','ST-06'):
        # P06: identity files of a finished booking are deleted 90 days later unless a dispute holds them.
        c.execute("UPDATE document SET delete_after=now()+interval '90 days' WHERE booking_id=%s AND deleted_at IS NULL",(b['id'],))
    c.execute('INSERT INTO booking_event(booking_id,actor,kind,reason) VALUES(%s,%s,%s,%s)',(b['id'],u['id'],kind,reason))
    title=kind[:1].upper()+kind[1:]  # e.g. 'pickup' -> 'Pickup'
    body=title if status==b['status'] else f"{title}: {STATUS_LABELS[status]}"
    for recipient in {b['customer'],b['owner_id']}:
        c.execute('INSERT INTO notification(recipient,body,link) VALUES(%s,%s,%s)',(recipient,body,'/bookings/'+str(b['id'])))
    return {'status':status}
@app.post('/api/bookings/{i}/cancel')
def cancel(i:UUID,u=Depends(user),c=Depends(db)):
    b=booking(c,i)
    require(b['customer']==u['id'])
    require(b['status']=='ST-01' and b['clock']<operations.deadline(b),'Cancellation unavailable',409)
    fee=(b['total']*b['fee_percent']/100).quantize(Decimal('.01'),rounding=ROUND_HALF_UP)
    c.execute('INSERT INTO cancellation(booking_id,fee,state) VALUES(%s,%s,%s)',(i,fee,'pending' if fee else 'free'))
    return dict(transition(c,b,u,'ST-02' if fee else 'ST-05','Cancellation requested'),fee=str(fee))
class Settlement(Body):
    action:Literal['paid','waived','withdrawn']
    evidence:str=Field(min_length=1)
@app.post('/api/bookings/{i}/settle')
def settle(i:UUID,x:Settlement,u=Depends(user),c=Depends(db)):
    b=booking(c,i)
    require(b['owner_id']==u['id'] and 'owner' in u['roles'])
    require(b['status']=='ST-02' and x.evidence.strip() and b['clock']<b['pickup']+timedelta(minutes=b['grace_minutes']),'Settlement unavailable',409)
    r=c.execute("UPDATE cancellation SET state=%s,reason=%s,settled_at=now() WHERE booking_id=%s AND state='pending' RETURNING fee",(x.action,x.evidence,i)).fetchone()
    require(r,'Missing fee',409)
    if x.action=='paid': c.execute("INSERT INTO ledger(booking_id,actor,kind,amount) VALUES(%s,%s,'fee_received',%s)",(i,u['id'],r['fee']))
    return transition(c,b,u,'ST-01' if x.action=='withdrawn' else 'ST-05',x.action,x.evidence)
@app.get('/api/notifications')
def inbox(u=Depends(user),c=Depends(db)):
    return c.execute('SELECT * FROM notification WHERE recipient=%s ORDER BY id DESC',(u['id'],)).fetchall()

from backend import operations, catalog

class Profile(Body):
    name: str = Field(min_length=1, max_length=100)
    telegram_phone: str | None = Field(default=None, pattern=r'^\+[1-9][0-9]{7,14}$')

@app.patch('/api/me')
def edit_profile(x: Profile, u=Depends(user), c=Depends(db)):
    name = x.name.strip()
    require(name, 'Name required', 422)
    same = x.telegram_phone == u['phone']
    c.execute('UPDATE account SET display_name=%s,uses_telegram=%s,telegram_phone=%s WHERE id=%s',
              (name, same, None if same else x.telegram_phone, u['id']))
    return dict(u, display_name=name, uses_telegram=same, telegram_phone=None if same else x.telegram_phone)

@app.get('/api/dashboard')
def dashboard(u=Depends(user), c=Depends(db)):
    i = u['id']
    data = dict(
        unread=c.execute('SELECT count(*) AS n FROM notification WHERE recipient=%s AND read_at IS NULL',(i,)).fetchone()['n'],
        vehicles=c.execute("""SELECT v.id,v.name,v.category,v.location,v.rate::text AS rate,
            round(avg(r.stars),1) AS rating FROM vehicle v
            LEFT JOIN booking b ON b.vehicle_id=v.id
            LEFT JOIN review r ON r.booking_id=b.id AND NOT r.hidden
            WHERE v.listing='published' AND v.operational='available'
            GROUP BY v.id ORDER BY avg(r.stars) DESC NULLS LAST,count(r.stars) DESC,v.name,v.id LIMIT 6""").fetchall(),
        reviews=c.execute("""SELECT r.booking_id,r.stars,r.body,r.hidden,v.name FROM review r
            JOIN booking b ON b.id=r.booking_id JOIN vehicle v ON v.id=b.vehicle_id
            WHERE b.customer=%s ORDER BY r.created_at DESC""",(i,)).fetchall())
    if 'owner' in u['roles']:
        data['owner']=c.execute("""SELECT count(DISTINCT v.id) AS vehicles,
            count(*) FILTER(WHERE b.status IN ('ST-01','ST-03')) AS active,
            count(*) FILTER(WHERE b.status='ST-02') AS pending
            FROM vehicle v LEFT JOIN booking b ON b.vehicle_id=v.id WHERE v.owner_id=%s""",(i,)).fetchone()
        data['owner']['cash']=c.execute("""SELECT coalesce(sum(l.amount *
            CASE WHEN l.reverses IS NULL THEN 1 ELSE -1 END *
            CASE WHEN l.kind='refunded' THEN -1 ELSE 1 END),0)::text AS cash
            FROM ledger l JOIN booking b ON b.id=l.booking_id JOIN vehicle v ON v.id=b.vehicle_id
            WHERE v.owner_id=%s AND l.kind IN ('received','fee_received','refunded')
            AND date_trunc('month',l.at_time AT TIME ZONE 'Asia/Phnom_Penh')=
                date_trunc('month',now() AT TIME ZONE 'Asia/Phnom_Penh')""",(i,)).fetchone()['cash']
    if 'admin' in u['roles']:
        data['admin']=c.execute("""SELECT (SELECT count(*) FROM account) AS users,
            (SELECT count(*) FROM vehicle) AS vehicles,(SELECT count(*) FROM booking) AS bookings,
            (SELECT count(*) FROM review WHERE NOT hidden) AS reviews,
            (SELECT count(*) FROM support_case WHERE state<>'closed') AS reports""").fetchone()
    return data

