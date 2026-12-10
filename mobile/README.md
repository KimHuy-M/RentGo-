# RentGo mobile app (Flutter)

Release 1 client for Customers, Owners and Administrators. Cash only. The FastAPI backend in `../backend` decides permissions, availability, prices and booking status; the app only displays and submits.

## Run it locally (Windows, VS Code)

1. Start PostgreSQL 16 and apply `database/001.sql` to `005.sql` to a development database (see `database/README.md`).
2. Load demo data and start the API from the repository root:

       $env:DATABASE_URL = "postgresql://postgres:<password>@localhost:5432/rentgo_dev"
       python -m backend.seed_demo
       python -m uvicorn backend.app:app --host 127.0.0.1 --port 8000

   In a second terminal with the same `DATABASE_URL`, start the worker. It expires missed pickups (ST-06) and sends reconfirmation reminders; without it, bookings stay in ST-01 after their deadline:

       python -m backend.worker

3. Start the Android emulator (VS Code: bottom-right device picker, or `emulator -avd Pixel_7a`).
4. In `mobile/`, run `flutter run` or press F5 in VS Code.

The emulator reaches your PC's API at `http://10.0.2.2:8000` (the default). For a real phone on the same Wi-Fi, start uvicorn with `--host 0.0.0.0` and run

    flutter run --dart-define=API_URL=http://<your-PC-IP>:8000

Plain HTTP is allowed in debug builds only. A release build needs an HTTPS API address.

## Demo accounts

Created by `python -m backend.seed_demo` (fictional, local only). Password: `RentGo-demo-2026`.

| Role | Phone |
|---|---|
| Admin | 010 000 001 |
| Owner | 010 000 002 |
| Customer | 010 000 003 |

## Screens

| Role | Screens |
|---|---|
| All | Sign in / create account (Telegram on primary or alternate number), Alerts (read/unread), Account |
| Customer | Explore: category, pickup and return at :00/:30 in Cambodia time, available vehicles with exact USD totals. Vehicle details and booking summary, Confirm Cash booking. Rentals: status, Cash balance, Owner contact, reconfirm pickup, cancellation with exact fee, document photo/file upload, review, report to Admin. |
| Owner | Fleet: add vehicle with weekly hours and cancellation %, Maintenance, edit price, propose fee change, closures, resubmit returned listing. Booking: resolve fee cancellation (paid, waived, withdrawn), grace up to 120 min, pickup with ID check, original document and Cash (partial exception), return with document handback and unpaid balance, Cash ledger with corrections, change dates, same-Owner replacement, extension. |
| Admin | Listings to publish, return, reject or hide; cancellation-fee approvals; reports inbox with Telegram/phone contact log, close and hide review; account lookup, enable Owner, lock and unlock with reason; grace above 120 minutes from the booking screen. |

## Checks

    flutter analyze
    flutter test

## Not built yet

- Choosing a PDF from the phone (file_picker 13 does not build with AGP 9 yet; the API accepts PDFs).
- Vehicle photos and push notification registration (Firebase).
- Password recovery screen (the API exists but needs an SMS provider).
- Admin booking intervention, refund-due date screen, and an in-app PDF viewer.
- Matching the final Figma visual design; the current look uses Material 3 defaults with the RentGo green.
