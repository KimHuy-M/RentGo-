"""Regression tests for the December code review fixes."""
from backend.conftest import slot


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
