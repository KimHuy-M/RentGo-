"""Release 1 acceptance tests, named after the AT IDs in Notion 08 — Testing & Deliverables."""
from concurrent.futures import ThreadPoolExecutor
from datetime import timedelta, time
from decimal import Decimal

from backend import operations
from backend.conftest import slot, ALL_HOURS


# ---------------------------------------------------------------- accounts and listings

def test_at01_public_signup_is_customer_only(api):
    creds = dict(phone='+85512340000', password='x' * 12)
    api.post('auth/register', status=422, name='Bad', role='owner', **creds)
    who = api.account(uses_telegram=True)
    me = api.get('me', who['h'])
    assert me['roles'] == ['customer'] and me['uses_telegram'] is True


def test_at02_admin_lock_and_restore_keeps_bookings(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'])
    i = api.reserve(cast['customer'], v, slot(3))
    api.put(f"admin/accounts/{cast['customer']['id']}/access", cast['owner']['h'], 403, locked=True, reason='Not allowed')
    api.put(f"admin/accounts/{cast['customer']['id']}/access", cast['admin']['h'], locked=True, reason='Fraud check')
    api.get('me', cast['customer']['h'], 401)
    assert api.booking(cast['owner'], i)['status'] == 'ST-01'
    api.put(f"admin/accounts/{cast['customer']['id']}/access", cast['admin']['h'], locked=False, reason='Cleared')
    history = api.get(f"admin/accounts/{cast['customer']['id']}/access", cast['admin']['h'])
    assert [h['action'] for h in history] == ['lock', 'unlock'] and history[0]['reason'] == 'Fraud check'


def test_at01_admin_grants_owner_by_phone_lookup(api, cast):
    person = api.account()
    found = api.get('admin/accounts', cast['admin']['h'], phone=person['creds']['phone'])
    assert found[0]['id'] == person['id']
    api.get('admin/accounts', cast['customer']['h'], 403, phone='+855')
    assert 'owner' in api.put(f"admin/owners/{person['id']}", cast['admin']['h'])


def test_at03_only_published_vehicles_accept_bookings(api, cast):
    api.post('vehicles', cast['customer']['h'], 403, name='X', category='car', location='PP', rate=10, percent=0, hours=ALL_HOURS)
    v = api.vehicle(cast['owner'], cast['admin'], approve=False)
    api.reserve(cast['customer'], v, slot(3), status=409)
    api.post(f'admin/vehicles/{v}/approve', cast['admin']['h'])
    api.reserve(cast['customer'], v, slot(3))


def test_at04_listing_returned_with_reason_then_resubmitted(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'], approve=False)
    api.post(f'admin/vehicles/{v}/decision', cast['admin']['h'], decision='returned', reason='Add clear photos')
    detail = api.get(f'vehicles/{v}', cast['owner']['h'])
    assert detail['listing'] == 'returned' and detail['reviews_log'][-1]['reason'] == 'Add clear photos'
    api.get(f'vehicles/{v}', cast['customer']['h'], 404)
    api.post(f'vehicles/{v}/submit', cast['owner']['h'], percent=5)
    api.post(f'admin/vehicles/{v}/approve', cast['admin']['h'])
    assert Decimal(str(api.get(f'vehicles/{v}', cast['customer']['h'])['fee_policy']['percent'])) == 5


def test_at05_pickup_and_return_windows_and_closures(api, cast):
    # Pickups only 08:00-10:00 Cambodia time, returns any time.
    hours = [dict(weekday=d, kind='pickup', opens='08:00', closes='10:00') for d in range(1, 8)] + \
            [dict(weekday=d, kind='return', opens='00:00', closes='23:59') for d in range(1, 8)]
    v = api.vehicle(cast['owner'], cast['admin'], hours=hours)
    day = slot(days=2).replace(hour=2)  # 02:00 UTC = 09:00 in Phnom Penh
    api.reserve(cast['customer'], v, day.replace(hour=5), status=409)  # 12:00 local is outside the window
    found = api.get('vehicles/search', cast['customer']['h'], pickup=day.isoformat(), dropoff=(day + timedelta(days=1)).isoformat())
    assert v in [x['id'] for x in found]
    local = (day + timedelta(hours=7)).date()
    k = api.post(f'vehicles/{v}/closures', cast['owner']['h'], 201, start=str(local), end=str(local), reason='Holiday')['id']
    api.reserve(cast['customer'], v, day, status=409)
    found = api.get('vehicles/search', cast['customer']['h'], pickup=day.isoformat(), dropoff=(day + timedelta(days=1)).isoformat())
    assert v not in [x['id'] for x in found]
    api.call('DELETE', f'vehicles/{v}/closures/{k}', cast['owner']['h'])
    api.reserve(cast['customer'], v, day)


def test_at06_maintenance_blocks_new_keeps_existing(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'])
    i = api.reserve(cast['customer'], v, slot(3))
    api.put(f'vehicles/{v}/availability', cast['owner']['h'], state='maintenance')
    api.reserve(cast['other'], v, slot(3, days=3), status=409)
    assert api.booking(cast['customer'], i)['status'] == 'ST-01'


def test_at07_pickup_lead_limits(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'])
    soon = slot(-2)  # within the next hour
    api.reserve(cast['customer'], v, soon, status=409)
    api.reserve(cast['customer'], v, slot(days=31), status=409)
    api.get('vehicles/search', cast['customer']['h'], 422, pickup=soon.isoformat(), dropoff=(soon + timedelta(days=1)).isoformat())


def test_at08_duration_limits(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'])
    a = slot(3)
    api.reserve(cast['customer'], v, a, a + timedelta(hours=23, minutes=30), status=409)
    api.reserve(cast['customer'], v, a, a + timedelta(days=30, minutes=30), status=409)
    api.reserve(cast['customer'], v, a, a + timedelta(days=30))


def test_at09_25_hours_at_25_50_costs_51(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'], rate='25.50')
    a = slot(3)
    found = api.get('vehicles/search', cast['customer']['h'], pickup=a.isoformat(), dropoff=(a + timedelta(hours=25)).isoformat())
    assert [x for x in found if x['id'] == v][0]['total'] == '51.00'
    i = api.reserve(cast['customer'], v, a, a + timedelta(hours=25))
    b = api.booking(cast['customer'], i)
    assert b['days'] == 2 and Decimal(str(b['total'])) == Decimal('51.00')


def test_at10_half_hour_slots_only(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'])
    api.reserve(cast['customer'], v, slot(3) + timedelta(minutes=15), status=409)
    api.reserve(cast['customer'], v, slot(3) + timedelta(minutes=30))


def test_at11_simultaneous_bookings_never_overbook(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'])
    customers = [api.account() for _ in range(6)]
    a = slot(5)
    with ThreadPoolExecutor(6) as pool:
        codes = list(pool.map(lambda c: api.t.post('/api/bookings', headers=c['h'], json=dict(
            vehicle=v, pickup=a.isoformat(), dropoff=(a + timedelta(days=1)).isoformat())).status_code, customers))
    assert sorted(codes) == [201, 409, 409, 409, 409, 409]


def test_at12_instant_confirmation(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'])
    i = api.reserve(cast['customer'], v, slot(3))
    assert api.booking(cast['customer'], i)['status'] == 'ST-01'


def test_at13_later_listing_edits_keep_booking_snapshot(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'], rate=10, percent=10)
    i = api.reserve(cast['customer'], v, slot(3))
    api.call('PATCH', f'vehicles/{v}', cast['owner']['h'], rate=20)
    api.put(f'vehicles/{v}/hours', cast['owner']['h'], hours=[dict(weekday=1, kind=k, opens='09:00', closes='10:00') for k in ('pickup', 'return')])
    b = api.booking(cast['customer'], i)
    assert Decimal(str(b['rate'])) == 10 and b['status'] == 'ST-01'


def test_at30_fee_revision_affects_future_bookings_only(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'], percent=10)
    i = api.reserve(cast['customer'], v, slot(3))
    api.post(f'vehicles/{v}/fee-policy', cast['owner']['h'], 201, percent=50)
    api.post(f'vehicles/{v}/fee-policy', cast['owner']['h'], 409, percent=40)  # one pending revision at a time
    api.post(f'admin/vehicles/{v}/fee-policy', cast['owner']['h'], 403, approve=True, reason='Self approval')
    api.post(f'admin/vehicles/{v}/fee-policy', cast['admin']['h'], approve=True, reason='Reasonable')
    assert api.get(f'bookings/{i}/cancellation-quote', cast['customer']['h'])['fee'] == '1.00'
    j = api.reserve(cast['other'], v, slot(3, days=3))
    assert api.get(f'bookings/{j}/cancellation-quote', cast['other']['h'])['fee'] == '5.00'


# ---------------------------------------------------------------- grace and No-show

def test_at15_to_at17_grace_rules(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'])
    a = slot(3)
    i = api.reserve(cast['customer'], v, a)
    b = api.booking(cast['customer'], i)
    assert b['grace_minutes'] == 15
    api.post(f'bookings/{i}/grace', cast['customer']['h'], 403, minutes=60, reason='Customer cannot approve')
    api.post(f'bookings/{i}/grace', cast['owner']['h'], minutes=120, reason='Customer called')
    assert api.post(f'bookings/{i}/grace', cast['owner']['h'], minutes=180, reason='Traffic')['pending_admin'] is True
    assert api.booking(cast['owner'], i)['grace_minutes'] == 120
    api.post(f'bookings/{i}/grace', cast['admin']['h'], 409, minutes=200, reason='Not what owner asked')
    api.post(f'bookings/{i}/grace', cast['admin']['h'], minutes=180, reason='Approved exception')
    assert api.booking(cast['owner'], i)['grace_minutes'] == 180


def test_at18_no_show_releases_interval(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'])
    a = slot(3)
    i = api.reserve(cast['customer'], v, a)
    api.sql("UPDATE booking SET pickup=pickup-interval '8 hours',dropoff=dropoff-interval '8 hours' WHERE id=%s", i)
    api.tick()
    assert api.booking(cast['owner'], i)['status'] == 'ST-06'
    api.get('me', cast['customer']['h'])  # ordinary No-show does not lock (only R01 does)
    api.reserve(cast['other'], v, a)


def test_at19_unpaid_fee_no_show_locks_customer(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'], percent=20)
    i = api.reserve(cast['customer'], v, slot(3))
    assert api.post(f'bookings/{i}/cancel', cast['customer']['h'])['status'] == 'ST-02'
    api.sql("UPDATE booking SET pickup=pickup-interval '8 hours',dropoff=dropoff-interval '8 hours' WHERE id=%s", i)
    api.tick()
    assert api.booking(cast['owner'], i)['status'] == 'ST-06'
    api.get('me', cast['customer']['h'], 401)
    api.post('auth/login', status=401, **cast['customer']['creds'])


def test_at14_reconfirmation_reminders(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'])
    w = api.vehicle(cast['owner'], cast['admin'])
    i = api.reserve(cast['customer'], v, slot(3))
    j = api.reserve(cast['other'], w, slot(3))
    for booking in (i, j):
        api.start_now(booking)  # inside the 30-minute window, deadline not yet passed
    api.post(f'bookings/{j}/reconfirm', cast['other']['h'])
    api.tick()
    api.tick()  # reminders are sent once
    assert [n['body'] for n in api.get('notifications', cast['customer']['h'])].count('Please reconfirm pickup') == 1
    assert 'Please reconfirm pickup' not in [n['body'] for n in api.get('notifications', cast['other']['h'])]
    missed = [n for n in api.get('notifications', cast['owner']['h']) if n['body'] == 'Reconfirmation missed']
    assert [n['link'] for n in missed] == [f'/bookings/{i}']
    assert api.booking(cast['owner'], i)['status'] == 'ST-01'  # missed reconfirmation alone never cancels


# ---------------------------------------------------------------- pickup, Cash and return

def picked_up(api, cast, cash, partial='', rate=50):
    v = api.vehicle(cast['owner'], cast['admin'], rate=rate)
    i = api.reserve(cast['customer'], v, slot(3))
    api.upload(cast['customer'], i, 'NID')
    api.start_now(i)
    body = dict(original='NID', verified=True, condition='No scratches', cash=cash, reason='Signed receipt', partial_agreement=partial)
    return v, i, body


def test_at20_missing_identity_blocks_handover(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'])
    i = api.reserve(cast['customer'], v, slot(3))
    api.start_now(i)
    body = dict(original='NID', verified=True, condition='Good', cash=10, reason='Receipt')
    api.post(f'bookings/{i}/handover/pickup', cast['owner']['h'], 409, **body)
    api.upload(cast['owner'], i, 'NID', reason='Re-captured at counter')  # P07 Owner correction
    api.post(f'bookings/{i}/handover/pickup', cast['owner']['h'], **body)


def test_at21_cash_without_handover_is_not_active(api, cast):
    v, i, _ = picked_up(api, cast, 50)
    api.post(f'bookings/{i}/cash', cast['owner']['h'], 409, kind='received', amount=10, reason='Early receipt')
    assert api.booking(cast['owner'], i)['status'] == 'ST-01'


def test_at22_full_cash_pickup(api, cast):
    v, i, body = picked_up(api, cast, 50)
    out = api.post(f'bookings/{i}/handover/pickup', cast['owner']['h'], **body)
    assert out['status'] == 'ST-03' and Decimal(out['net_due']) == 0


def test_at23_partial_cash_needs_owner_agreement(api, cast):
    v, i, body = picked_up(api, cast, 30)
    api.post(f'bookings/{i}/handover/pickup', cast['owner']['h'], 409, **body)
    body['partial_agreement'] = 'Customer pays remaining 20 at return'
    out = api.post(f'bookings/{i}/handover/pickup', cast['owner']['h'], **body)
    assert out['status'] == 'ST-03' and Decimal(out['net_due']) == 20


def test_at24_cash_above_balance_rejected_and_correction_audited(api, cast):
    v, i, body = picked_up(api, cast, 30, partial='Balance later')
    api.post(f'bookings/{i}/handover/pickup', cast['owner']['h'], **body)
    api.post(f'bookings/{i}/cash', cast['owner']['h'], 409, kind='received', amount=21, reason='Too much')
    first = api.get(f'bookings/{i}/cash', cast['customer']['h'])[0]
    out = api.post(f'bookings/{i}/cash', cast['owner']['h'], kind='received', amount=25, replaces=first['id'], reason='Typed 30, received 25')
    assert Decimal(out['net_due']) == 25
    assert len(api.get(f'bookings/{i}/cash', cast['owner']['h'])) == 3  # original, reversal, corrected entry


def test_at25_at56_at58_return_with_unpaid_balance(api, cast):
    v, i, body = picked_up(api, cast, 30, partial='Balance later')
    api.post(f'bookings/{i}/handover/pickup', cast['owner']['h'], **body)
    wrong = dict(body, original='passport', cash=0)
    api.post(f'bookings/{i}/handover/return', cast['owner']['h'], 409, **wrong)  # must hand back the same original
    out = api.post(f'bookings/{i}/handover/return', cast['owner']['h'], **dict(body, cash=0, reason='Customer received NID back'))
    assert out['status'] == 'ST-04' and Decimal(out['net_due']) == 20
    api.get('me', cast['customer']['h'])  # AT-60: no lock for unpaid rental Cash
    out = api.post(f'bookings/{i}/cash', cast['owner']['h'], kind='received', amount=15, reason='Paid later')  # AT-61
    assert Decimal(out['net_due']) == 5 and api.booking(cast['customer'], i)['status'] == 'ST-04'


def test_at26_agreed_damage_charge_recorded_separately(api, cast):
    v, i, body = picked_up(api, cast, 50)
    api.post(f'bookings/{i}/handover/pickup', cast['owner']['h'], **body)
    api.post(f'bookings/{i}/handover/return', cast['owner']['h'], **dict(body, cash=0, condition='Broken mirror'))
    out = api.post(f'bookings/{i}/cash', cast['owner']['h'], kind='damage_charge', amount=12, reason='Mirror, agreed face to face')
    assert Decimal(out['net_due']) == 12


def test_at27_one_review_after_completion(api, cast):
    v, i, body = picked_up(api, cast, 50)
    api.post(f'bookings/{i}/handover/pickup', cast['owner']['h'], **body)
    api.post(f'bookings/{i}/review', cast['customer']['h'], 409, stars=5, body='Too early')
    api.post(f'bookings/{i}/handover/return', cast['owner']['h'], **dict(body, cash=0))
    api.post(f'bookings/{i}/review', cast['other']['h'], 403, stars=1, body='Not mine')
    api.post(f'bookings/{i}/review', cast['customer']['h'], stars=4, body='Good bike')
    api.post(f'bookings/{i}/review', cast['customer']['h'], 409, stars=5, body='Again')
    assert api.get(f'vehicles/{v}/reviews')[0]['stars'] == 4


# ---------------------------------------------------------------- cancellation

def test_at28_at67_payable_fee_holds_interval(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'], rate=100, percent=10)
    a = slot(days=3)
    i = api.reserve(cast['customer'], v, a)
    assert api.get(f'bookings/{i}/cancellation-quote', cast['customer']['h'])['fee'] == '10.00'
    out = api.post(f'bookings/{i}/cancel', cast['customer']['h'])
    assert out == {'status': 'ST-02', 'fee': '10.00'}
    api.reserve(cast['other'], v, a, status=409)  # AT-31
    api.post(f'bookings/{i}/settle', cast['owner']['h'], action='paid', evidence='Collected 10 USD')  # AT-32
    assert api.booking(cast['owner'], i)['cancellation']['state'] == 'paid'
    api.reserve(cast['other'], v, a)


def test_at29_at68_at70_zero_fee_cancels_instantly_inside_24h(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'], percent=0)
    a = slot(3)
    i = api.reserve(cast['customer'], v, a)
    assert api.post(f'bookings/{i}/cancel', cast['customer']['h']) == {'status': 'ST-05', 'fee': '0.00'}
    api.get('me', cast['customer']['h'])
    api.reserve(cast['other'], v, a)


def test_at33_withdrawal_restores_reservation(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'], percent=10)
    i = api.reserve(cast['customer'], v, slot(3))
    api.post(f'bookings/{i}/cancel', cast['customer']['h'])
    api.post(f'bookings/{i}/settle', cast['owner']['h'], action='withdrawn', evidence='Telegram message from customer')
    b = api.booking(cast['owner'], i)
    assert b['status'] == 'ST-01' and b['cancellation']['state'] == 'withdrawn'
    assert all(r['kind'] != 'fee_received' for r in api.get(f'bookings/{i}/cash', cast['owner']['h']))


# ---------------------------------------------------------------- changes, replacement, extension

def test_at34_to_at36_modification_and_replacement(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'], rate=10)
    w = api.vehicle(cast['owner'], cast['admin'], rate=12)
    stranger = api.account('owner')
    x = api.vehicle(stranger, cast['admin'])
    a = slot(days=2)
    i = api.reserve(cast['customer'], v, a)
    proof = api.upload(cast['customer'], i, 'consent')
    change = dict(pickup=a.isoformat(), dropoff=(a + timedelta(days=2)).isoformat(), channel='Telegram', evidence=proof, reason='Customer agreed')
    api.post(f'bookings/{i}/change', cast['owner']['h'], 409, vehicle=x, **change)  # AT-35
    out = api.post(f'bookings/{i}/change', cast['owner']['h'], vehicle=w, **change)  # AT-36
    assert Decimal(str(out['total'])) == 24
    b = api.booking(cast['customer'], i)
    assert b['vehicle_id'] == w and b['id'] == i


def test_at37_active_extension(api, cast):
    v, i, body = picked_up(api, cast, 50)
    api.post(f'bookings/{i}/handover/pickup', cast['owner']['h'], **body)
    proof = api.upload(cast['customer'], i, 'consent')
    b = api.booking(cast['owner'], i)
    out = api.post(f'bookings/{i}/change', cast['owner']['h'], vehicle=v, pickup=b['pickup'],
                   dropoff=_plus(b['dropoff'], days=1), channel='phone', evidence=proof, reason='Extend one day')
    assert Decimal(str(out['total'])) == 100
    b = api.booking(cast['owner'], i)
    assert b['status'] == 'ST-03' and Decimal(str(b['net_due'])) == 50


def _plus(iso, **delta):
    from datetime import datetime
    return (datetime.fromisoformat(iso) + timedelta(**delta)).isoformat()


# ---------------------------------------------------------------- admin, documents, notifications

def test_at39_admin_exceptional_cancellation(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'])
    i = api.reserve(cast['customer'], v, slot(3))
    proof = api.upload(cast['owner'], i, 'evidence', reason='Vehicle stolen report')
    api.post(f'admin/bookings/{i}/intervene', cast['owner']['h'], 403, action='cancel', evidence=proof, reason='Not admin')
    api.post(f'admin/bookings/{i}/intervene', cast['admin']['h'], action='cancel', evidence=proof, reason='Police report')
    assert api.booking(cast['customer'], i)['status'] == 'ST-05'


def test_at40_document_download_permissions(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'])
    i = api.reserve(cast['customer'], v, slot(3))
    d = api.upload(cast['customer'], i, 'NID')
    assert api.t.get(f'/api/bookings/{i}/documents/{d}', headers=cast['other']['h']).status_code == 403
    assert api.t.get(f'/api/bookings/{i}/documents/{d}', headers=cast['admin']['h']).status_code == 403  # no assigned case
    assert api.t.get(f'/api/bookings/{i}/documents/{d}', headers=cast['owner']['h']).status_code == 200
    log = api.sql('SELECT allowed FROM download_log WHERE document_id=%s ORDER BY id', d)
    assert [r[0] for r in log] == [False, False, True]


def test_at41_terminal_booking_documents_scheduled_for_deletion(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'], percent=0)
    i = api.reserve(cast['customer'], v, slot(3))
    d = api.upload(cast['customer'], i, 'NID')
    assert api.sql('SELECT delete_after FROM document WHERE id=%s', d)[0][0] is None
    api.post(f'bookings/{i}/cancel', cast['customer']['h'])
    after = api.sql("SELECT delete_after-now() > interval '89 days' FROM document WHERE id=%s", d)[0][0]
    assert after is True
    api.sql("UPDATE document SET delete_after=now()-interval '1 minute' WHERE id=%s", d)
    case = api.post(f'bookings/{i}/reports', cast['customer']['h'], kind='other', reason='Dispute open')['id']
    api.tick()
    assert api.sql('SELECT deleted_at FROM document WHERE id=%s', d)[0][0] is None  # held by open dispute
    api.post(f'admin/reports/{case}', cast['admin']['h'], channel='phone', reason='Resolved', close=True)
    api.tick()
    assert api.sql('SELECT deleted_at FROM document WHERE id=%s', d)[0][0] is None  # 90 days after dispute closes


def test_at42_push_failure_keeps_in_app_notification(api, cast, monkeypatch):
    monkeypatch.setenv('RENTGO_PUSH_URL', 'https://push.invalid')
    v = api.vehicle(cast['owner'], cast['admin'], percent=0)
    api.put('device', cast['customer']['h'], token='device-token-123')
    i = api.reserve(cast['customer'], v, slot(3))
    api.post(f'bookings/{i}/cancel', cast['customer']['h'])

    def fail(kind, payload):
        raise operations.HTTPException(503, 'down')
    monkeypatch.setattr(operations, 'deliver', fail)
    from contextlib import contextmanager
    from backend.app import db
    with contextmanager(db)() as c:
        operations.push(c)
    inbox = api.get('notifications', cast['customer']['h'])
    assert inbox and inbox[0]['sent_at'] is None and inbox[0]['attempts'] >= 1
    assert api.booking(cast['customer'], i)['status'] == 'ST-05'


def test_notifications_read_state(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'], percent=0)
    i = api.reserve(cast['customer'], v, slot(3))
    api.post(f'bookings/{i}/cancel', cast['customer']['h'])
    assert api.get('notifications/unread', cast['customer']['h'])['unread'] == 1
    n = api.get('notifications', cast['customer']['h'])[0]['id']
    api.post(f'notifications/{n}/read', cast['other']['h'], 404)
    api.post(f'notifications/{n}/read', cast['customer']['h'])
    assert api.get('notifications/unread', cast['customer']['h'])['unread'] == 0


def test_at43_timeline_visibility(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'])
    i = api.reserve(cast['customer'], v, slot(3))
    assert api.get(f'bookings/{i}/timeline', cast['customer']['h'])
    api.get(f'bookings/{i}/timeline', cast['other']['h'], 403)
    api.get(f'bookings/{i}', cast['other']['h'], 403)
    assert api.get(f'bookings/{i}/timeline', cast['admin']['h'])


# ---------------------------------------------------------------- refunds and complaints (R02, R04)

def test_at44_to_at49_owner_refund_obligation(api, cast):
    v, i, body = picked_up(api, cast, 100, rate=100)
    api.post(f'bookings/{i}/handover/pickup', cast['owner']['h'], **body)
    proof = api.upload(cast['customer'], i, 'consent')
    due = (slot(days=2)).isoformat()
    out = api.post(f'bookings/{i}/agreed-price', cast['owner']['h'], total=80, evidence=proof, due_at=due, reason='Shorter rental agreed')
    assert Decimal(out['net_due']) == -20  # AT-44: Owner owes the customer 20
    out = api.post(f'bookings/{i}/cash', cast['owner']['h'], kind='refunded', amount=5, reason='First part returned')
    assert Decimal(out['net_due']) == -15  # AT-46
    api.post(f'bookings/{i}/cash', cast['owner']['h'], 409, kind='refunded', amount=20, reason='More than owed')  # AT-48
    case = api.post(f'bookings/{i}/reports', cast['customer']['h'], kind='refund', reason='15 USD not returned')['id']  # AT-62
    assert [r['id'] for r in api.get('reports', cast['other']['h'])] == []  # AT-66
    api.post(f'admin/reports/{case}', cast['admin']['h'], 409, channel='internal', reason='Closed', close=True)
    api.post(f'admin/reports/{case}', cast['admin']['h'], channel='Telegram', reason='Owner will pay Friday', close=True)  # AT-63/64
    assert any(n['body'] == 'Report updated' for n in api.get('notifications', cast['customer']['h']))
    assert Decimal(str(api.booking(cast['customer'], i)['net_due'])) == -15  # AT-49/65: no automatic refund
