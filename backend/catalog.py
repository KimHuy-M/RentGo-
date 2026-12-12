"""Vehicle catalog, listing moderation, booking detail, notifications and account lookup.

Shares the request transaction and helpers of backend.app like backend.operations.
"""
from datetime import date, timedelta, datetime, timezone
from decimal import Decimal
from typing import Literal
from uuid import UUID
import secrets

from fastapi import Depends, File, Query, Response, UploadFile
from pydantic import Field, AwareDatetime

from backend.app import app, db, user, booking, require, Body, Window
from backend.operations import Note, admin, inspect_file, live, visible

LOCAL = 'Asia/Phnom_Penh'
OPEN = "('ST-01','ST-02','ST-03')"


def vehicle_for(c, v, u, lock=False):
    """Return the vehicle row if the user may see it; owners and admins see unpublished listings."""
    row = c.execute('SELECT * FROM vehicle WHERE id=%s' + (' FOR UPDATE' if lock else ''), (v,)).fetchone()
    require(row, 'Unknown vehicle', 404)
    require(row['listing'] == 'published' or row['owner_id'] == u['id'] or 'admin' in u['roles'], 'Unknown vehicle', 404)
    return row


def own_vehicle(c, v, u):
    row = vehicle_for(c, v, u, lock=True)
    require(row['owner_id'] == u['id'] and 'owner' in u['roles'])
    return row


def check_period(pickup, dropoff, now):
    """P25/AT-07/AT-08/AT-10: 30-minute slots, 1 hour to 30 days lead, 24 hours to 30 days duration."""
    for t in (pickup, dropoff):
        require(t.minute in (0, 30) and not t.second and not t.microsecond, 'Use :00 or :30 times', 422)
    require(timedelta(hours=1) <= pickup - now <= timedelta(days=30), 'Pickup must be 1 hour to 30 days ahead', 422)
    require(timedelta(hours=24) <= dropoff - pickup <= timedelta(days=30), 'Rental must last 24 hours to 30 days', 422)


