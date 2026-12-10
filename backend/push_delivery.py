"""Optional direct delivery. Provider keys live on the worker only."""
import os
import time
from functools import lru_cache
from pathlib import Path

@lru_cache(maxsize=1)
def firebase_app():
    import firebase_admin
    return firebase_admin.initialize_app(name='rentgo')

@lru_cache(maxsize=1)
def apple_token(window):
    import jwt
    return jwt.encode({'iss':os.environ['APNS_TEAM_ID'],'iat':int(time.time())},
                      Path(os.environ['APNS_KEY_PATH']).read_bytes(),algorithm='ES256',
                      headers={'kid':os.environ['APNS_KEY_ID']})

def send(value):
    provider, _, token = value.partition(':')
    if provider=='fcm' and token:
        from firebase_admin import messaging
        message=messaging.Message(token=token,notification=messaging.Notification(
            title='RentGo',body='Open Alerts to see your update.'))
        messaging.send(message,app=firebase_app())
    elif provider=='apns' and len(token)==64 and all(c in '0123456789abcdef' for c in token):
        import httpx
        host='api.push.apple.com' if os.getenv('APNS_PRODUCTION')=='1' else 'api.sandbox.push.apple.com'
        auth=apple_token(int(time.time())//1800)
        with httpx.Client(http2=True,timeout=8) as client:
            response=client.post(f'https://{host}/3/device/{token}',
                headers={'authorization':'bearer '+auth,'apns-topic':os.environ['APNS_BUNDLE_ID'],
                         'apns-push-type':'alert'},
                json={'aps':{'alert':{'title':'RentGo','body':'Open Alerts to see your update.'},'sound':'default'}})
            response.raise_for_status()
    else:
        raise ValueError('Unrecognized device registration')

