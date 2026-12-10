from types import SimpleNamespace
import sys
import pytest
from backend import push_delivery as delivery

def test_reject_unknown_device():
    with pytest.raises(ValueError):
        delivery.send('other:device')

def test_android_generic_alert(monkeypatch):
    sent=[]
    messaging=SimpleNamespace(Message=lambda **k:k, Notification=lambda **k:k,
                              send=lambda message,app:sent.append(message))
    monkeypatch.setitem(sys.modules,'firebase_admin',SimpleNamespace(messaging=messaging))
    monkeypatch.setattr(delivery,'firebase_app',lambda:object())
    delivery.send('fcm:example')
    assert sent[0]['token']=='example'
    assert sent[0]['notification']['title']=='RentGo'

def test_apple_sandbox(monkeypatch):
    import httpx
    sent=[]
    def post(self,url,**kw):
        sent.append((url,kw))
        return SimpleNamespace(raise_for_status=lambda:None)
    class Client:
        def __init__(self,http2,timeout):
            assert http2 and timeout>0
        def __enter__(self):return self
        def __exit__(self,*args):pass
    Client.post=post
    monkeypatch.setattr(httpx,'Client',Client)
    monkeypatch.setattr(delivery,'apple_token',lambda window:'test')
    monkeypatch.setenv('APNS_BUNDLE_ID','example.app')
    monkeypatch.delenv('APNS_PRODUCTION',raising=False)
    delivery.send('apns:'+'a'*64)
    assert sent[0][0].startswith('https://api.sandbox.push.apple.com/')
    assert sent[0][1]['headers']['apns-topic']=='example.app'

