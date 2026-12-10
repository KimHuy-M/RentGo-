import os,io,secrets
from datetime import datetime,timezone,timedelta
import psycopg
from fastapi.testclient import TestClient
from PIL import Image
from backend.app import app,operations

def test_lifecycle(monkeypatch):
    t=TestClient(app)
    def post(path,h=None,status=200,**body):
        r=t.post('/api/'+path,headers=h,json=body)
        assert r.status_code==status,(path,r.text)
        return r.json()
    def account():
        args=dict(phone='+855'+str(secrets.randbelow(900000000)+100000000),password=secrets.token_urlsafe())
        i=post('auth/register',status=201,name='Test',**args)['id']
        return i,{'Authorization':'Bearer '+post('auth/login',**args)['access_token']},args
    aid,admin,_=account();oid,owner,_=account();cid,customer,args=account();_,other,_=account()
    def sql(q,*params):
        with psycopg.connect(os.environ['DATABASE_URL']) as c:
            c.execute('SET LOCAL search_path=rentgo,public')
            c.execute(q,params)
    sql("INSERT INTO membership(person,role) VALUES(%s,'admin'),(%s,'owner')",aid,oid)
    def vehicle(rate):
        v=post('vehicles',owner,201,name='Bike',category='bicycle',location='PP',rate=rate,percent=10,hours=[dict(weekday=d,kind=k,opens='00:00',closes='23:59') for d in range(1,8) for k in ('pickup','return')])['id']
        post('admin/vehicles/'+v+'/approve',admin)
        return v
    v,w=vehicle(10),vehicle(12)
    a=datetime.now(timezone.utc).replace(minute=0,second=0,microsecond=0)+timedelta(hours=2)
    data=dict(vehicle=v,pickup=a.isoformat(),dropoff=(a+timedelta(days=2)).isoformat())
    def reserve():return 'bookings/'+post('bookings',customer,201,**data)['id']
    p=reserve()
    assert post(p+'/cancel',customer)['fee']=='2.00'
    post(p+'/settle',owner,action='paid',evidence='Collected cash')
    p=reserve();post(p+'/cancel',customer);post(p+'/settle',owner,action='withdrawn',evidence='Both agreed')
    post(p+'/reconfirm',customer)
    assert post(p+'/grace-request',customer,minutes=60,reason='Traffic delay')['pending_owner']
    assert t.get('/api/'+p,headers=customer).json()['grace_minutes']==15
    post(p+'/grace-request',customer,409,minutes=121,reason='Too long')
    post(p+'/grace',owner,minutes=60,reason='Approved delay')
    assert t.get('/api/'+p,headers=customer).json()['grace_minutes']==60
    post(p+'/grace',owner,minutes=150,reason='Customer requested')
    post(p+'/grace',admin,minutes=150,reason='Approved exception')
    buf=io.BytesIO();Image.new('RGB',(2,2)).save(buf,'PNG')
    def upload(kind):
        r=t.post('/api/'+p+'/documents',params={'kind':kind},headers=customer,files={'file':('test.png',buf.getvalue(),'image/png')})
        assert r.status_code==200,r.text
        return r.json()['id']
    d=upload('NID');proof=upload('consent')
    url='/api/'+p+'/documents/'+d
    assert t.get(url,headers=other).status_code==403
    assert t.get(url,headers=owner).content==buf.getvalue()
    data.update(vehicle=w,reason='Customer approved',channel='phone',evidence=proof)
    post(p+'/change',owner,**data)
    i=p.split('/')[1]
    start=datetime.now(timezone.utc).replace(minute=0,second=0,microsecond=0)
    sql('UPDATE booking SET pickup=%s,dropoff=%s WHERE id=%s',start,start+timedelta(days=2),i)
    hand=dict(original='NID',verified=True,condition='Good',cash=10,reason='Signed receipt',partial_agreement='Balance due on return')
    post(p+'/handover/pickup',owner,**hand)
    data.update(pickup=start.isoformat(),dropoff=(start+timedelta(days=3)).isoformat())
    post(p+'/change',owner,**data)
    hand['cash']=0
    out=post(p+'/handover/return',owner,**hand)
    assert out['status']=='ST-04' and float(out['net_due'])==26
    post(p+'/cash',owner,kind='received',amount=27,reason='Invalid',status=409)
    post(p+'/cash',owner,kind='received',amount=26,reason='Paid later')
    post(p+'/review',customer,stars=5,body='Good')
    case=post(p+'/reports',owner,kind='review',reason='Review disputed')['id']
    post('admin/reports/'+str(case),admin,reason='Moderated',channel='internal',hide_review=True,close=True)
    assert t.get('/api/vehicles/'+w+'/reviews').json()==[]
    data=dict(vehicle=v,pickup=a.isoformat(),dropoff=(a+timedelta(days=2)).isoformat())
    p=reserve();post(p+'/cancel',customer)
    sql("UPDATE booking SET pickup=pickup-interval '3 days',dropoff=dropoff-interval '3 days' WHERE id=%s",p.split('/')[1])
    from backend.app import db
    from contextlib import contextmanager
    with contextmanager(db)() as c:operations.tick(c)
    assert t.get('/api/me',headers=customer).status_code==401
    assert t.put('/api/admin/accounts/'+cid+'/access',headers=admin,json=dict(locked=False,reason='Reviewed')).status_code==200
    captured={}
    monkeypatch.setenv('RENTGO_SMS_URL','https://example.invalid')
    monkeypatch.setenv('RENTGO_SMS_KEY','test')
    monkeypatch.setattr(operations,'deliver',lambda k,p:captured.update(p))
    post('auth/recover',status=202,phone=args['phone'])
    reset=dict(code=captured['code'],password=secrets.token_urlsafe())
    post('auth/reset',**reset);post('auth/reset',status=400,**reset)
    post('auth/login',phone=args['phone'],password=reset['password'])
