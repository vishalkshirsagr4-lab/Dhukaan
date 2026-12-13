# Dhukaan

**Offline-first merchant credit ledger, inventory and billing app built with Flutter.**

## Technology

- Flutter / Dart with Material 3
- SQLite via sqflite for local-first business records
- Node.js REST API with MongoDB Atlas for merchant accounts, opted-in readable business records, mutation receipts and encrypted backups
- Flutter Secure Storage for device access and backup recovery keys
- GitHub Actions for analysis, tests and Android APK builds

## Current data architecture

Dhukaan writes merchant operations to the on-device SQLite database. This allows core workflows to work without a network connection.

The Node.js API exposes:
- Merchant registration with full name, mobile number and password; login with mobile number and password (no OTP or email required).
- A `/health` endpoint that pings MongoDB.
- A protocol-v1 `/sync/batch` mutation inbox with idempotency receipts.
- An opt-in `/sync/snapshot` endpoint that transactionally replaces the signed-in merchant's readable business collections.
- Merchant-scoped encrypted snapshot upload and download at `/backup/snapshot`.
- Read-only access to legacy plaintext backups at `/backup`; new plaintext backup writes are disabled.

`/sync/snapshot` stores customers, ledger entries, products, stock movements, bills, bill items, audit records and voice notes in separate MongoDB collections. This path is off until both the server option `MONGODB_STORE_READABLE_DATA=true` and the user's in-app readable-sync consent are enabled. These records are **not encrypted in MongoDB**; database administrators can read them. It replaces that merchant's collection contents from one device's snapshot, so avoid simultaneous editing from multiple devices.

`/sync/batch` separately stores submitted mutation JSON and idempotency receipts; it is not a bidirectional replication engine. The client sends a full current snapshot to `/sync/snapshot` when the user chooses **Sync data & back up now**, then periodically after consent.

## Voice language support

The voice assistant and voice notes support one selected speech locale per recording: English, Hindi, or Kannada, when exposed by the phone's speech-recognition service. Load the available languages and choose one before speaking. If Hindi or Kannada is missing, install/enable it in the device speech-input settings; language availability and recognition quality depend on that system service. The app does not download speech models itself.

## Cloud storage and encrypted backup

The Flutter client can export the local business database and upload an opted-in readable copy to merchant-scoped MongoDB collections. It can separately encrypt the snapshot with AES-256-GCM on-device and upload ciphertext to `/backup/snapshot`. The recovery key is generated and stored on the device; it is not sent to the API.

- The first encrypted backup requires the user to save and confirm the recovery key.
- Existing encrypted cloud backups are not overwritten from a device that lacks its original recovery key.
- Restore requires the recovery key and validates/decrypts the snapshot before replacing local business tables in a SQLite transaction.
- Legacy plaintext backups are detected but are not automatically restored or overwritten.
- Automatic encrypted backup is enabled only after a successful encrypted upload and while the app has the required local key and sign-in token.

A backup is confirmed only when the app reports that the server saved it. Test restore on a separate clean installation before relying on a backup for business continuity.

## Database health check

After deploying the Node API, request `https://your-api-host.example/health` (replace the example host). A healthy response includes `"ok": true` and `"database": true`. This verifies MongoDB connectivity; separately test authentication, sync, and encrypted backup upload/restore.

## Backend setup

From `backend` (this is the recommended entry point):

```powershell
npm install
Copy-Item api\.env.example api\.env
$env:MONGODB_URI = Read-Host "MongoDB Atlas connection string"
$env:JWT_SECRET = Read-Host "Random secret (at least 32 characters)"
$env:PORT = "3000"
$env:MONGODB_STORE_READABLE_DATA = "true"
npm start
```

The API source and `.env.example` are in `backend/api`.
Readable uploads require the server flag above and a separate consent confirmation in the app.

For API verification, use a second terminal:

```powershell
npm test
Invoke-RestMethod http://localhost:3000/health
```

Configure `MONGODB_URI`, `JWT_SECRET`, and `PORT` as secrets/environment variables in your Node host. Enable `MONGODB_STORE_READABLE_DATA=true` only if you intend to store business data in readable collections. `DEEPSEEK_API_KEY` is optional. Do not commit credentials. Existing Turso data is not automatically transferred; export/import it before decommissioning the old database.

## Local development

```powershell
flutter pub get
flutter analyze
flutter test
flutter run
```

The Android emulator defaults to a local API at `http://10.0.2.2:3000`. To use a deployed server, replace the example host with its HTTPS URL:

```powershell
flutter run --dart-define=DHUKAAN_API_BASE_URL=https://your-api-host.example
flutter build apk --release --dart-define=DHUKAAN_API_BASE_URL=https://your-api-host.example
```

For a USB-connected Android phone, keep one API process running from `backend`, then use ADB reverse forwarding and the phone-local loopback URL:

```powershell
adb reverse tcp:3000 tcp:3000
flutter run --dart-define=DHUKAAN_API_BASE_URL=http://127.0.0.1:3000
```

For an installable debug APK, use the same `--dart-define` with `flutter build apk --debug`. Do not start a second API process while the first is running; `EADDRINUSE` means port 3000 is already occupied. Check `Invoke-RestMethod http://127.0.0.1:3000/health` before attempting another start.

## Current limitations / production checklist

- Readable sync replaces the merchant's complete data snapshot; avoid concurrent editing of the same merchant account from multiple devices.
- Readable MongoDB records contain customer and shop information in plaintext. Keep Atlas access restricted and enable this feature only with informed user consent.
- The account system currently has no self-service password reset, MFA, refresh-token rotation or phone ownership verification. The API applies a baseline per-mobile limit of five authentication attempts per 15-minute window; this is not a substitute for a full abuse-control strategy.
- The snapshot API has a request-size limit; larger shops need chunked or incremental backup support.
- Local SQLite is not encrypted at rest. Use synthetic data for demos until local data protection and device security controls are improved.
- The backend route tests cover API authentication, sync, and backup endpoints. SQLite migrations, transaction rollback, stock deduction, ledger calculations, and client-side encrypted restore still need dedicated tests.

## Repository policy

Active branch: `main`.
