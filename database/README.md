# RentGo PostgreSQL 16

Use database/001.sql for Release 1. The root postgres.sql is an obsolete standalone experiment with different money units. Do not apply it. The Python demo still uses SQLite. Start with an empty development database and an account able to install btree_gist. From the repository root run

    createdb rentgo_dev
    psql -X -v ON_ERROR_STOP=1 -d rentgo_dev -f database/001.sql
    psql -X -v ON_ERROR_STOP=1 -d rentgo_dev -f database/002.sql
    psql -X -v ON_ERROR_STOP=1 -d rentgo_dev -f database/003.sql
    psql -X -v ON_ERROR_STOP=1 -d rentgo_dev -f database/004.sql
    psql -X -v ON_ERROR_STOP=1 -d rentgo_dev -f database/005.sql
    psql -X -v ON_ERROR_STOP=1 -d rentgo_dev -f database/006.sql
    psql -X -v ON_ERROR_STOP=1 -d rentgo_dev -f database/007.sql
    psql -X -v ON_ERROR_STOP=1 -d rentgo_dev -f database/test.sql

The migration runs once in a transaction. Tests create fictional records and roll back. Use a fresh disposable database for another migration test. Never reset a shared database.

## Integration contract

Use schema-qualified rentgo names. Call reserve(customer,vehicle,pickup,dropoff) in a transaction. Map exclusion error 23P01 to a booking conflict. Lock the vehicle before editing schedules or prices. Lock both vehicles in UUID order for replacement. Preserve the booking ID and store consent in booking_event. Booking snapshots preserve prior terms. Use explicit event kinds for replacement, reconfirmation, grace, disputes and administrative actions.

Amounts are USD decimals. Positive rental_balance.net_due means the customer owes cash. Negative means the owner owes a refund. Record corrections by reversing the exact entry and adding the corrected amount. Cancellation receipts are separate. Closure dates currently block any intersecting local calendar day. Opening and closing endpoints are inclusive. Confirm this interpretation before release.

Phase 5 must enforce authenticated ownership, role grants, status transitions, document permissions and retention, approval evidence, fee settlement, timeouts, notifications and ledger limits. Keep database access server-only and grant minimum privileges to a separate runtime role. Never store raw identity images in public paths. No production deployment is included.
