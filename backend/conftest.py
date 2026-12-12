"""Shared helpers for the acceptance tests. Run only against a disposable PostgreSQL database."""
import io
import os
import secrets
from contextlib import contextmanager
from datetime import datetime, timezone, timedelta

import psycopg
import pytest
from fastapi.testclient import TestClient
from PIL import Image

from backend.app import app, db
from backend import operations

ALL_HOURS = [dict(weekday=d, kind=k, opens='00:00', closes='23:59') for d in range(1, 8) for k in ('pickup', 'return')]


def slot(hours=0, days=0):
    """A future :00 time, at least one hour plus the given distance from now."""
    now = datetime.now(timezone.utc).replace(minute=0, second=0, microsecond=0)
    return now + timedelta(hours=hours + 2, days=days)


def png():
    buf = io.BytesIO()
    Image.new('RGB', (2, 2)).save(buf, 'PNG')
    return buf.getvalue()


class Api:
    def __init__(self):
        self.t = TestClient(app)

    def call(self, method, path, h=None, status=200, params=None, **body):
        r = self.t.request(method, '/api/' + path, headers=h, params=params, json=body if body else None)
        assert r.status_code == status, (method, path, r.status_code, r.text)
        return r.json() if r.content else None

    def post(self, path, h=None, status=200, **body):
        return self.call('POST', path, h, status, **body)

    def get(self, path, h=None, status=200, **params):
        return self.call('GET', path, h, status, params=params)

    def put(self, path, h=None, status=200, **body):
        return self.call('PUT', path, h, status, **body)

    def sql(self, q, *params):
        with psycopg.connect(os.environ['DATABASE_URL']) as c:
            c.execute('SET LOCAL search_path=rentgo,public')
            cur = c.execute(q, params)
            return cur.fetchall() if cur.description else None

    def account(self, *roles, **extra):
        creds = dict(phone='+855' + str(secrets.randbelow(900000000) + 100000000), password=secrets.token_urlsafe())
        i = self.post('auth/register', status=201, name='Fixture', **creds, **extra)['id']
        for role in roles:
            self.sql('INSERT INTO membership(person,role) VALUES(%s,%s)', i, role)
        token = self.post('auth/login', **creds)['access_token']
        return dict(id=i, h={'Authorization': 'Bearer ' + token}, creds=creds)

    def vehicle(self, owner, admin, rate=10, percent=10, category='bicycle', location='Phnom Penh', hours=ALL_HOURS, approve=True):
        v = self.post('vehicles', owner['h'], 201, name='Fixture ' + category, category=category,
                      location=location, rate=rate, percent=percent, hours=hours)['id']
        if approve:
            self.post(f'admin/vehicles/{v}/approve', admin['h'])
        return v

    def reserve(self, customer, v, pickup, dropoff=None, status=201):
        dropoff = dropoff or pickup + timedelta(days=1)
        out = self.post('bookings', customer['h'], status, vehicle=v, pickup=pickup.isoformat(), dropoff=dropoff.isoformat())
        return out['id'] if status == 201 else out

    def upload(self, who, i, kind, reason=''):
        r = self.t.post(f'/api/bookings/{i}/documents', params={'kind': kind, 'reason': reason}, headers=who['h'],
                        files={'file': ('doc.png', png(), 'image/png')})
        assert r.status_code == 200, r.text
        return r.json()['id']

    def start_now(self, i, hours=24, grace=60):
        """Move a booking so that pickup is the current half-hour slot, keeping it open for handover."""
        now = datetime.now(timezone.utc)
        start = now.replace(minute=0 if now.minute < 30 else 30, second=0, microsecond=0)
        self.sql('UPDATE booking SET pickup=%s,dropoff=%s,grace_minutes=%s WHERE id=%s',
                 start, start + timedelta(hours=hours), grace, i)
        return start

    def tick(self):
        with contextmanager(db)() as c:
            operations.tick(c)

    def booking(self, who, i):
        return self.get(f'bookings/{i}', who['h'])


@pytest.fixture
def api():
    return Api()


@pytest.fixture
def cast(api):
    """A fresh admin, owner, customer and unrelated customer."""
    return dict(admin=api.account('admin'), owner=api.account('owner'),
                customer=api.account(), other=api.account())