def charged_days(pickup, dropoff):
    seconds = int((dropoff - pickup).total_seconds())
    return -(-seconds // 86400)


# ---------------------------------------------------------------- search and detail

@app.get('/api/vehicles/search')
def search(pickup: AwareDatetime, dropoff: AwareDatetime,
           category: Literal['car', 'motorcycle', 'bicycle'] | None = None,
           location: str | None = Query(default=None, max_length=200),
           u=Depends(user), c=Depends(db)):
    """Customer search: vehicles that the reserve() function would accept for this period."""
    check_period(pickup, dropoff, datetime.now(timezone.utc))
    rows = c.execute(f"""
        SELECT v.id,v.name,v.category,v.location,v.description,v.rate,f.percent,
               (SELECT round(avg(stars),1) FROM review r JOIN booking b ON b.id=r.booking_id
                 WHERE b.vehicle_id=v.id AND NOT r.hidden) AS rating
        FROM vehicle v JOIN fee_policy f ON f.vehicle_id=v.id AND f.state='approved'
        WHERE v.listing='published' AND v.operational='available'
          AND (%(cat)s::text IS NULL OR v.category=%(cat)s)
          AND (coalesce(%(location)s,'')='' OR position(lower(%(location)s) in lower(v.location))>0)
          AND EXISTS(SELECT FROM hours h WHERE h.vehicle_id=v.id AND h.kind='pickup'
                AND h.weekday=extract(isodow FROM (%(a)s::timestamptz AT TIME ZONE '{LOCAL}'))
                AND (%(a)s::timestamptz AT TIME ZONE '{LOCAL}')::time BETWEEN h.opens AND h.closes)
          AND EXISTS(SELECT FROM hours h WHERE h.vehicle_id=v.id AND h.kind='return'
                AND h.weekday=extract(isodow FROM (%(z)s::timestamptz AT TIME ZONE '{LOCAL}'))
                AND (%(z)s::timestamptz AT TIME ZONE '{LOCAL}')::time BETWEEN h.opens AND h.closes)
          AND NOT EXISTS(SELECT FROM closure k WHERE k.vehicle_id=v.id AND (
                (k.kind IN ('pickup','both') AND k.period @> (%(a)s::timestamptz AT TIME ZONE '{LOCAL}')::date)
                OR (k.kind IN ('return','both') AND k.period @> (%(z)s::timestamptz AT TIME ZONE '{LOCAL}')::date)))
          AND NOT EXISTS(SELECT FROM booking b WHERE b.vehicle_id=v.id AND b.status IN {OPEN}
                AND tstzrange(b.pickup,b.dropoff,'[)') && tstzrange(%(a)s::timestamptz,%(z)s::timestamptz,'[)'))
        ORDER BY v.rate,v.name""", dict(a=pickup, z=dropoff, cat=category, location=location.strip() if location else None)).fetchall()
    days = charged_days(pickup, dropoff)
    for r in rows:
        r['days'] = days
        r['total'] = str((r['rate'] * days).quantize(Decimal('.01')))
    return rows


@app.get('/api/vehicles/{v}')
def vehicle_detail(v: UUID, u=Depends(user), c=Depends(db)):
    row = vehicle_for(c, v, u)
    row['hours'] = c.execute('SELECT weekday,kind,opens,closes FROM hours WHERE vehicle_id=%s ORDER BY kind,weekday,opens', (v,)).fetchall()
    row['closures'] = [dict(id=k['id'], start=k['period'].lower, end=k['period'].upper - timedelta(days=1), kind=k['kind'], reason=k['reason'])
                       for k in c.execute('SELECT id,period,kind,reason FROM closure WHERE vehicle_id=%s ORDER BY lower(period)', (v,))]
    row['requirements'] = c.execute('SELECT kind,required FROM requirement WHERE vehicle_id=%s ORDER BY kind', (v,)).fetchall()
    row['photos'] = c.execute('SELECT id,mime,bytes,position,created_at FROM photo WHERE vehicle_id=%s ORDER BY position,id', (v,)).fetchall()
    fees = c.execute("SELECT percent,state,reason,created_at FROM fee_policy WHERE vehicle_id=%s AND state IN ('approved','pending','rejected') ORDER BY id", (v,)).fetchall()
    row['fee_policy'] = next((f for f in fees if f['state'] == 'approved'), None)
    if row['owner_id'] == u['id'] or 'admin' in u['roles']:
        row['fee_history'] = fees
        row['reviews_log'] = c.execute('SELECT decision,reason,at_time FROM listing_review WHERE vehicle_id=%s ORDER BY id', (v,)).fetchall()
    return row


# ---------------------------------------------------------------- vehicle photos

def photo_metadata(c, vehicle_id):
    return c.execute('SELECT id,mime,bytes,position,created_at FROM photo WHERE vehicle_id=%s ORDER BY position,id',
                     (vehicle_id,)).fetchall()


@app.get('/api/vehicles/{v}/photos')
def photos(v: UUID, u=Depends(user), c=Depends(db)):
    """Metadata only; image bytes use the single-photo endpoint below."""
    vehicle_for(c, v, u)
    return photo_metadata(c, v)


@app.post('/api/vehicles/{v}/photos', status_code=201)
def add_photo(v: UUID, file: UploadFile = File(...), u=Depends(user), c=Depends(db)):
    """Owner-only JPEG/PNG upload for catalogue media; PDFs are private documents, never vehicle photos."""
    own_vehicle(c, v, u)
    data = file.file.read(10485761)
    require(len(data) <= 10485760, 'File exceeds 10 MB', 413)
    mime, _ = inspect_file(data)
    require(mime in ('image/jpeg', 'image/png'), 'Use a valid JPEG or PNG vehicle photo', 422)
    position = c.execute('SELECT coalesce(max(position),-1)+1 AS next FROM photo WHERE vehicle_id=%s', (v,)).fetchone()['next']
    row = c.execute('INSERT INTO photo(vehicle_id,object_key,position,mime,bytes) VALUES(%s,%s,%s,%s,%s) RETURNING id,mime,bytes,position,created_at',
                    (v, secrets.token_hex(24), position, mime, len(data))).fetchone()
    c.execute('INSERT INTO photo_file(photo_id,body) VALUES(%s,%s)', (row['id'], data))
    return row


@app.get('/api/vehicles/{v}/photos/{p}')
def photo_file(v: UUID, p: int, u=Depends(user), c=Depends(db)):
    vehicle_for(c, v, u)
    row = c.execute('SELECT p.mime,f.body FROM photo p JOIN photo_file f ON f.photo_id=p.id WHERE p.id=%s AND p.vehicle_id=%s',
                    (p, v)).fetchone()
    require(row, 'Unknown photo', 404)
    return Response(bytes(row['body']), media_type=row['mime'], headers={'Cache-Control': 'private, max-age=300', 'X-Content-Type-Options': 'nosniff'})


@app.delete('/api/vehicles/{v}/photos/{p}')
def remove_photo(v: UUID, p: int, u=Depends(user), c=Depends(db)):
    own_vehicle(c, v, u)
    require(c.execute('DELETE FROM photo WHERE id=%s AND vehicle_id=%s', (p, v)).rowcount, 'Unknown photo', 404)
    return {'removed': True}


# ---------------------------------------------------------------- owner listing management

class VehicleEdit(Body):
    name: str | None = Field(default=None, min_length=1, max_length=120)
    location: str | None = Field(default=None, min_length=1, max_length=200)
    description: str | None = Field(default=None, max_length=2000)
    registration: str | None = Field(default=None, max_length=40)
    rate: Decimal | None = Field(default=None, gt=0, max_digits=12, decimal_places=2)


@app.patch('/api/vehicles/{v}')
def edit_vehicle(v: UUID, x: VehicleEdit, u=Depends(user), c=Depends(db)):
    """Edits apply to new bookings only: confirmed bookings keep their rate snapshot (AT-13)."""
    own_vehicle(c, v, u)
    fields = x.model_dump(exclude_none=True)
    require(fields, 'Nothing to change', 422)
    c.execute('UPDATE vehicle SET ' + ','.join(f'{k}=%s' for k in fields) + ' WHERE id=%s', (*fields.values(), v))
    return vehicle_detail(v, u, c)


class Hours(Body):
    hours: list[Window] = Field(min_length=2, max_length=56)


@app.put('/api/vehicles/{v}/hours')
def set_hours(v: UUID, x: Hours, u=Depends(user), c=Depends(db)):
    own_vehicle(c, v, u)
    require({w.kind for w in x.hours} == {'pickup', 'return'}, 'Both schedules required', 422)
    require(all(w.opens < w.closes for w in x.hours), 'Opening must be before closing', 422)
    c.execute('DELETE FROM hours WHERE vehicle_id=%s', (v,))
    for w in x.hours:
        c.execute('INSERT INTO hours VALUES(%s,%s,%s,%s,%s)', (v, w.weekday, w.kind, w.opens, w.closes))
    return c.execute('SELECT weekday,kind,opens,closes FROM hours WHERE vehicle_id=%s ORDER BY kind,weekday,opens', (v,)).fetchall()


class Closure(Body):
    start: date
    end: date
    kind: Literal['pickup', 'return', 'both'] = 'both'
    reason: str = Field(default='', max_length=500)


@app.post('/api/vehicles/{v}/closures', status_code=201)
def add_closure(v: UUID, x: Closure, u=Depends(user), c=Depends(db)):
    """Temporary closure for future bookings; existing reservations are kept (P23 pattern)."""
    own_vehicle(c, v, u)
    require(x.start <= x.end, 'End must not be before start', 422)
    return c.execute("INSERT INTO closure(vehicle_id,period,kind,reason) VALUES(%s,daterange(%s,%s,'[]'),%s,%s) RETURNING id,kind",
                     (v, x.start, x.end, x.kind, x.reason)).fetchone()


@app.delete('/api/vehicles/{v}/closures/{k}')
def remove_closure(v: UUID, k: int, u=Depends(user), c=Depends(db)):
    own_vehicle(c, v, u)
    require(c.execute('DELETE FROM closure WHERE id=%s AND vehicle_id=%s', (k, v)).rowcount, 'Unknown closure', 404)
    return {'removed': True}


class Requirement(Body):
    kind: str = Field(min_length=1, max_length=64)
    required: bool


class Requirements(Body):
    documents: list[Requirement] = Field(max_length=20)


@app.put('/api/vehicles/{v}/requirements')
def set_requirements(v: UUID, x: Requirements, u=Depends(user), c=Depends(db)):
    """P06: Owner adds extra Required/Optional documents. NID/passport and car licence are always enforced."""
    own_vehicle(c, v, u)
    c.execute('DELETE FROM requirement WHERE vehicle_id=%s', (v,))
    for r in x.documents:
        c.execute('INSERT INTO requirement VALUES(%s,%s,%s) ON CONFLICT DO NOTHING', (v, r.kind.strip(), r.required))
    return c.execute('SELECT kind,required FROM requirement WHERE vehicle_id=%s ORDER BY kind', (v,)).fetchall()


class FeeRevision(Body):
    percent: Decimal = Field(ge=0, le=100, decimal_places=2)


@app.post('/api/vehicles/{v}/fee-policy', status_code=201)
def revise_fee(v: UUID, x: FeeRevision, u=Depends(user), c=Depends(db)):
    """P02: a revision waits for Admin approval and only affects new bookings."""
    own_vehicle(c, v, u)
    c.execute('INSERT INTO fee_policy(vehicle_id,percent) VALUES(%s,%s)', (v, x.percent))
    return {'state': 'pending'}


@app.post('/api/vehicles/{v}/submit')
def resubmit(v: UUID, x: FeeRevision, u=Depends(user), c=Depends(db)):
    """Send a draft or returned listing back to Admin review with its cancellation percentage."""
    row = own_vehicle(c, v, u)
    require(row['listing'] in ('draft', 'returned'), 'Listing is not editable', 409)
    require(c.execute('SELECT 1 FROM hours WHERE vehicle_id=%s', (v,)).fetchone(), 'Add opening hours first', 409)
    c.execute("UPDATE fee_policy SET state='superseded' WHERE vehicle_id=%s AND state='pending'", (v,))
    c.execute('INSERT INTO fee_policy(vehicle_id,percent) VALUES(%s,%s)', (v, x.percent))
    c.execute("UPDATE vehicle SET listing='pending' WHERE id=%s", (v,))
    return {'listing': 'pending'}


# ---------------------------------------------------------------- admin moderation

class ListingDecision(Note):
    decision: Literal['returned', 'rejected', 'hidden']


@app.post('/api/admin/vehicles/{v}/decision')
def decide_listing(v: UUID, x: ListingDecision, u=Depends(user), c=Depends(db)):
    """AT-04: return or reject a pending listing, or hide a published one, keeping the reason."""
    admin(u)
    row = c.execute('SELECT listing,owner_id FROM vehicle WHERE id=%s FOR UPDATE', (v,)).fetchone()
    require(row, 'Unknown vehicle', 404)
    allowed = ('published',) if x.decision == 'hidden' else ('pending',)
    require(row['listing'] in allowed, 'Wrong listing state', 409)
    c.execute('UPDATE vehicle SET listing=%s WHERE id=%s', (x.decision, v))
    if x.decision != 'hidden':
        c.execute("UPDATE fee_policy SET state='rejected',reason=%s,reviewer=%s,reviewed_at=now() WHERE vehicle_id=%s AND state='pending'", (x.reason, u['id'], v))
    c.execute('INSERT INTO listing_review(vehicle_id,admin_id,decision,reason) VALUES(%s,%s,%s,%s)', (v, u['id'], x.decision, x.reason))
    c.execute('INSERT INTO notification(recipient,body,link) VALUES(%s,%s,%s)', (row['owner_id'], 'Listing ' + x.decision, '/vehicles/' + str(v)))
    return {'listing': x.decision}


class FeeDecision(Note):
    approve: bool


@app.post('/api/admin/vehicles/{v}/fee-policy')
def decide_fee(v: UUID, x: FeeDecision, u=Depends(user), c=Depends(db)):
    """P02/AT-30: approving a revision supersedes the old percentage for future bookings only."""
    admin(u)
    row = c.execute('SELECT listing,owner_id FROM vehicle WHERE id=%s FOR UPDATE', (v,)).fetchone()
    require(row, 'Unknown vehicle', 404)
    require(row['listing'] == 'published', 'Review the listing instead', 409)
    pending = c.execute("SELECT id FROM fee_policy WHERE vehicle_id=%s AND state='pending' FOR UPDATE", (v,)).fetchone()
    require(pending, 'No pending revision', 409)
    if x.approve:
        c.execute("UPDATE fee_policy SET state='superseded' WHERE vehicle_id=%s AND state='approved'", (v,))
    c.execute('UPDATE fee_policy SET state=%s,reason=%s,reviewer=%s,reviewed_at=now() WHERE id=%s',
              ('approved' if x.approve else 'rejected', x.reason, u['id'], pending['id']))
    c.execute('INSERT INTO listing_review(vehicle_id,admin_id,decision,reason) VALUES(%s,%s,%s,%s)',
              (v, u['id'], 'fee ' + ('approved' if x.approve else 'rejected'), x.reason))
    c.execute('INSERT INTO notification(recipient,body,link) VALUES(%s,%s,%s)',
              (row['owner_id'], 'Cancellation policy ' + ('approved' if x.approve else 'rejected'), '/vehicles/' + str(v)))
    return {'approved': x.approve}


@app.get('/api/admin/accounts')
def find_accounts(phone: str = Query(min_length=4, max_length=16), u=Depends(user), c=Depends(db)):
    """Admin lookup by phone prefix, e.g. to grant Owner access (AT-01/AT-02)."""
    admin(u)
    rows = c.execute("""SELECT a.id,a.display_name,a.phone,a.locked,a.created_at,
            coalesce(array_agg(m.role) FILTER (WHERE m.role IS NOT NULL),'{}') AS roles
        FROM account a LEFT JOIN membership m ON m.person=a.id
        WHERE a.phone LIKE %s GROUP BY a.id ORDER BY a.phone LIMIT 20""", (phone.replace('%', '').replace('_', '') + '%',)).fetchall()
    return rows


@app.get('/api/admin/accounts/{p}/access')
def access_history(p: UUID, u=Depends(user), c=Depends(db)):
    admin(u)
    return c.execute('SELECT action,reason,actor,at_time FROM access_event WHERE person=%s ORDER BY id', (p,)).fetchall()


# ---------------------------------------------------------------- booking detail and notifications

@app.get('/api/bookings/{i}')
def booking_detail(i: UUID, u=Depends(user), c=Depends(db)):
    b = booking(c, i)
    visible(b, u)
    row = c.execute("""SELECT b.*,v.name AS vehicle_name,v.category,v.location,v.owner_id,r.net_due,
            o.display_name AS owner_name,o.phone AS owner_phone,o.uses_telegram AS owner_telegram,o.telegram_phone AS owner_telegram_phone,
            p.display_name AS customer_name,p.phone AS customer_phone,p.uses_telegram AS customer_telegram,p.telegram_phone AS customer_telegram_phone,
            b.pickup+make_interval(mins=>b.grace_minutes) AS pickup_deadline,
            EXISTS(SELECT FROM reminder m WHERE m.booking_id=b.id AND m.kind='confirmed' AND m.pickup=b.pickup) AS reconfirmed
        FROM booking b JOIN vehicle v ON v.id=b.vehicle_id JOIN account o ON o.id=v.owner_id JOIN account p ON p.id=b.customer
        LEFT JOIN rental_balance r ON r.id=b.id WHERE b.id=%s""", (i,)).fetchone()
    row['cancellation'] = c.execute('SELECT fee,state,requested_at,settled_at FROM cancellation WHERE booking_id=%s ORDER BY id DESC LIMIT 1', (i,)).fetchone()
    row['handovers'] = c.execute('SELECT kind,condition_notes,original_kind,acknowledgement,actual_at FROM handover WHERE booking_id=%s', (i,)).fetchall()
    row['requirements'] = c.execute('SELECT kind,required FROM requirement WHERE vehicle_id=%s ORDER BY kind', (row['vehicle_id'],)).fetchall()
    # This exposes the agreed revised total and any Cash-refund due date, but
    # never the underlying private consent file.
    row['arrangements'] = c.execute('SELECT kind,amount,due_at,agreement,created_at FROM arrangement WHERE booking_id=%s ORDER BY id', (i,)).fetchall()
    row['review'] = c.execute('SELECT stars,body,hidden,created_at FROM review WHERE booking_id=%s', (i,)).fetchone()
    return row


@app.post('/api/notifications/{n}/read')
def read_one(n: int, u=Depends(user), c=Depends(db)):
    require(c.execute('UPDATE notification SET read_at=coalesce(read_at,now()) WHERE id=%s AND recipient=%s', (n, u['id'])).rowcount, 'Unknown notification', 404)
    return {'read': True}


@app.post('/api/notifications/read-all')
def read_all(u=Depends(user), c=Depends(db)):
    n = c.execute('UPDATE notification SET read_at=now() WHERE recipient=%s AND read_at IS NULL', (u['id'],)).rowcount
    return {'read': n}


@app.get('/api/notifications/unread')
def unread(u=Depends(user), c=Depends(db)):
    return c.execute('SELECT count(*) AS unread FROM notification WHERE recipient=%s AND read_at IS NULL', (u['id'],)).fetchone()
