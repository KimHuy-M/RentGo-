# RentGo

RentGo is a local development project for vehicle rental management. It contains a Flutter mobile client, a FastAPI backend, and PostgreSQL migrations.

## Project layout

- `mobile/` — Flutter app for customers, vehicle owners, and administrators.
- `backend/` — FastAPI service, worker, seed data, and tests.
- `database/` — ordered PostgreSQL schema migrations and test schema.

## Run locally

Follow the setup instructions in [mobile/README.md](mobile/README.md). Apply database migrations `001.sql` through `007.sql` before starting the backend.

## Verification

Run Flutter checks from `mobile/`:

```powershell
flutter analyze
flutter test
```

Run backend checks from the repository root with `DATABASE_URL` set to an isolated test database:

```powershell
python -m pytest backend
```
