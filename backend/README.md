# Development API

Use a disposable PostgreSQL 16 database. From the repository root set DATABASE_URL to its PostgreSQL connection URI in your environment. Never commit credentials. Apply database/001.sql once, then database/002.sql, database/003.sql, database/004.sql, database/005.sql, database/006.sql and database/007.sql in order with psql -X -v ON_ERROR_STOP=1. Use a separate restricted runtime database account in deployment.

    python -m pip install -r backend/requirements.txt
    python -m uvicorn backend.app:app --host 127.0.0.1

Open http://127.0.0.1:8000/docs. Register with international phone and a password of 12–128 characters. Log in and enter the returned bearer token in Authorize. Sessions expire after 12 hours. For a trusted first administrator only, a database operator must verify the account and insert its UUID into rentgo.membership with role admin. Never expose that operation publicly. The admin can grant owner rights to a separate registered account. Weekdays run Monday 1 through Sunday 7. Use timezone-aware timestamps. Record actual full cancellation Cash before selecting paid. Withdrawal evidence must document both parties' consent.

Run python -m pytest backend only against an isolated test database with fixture creation privileges. Tests persist fictional rows. The original root api.py and Start.bat still run the independent SQLite prototype.

## Rental operations

Run python -m backend.worker alongside the API with the same DATABASE_URL. Supervise and restart it on failure. It checks deadlines and reminders every 15 seconds, removes expired sessions and eligible documents, and attempts push delivery. Use /docs for request bodies. Upload private files as multipart with kind NID, passport, license, consent or another required label. Pickup requires the original document and acknowledgement. Return can leave a balance. Positive net_due means the customer owes cash. Negative means the owner owes a refund.

For SMS recovery configure RENTGO_SMS_URL and RENTGO_SMS_KEY. The trusted HTTPS gateway receives phone, code and expires_minutes. For push configure RENTGO_PUSH_URL and RENTGO_PUSH_KEY. The gateway receives token, message and id. Both use bearer authentication. Deduplicate push by notification id and device. Remove device registration before signing out. No provider credentials are committed. Never log recovery codes. Recovery expires in ten minutes. Use verified test phone numbers only.

Development only. Use fictional evidence. Before live deployment implement phone verification, approve privacy and retention rules, configure delete_after, protect storage and backups, scan uploads, enforce request size at the proxy, restrict runtime database privileges and configure TLS. No live delivery has been verified. Locked accounts currently require external support. Root Start.bat remains the separate SQLite demo.

## Catalog, moderation and notifications (Phase 5 completion)

- `GET /api/vehicles/search?pickup=&dropoff=&category=` lists vehicles that can be reserved for that period, with charged days and USD total.
- `GET /api/vehicles/{id}` shows hours, closures, extra document requirements and the approved cancellation percentage. Owners and admins also see fee history and review decisions.
- Owners: `PATCH /api/vehicles/{id}`, `PUT .../hours`, `POST/DELETE .../closures`, `PUT .../requirements`, `POST .../fee-policy` (revision waits for Admin) and `POST .../submit` (resubmit a returned listing). Changes never alter confirmed bookings.
- Admins: `POST /api/admin/vehicles/{id}/decision` (returned, rejected or hidden, with reason), `POST /api/admin/vehicles/{id}/fee-policy`, `GET /api/admin/accounts?phone=` and `GET /api/admin/accounts/{id}/access`.
- `GET /api/bookings/{id}` gives one booking with both parties' contact details, balance, cancellation, handovers and review.
- `GET /api/notifications/unread`, `POST /api/notifications/{id}/read` and `POST /api/notifications/read-all`.
- Registration accepts `uses_telegram` and an optional `telegram_phone`.
- Identity files of a finished, cancelled or No-show booking are scheduled for deletion after 90 days. An open report holds them, and closing it keeps them at least 90 more days.

## Running the tests on Windows

Install PostgreSQL 16, create a disposable database such as `rentgo_test`, apply 001.sql to 007.sql, then from the repository root:

    $env:DATABASE_URL = "postgresql://postgres:<password>@localhost:5432/rentgo_test"
    python -m pytest -q backend

`backend/test_acceptance.py` names each test after its AT ID in Notion 08. See `backend/TEST_RESULTS.md`.
