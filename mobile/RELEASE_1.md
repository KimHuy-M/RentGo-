# Release 1 mobile setup

Home shows published, operational vehicles ordered by review score. Search checks availability for the chosen dates. Location search matches listing text. No GPS permission is required. Profile edits the display name and Telegram number. The registered login phone stays fixed.

Owner cash is net receipts plus cancellation collections minus refunds, including reversals, for the current Cambodian calendar month. Active bookings include confirmed and handed-over rentals. Pending cancellations have a separate count. Admin counts come from the authenticated dashboard endpoint.

## Optional device alerts

In-app Alerts work independently. Device alerts are off by default. Keep provider credentials outside the repository and mobile app.

1. Deploy the updated API and run the worker with the same database. For direct delivery install backend/requirements-push.txt and set RENTGO_DIRECT_PUSH=1. Alternatively use the existing HTTPS gateway with RENTGO_PUSH_URL and RENTGO_PUSH_KEY. It must accept tokens prefixed with fcm: or apns:.
2. Android requires a Firebase Android app matching the application ID. Supply its generated string resources in android/app/src/main/res/values/firebase.xml (google_app_id, google_api_key, gcm_defaultSenderId and project_id). Set GOOGLE_APPLICATION_CREDENTIALS on the worker to the service account file with messaging permission.
3. In Xcode enable Push Notifications for Runner and sign with the matching provisioning profile. On the worker set APNS_KEY_PATH, APNS_TEAM_ID, APNS_KEY_ID and APNS_BUNDLE_ID. Set APNS_PRODUCTION=1 for production or TestFlight. Development uses the sandbox.
4. Build with --dart-define=RENTGO_PUSH=true and --dart-define=API_URL=https://YOUR_API_HOST. Enable notifications in Profile. The app refreshes registration on resume. Sign out while online to remove registration. After failed sign-out delivery removal, disable alerts in device settings.
5. Trigger a new booking event on a second account. Check background delivery, open Home → Alerts and verify the booking. Test denied permission, opt-out, logout and switching accounts. Alerts contain generic text only. Opening a system alert launches the app. Delivery retries may repeat an alert on other registered devices.

SMS recovery separately requires RENTGO_SMS_URL and RENTGO_SMS_KEY on the API. Use a disposable account to test expiry and sign-in after reset.

## Verification

Run flutter pub get, flutter analyze, flutter test and flutter build apk --debug inside mobile. Run backend tests only against a disposable database initialized with migrations 001 through 005. Verify customer search, owner cash totals, admin report counts, contact editing and document export on physical devices before release.

