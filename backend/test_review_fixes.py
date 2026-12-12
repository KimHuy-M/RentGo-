"""Regression tests for the December code review fixes."""
from datetime import timedelta

from backend.conftest import png, slot


def test_money_is_sent_as_exact_decimal_strings(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'], rate=12, percent=10)
    i = api.reserve(cast['customer'], v, slot(3))
    b = api.booking(cast['customer'], i)
    assert (b['rate'], b['total'], b['net_due'], b['fee_percent']) == ('12.00', '12.00', '12.00', '10.00')
    listed = [x for x in api.get('vehicles', cast['customer']['h']) if x['id'] == v][0]
    assert (listed['rate'], listed['percent']) == ('12.00', '10.00')


def test_one_broken_booking_does_not_block_the_deadline_job(api, cast):
    bad = api.reserve(cast['customer'], api.vehicle(cast['owner'], cast['admin'], percent=0), slot(3))
    good = api.reserve(cast['customer'], api.vehicle(cast['owner'], cast['admin'], percent=0), slot(3))
    for i in (bad, good):
        api.start_now(i, grace=0)  # pickup deadline has passed
    # Inconsistent data: Pending Cancellation without a pending fee makes check_deadline fail for this booking.
    api.sql("UPDATE booking SET status='ST-02' WHERE id=%s", bad)
    api.tick()
    assert api.booking(cast['customer'], bad)['status'] == 'ST-02'  # skipped and logged
    assert api.booking(cast['customer'], good)['status'] == 'ST-06'  # still processed
    bodies = [n['body'] for n in api.get('notifications', cast['customer']['h'])]
    assert 'Pickup deadline expired: No-show' in bodies
    assert not any('ST-0' in body for body in bodies)


def test_listing_approval_notifies_owner(api, cast):
    api.vehicle(cast['owner'], cast['admin'])
    assert 'Listing published' in [n['body'] for n in api.get('notifications', cast['owner']['h'])]


def test_invalid_fields_are_named_without_values(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'])
    i = api.reserve(cast['customer'], v, slot(3))
    out = api.post(f'bookings/{i}/reports', cast['customer']['h'], 422, kind='other', reason='x')
    assert out['detail'] == 'Invalid request fields: reason'


def test_vehicle_catalogue_photos_are_owner_managed_and_visible_to_customers(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'])
    uploaded = api.t.post(f'/api/vehicles/{v}/photos', headers=cast['owner']['h'],
                          files={'file': ('bike.png', png(), 'image/png')})
    assert uploaded.status_code == 201, uploaded.text
    photo = uploaded.json()
    detail = api.get(f'vehicles/{v}', cast['customer']['h'])
    assert [item['id'] for item in detail['photos']] == [photo['id']]
    opened = api.t.get(f'/api/vehicles/{v}/photos/{photo["id"]}', headers=cast['customer']['h'])
    assert opened.status_code == 200 and opened.headers['content-type'] == 'image/png'
    assert api.t.delete(f'/api/vehicles/{v}/photos/{photo["id"]}', headers=cast['customer']['h']).status_code == 403
    assert api.call('DELETE', f'vehicles/{v}/photos/{photo["id"]}', cast['owner']['h']) == {'removed': True}


def test_search_filters_available_vehicles_by_location(api, cast):
    phnom_penh = api.vehicle(cast['owner'], cast['admin'], location='Phnom Penh')
    api.vehicle(cast['owner'], cast['admin'], location='Siem Reap')
    pickup = slot(3)
    rows = api.get('vehicles/search', cast['customer']['h'], pickup=pickup.isoformat(), dropoff=(pickup + timedelta(days=1)).isoformat(), location='phnom')
    assert phnom_penh in [row['id'] for row in rows]
    assert all('phnom' in row['location'].lower() for row in rows)


def test_closure_can_target_only_pickup_or_only_return(api, cast):
    v = api.vehicle(cast['owner'], cast['admin'])
    pickup = slot(3)
    pickup_day = (pickup + timedelta(hours=7)).date()
    first = api.post(f'vehicles/{v}/closures', cast['owner']['h'], 201, start=str(pickup_day), end=str(pickup_day), kind='pickup', reason='Pickup counter closed')
    assert first['kind'] == 'pickup'
    api.reserve(cast['customer'], v, pickup, status=409)
    api.call('DELETE', f'vehicles/{v}/closures/{first["id"]}', cast['owner']['h'])
    return_day = pickup_day + timedelta(days=1)
    second = api.post(f'vehicles/{v}/closures', cast['owner']['h'], 201, start=str(return_day), end=str(return_day), kind='return', reason='Return counter closed')
    assert second['kind'] == 'return'
    api.reserve(cast['customer'], v, pickup, status=409)
