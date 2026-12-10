import os,secrets,uuid
from datetime import datetime,timezone,timedelta
import psycopg
from fastapi.testclient import TestClient
from backend.app import app

def test_flow():
    client=TestClient(app)
    def post(path,headers=None,code=200,**data):
        r=client.post('/api/'+path,headers=headers,json=data)
        assert r.status_code==code,(path,r.text)
        return r.json()
    def account():
        data=dict(phone='+855'+str(secrets.randbelow(900000000)+100000000),password=secrets.token_urlsafe())
        post('auth/register',code=422,name='Fixture',role='admin',**data)
        i=post('auth/register',code=201,name='Fixture',**data)['id']
        post('auth/login',code=401,phone=data['phone'],password='incorrect-password')
        return i,{'Authorization':'Bearer '+post('auth/login',**data)['access_token']}
    aid,admin=account()
    oid,owner=account()
    _,customer=account()
    _,other=account()
    with psycopg.connect(os.environ['DATABASE_URL']) as c:
        c.execute("INSERT INTO rentgo.membership(person,role) VALUES(%s,'admin')",(aid,))
    url='/api/admin/owners/'+oid
    assert client.put(url,headers=customer).status_code==403
    assert client.put(url,headers=admin).status_code==200
    assert 'admin' not in client.get('/api/dashboard',headers=customer).json()
    assert 'owner' not in client.get('/api/dashboard',headers=customer).json()
    assert 'owner' in client.get('/api/dashboard',headers=owner).json()
    assert 'admin' in client.get('/api/dashboard',headers=admin).json()
    phone=client.get('/api/me',headers=customer).json()['phone']
    changed=client.patch('/api/me',headers=customer,json={'name':' New name ','telegram_phone':phone}).json()
    assert changed['display_name']=='New name' and changed['uses_telegram']
    assert client.patch('/api/me',headers=customer,json={'name':'Bad','roles':['admin']}).status_code==422
    a=datetime.now(timezone.utc).replace(minute=0,second=0,microsecond=0)+timedelta(days=3)
    hours=[dict(weekday=d,kind=k,opens='00:00',closes='23:59') for d in range(1,8) for k in ('pickup','return')]
    for pct in (0,10):
        v=post('vehicles',owner,201,name='Bike',category='bicycle',location='Phnom Penh',rate=10,percent=pct,hours=hours)['id']
        post('admin/vehicles/'+v+'/approve',owner,403)
        post('admin/vehicles/'+v+'/approve',admin)
        data=dict(vehicle=v,pickup=a.isoformat(),dropoff=(a+timedelta(days=2)).isoformat())
        i=post('bookings',customer,201,**data)['id']
        post('bookings',other,409,**data)
        assert all(x['id']!=i for x in client.get('/api/bookings',headers=other).json())
        path='bookings/'+i
        post(path+'/cancel',other,403)
        out=post(path+'/cancel',customer)
        assert out['status']==('ST-02' if pct else 'ST-05')
        if pct:
            post('bookings',other,409,**data)
            post(path+'/settle',customer,403,action='waived',evidence='test')
            post(path+'/settle',owner,action='waived',evidence='Owner waiver')
        post('bookings',other,201,**data)
    # P01 Option B: a request inside 24 hours of pickup is still allowed.
    near_pickup = datetime.now(timezone.utc).replace(minute=0, second=0, microsecond=0) + timedelta(hours=12)
    data = dict(vehicle=v, pickup=near_pickup.isoformat(), dropoff=(near_pickup + timedelta(days=1)).isoformat())
    path = 'bookings/' + post('bookings', customer, 201, **data)['id']
    assert client.get('/api/' + path + '/cancellation-quote', headers=customer).json()['eligible'] is True
    assert post(path + '/cancel', customer)['status'] == 'ST-02'
    post('auth/logout',customer)
    assert client.get('/api/me',headers=customer).status_code==401
