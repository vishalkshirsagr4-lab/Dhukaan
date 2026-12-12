# Dhukaan

**Offline-first merchant credit ledger, inventory and billing app built with Flutter.**

## Technology

- Flutter / Dart with Material 3
- SQLite via sqflite for local-first business records
- Cloudflare Workers for the authenticated REST API
- Turso / libSQL for merchant accounts and cloud backup snapshots
- Flutter Secure Storage for the device access token
- GitHub Actions for analysis, tests and Android APK builds

## Account and cloud backup

Dhukaan uses an email + password merchant account. Passwords are salted and hashed in the Worker using PBKDF2; the app stores the returned bearer token in Flutter Secure Storage. The deployed API is configured as the default endpoint:

`https://dhukaan-api.vishalkshirsagr4.workers.dev`

The app remains usable offline. When signed in:
- An empty installation checks for a cloud backup and restores it.
- If an account has no cloud backup, existing local business records are uploaded as the initial backup.
- If both the device and cloud already contain records, Dhukaan does not silently overwrite either copy; the user chooses whether to restore or back up.
- A full snapshot contains customers, ledger entries, products, stock movements, bills, bill items and audit history.
- The app attempts automatic snapshots periodically while open and when it moves to the background. The Backup & Sync screen also has manual backup and restore controls.

**Important:** automatic backup requires the app to have network access and enough time to finish the request. Keep the app online periodically and use **Back up now** before uninstalling or changing devices. A backup is not confirmed until the app reports success.

## Backend setup

From `backend/worker`:

```powershell
npm install
```

Apply all Turso migrations. Set credentials only in your local PowerShell session; do not commit them:

```powershell
$env:TURSO_DATABASE_URL = Read-Host "Turso database URL"
$secure = Read-Host "Turso auth token" -AsSecureString
$ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
try {
  $env:TURSO_AUTH_TOKEN = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
  npm run db:migrate
} finally {
  [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)
  Remove-Item Env:TURSO_DATABASE_URL -ErrorAction SilentlyContinue
  Remove-Item Env:TURSO_AUTH_TOKEN -ErrorAction SilentlyContinue
}
```

Configure Cloudflare Worker secrets (enter values only at Wrangler's local prompt):

```powershell
npx wrangler secret put TURSO_DATABASE_URL
npx wrangler secret put TURSO_AUTH_TOKEN
npx wrangler secret put JWT_SECRET
npm run deploy
```

The existing deployment already has the three secrets configured; do not rotate them unless required. After applying the new migration and deploying, check:

`https://dhukaan-api.vishalkshirsagr4.workers.dev/health`

A healthy response should include `"database": true`.

## Local development

```powershell
flutter pub get
flutter analyze
flutter test
flutter run --dart-define=DHUKAAN_API_BASE_URL=https://dhukaan-api.vishalkshirsagr4.workers.dev
```

Release APK:

```powershell
flutter build apk --release --dart-define=DHUKAAN_API_BASE_URL=https://dhukaan-api.vishalkshirsagr4.workers.dev
```

## Current scope and limitations

- Cloud backup is a per-merchant JSON snapshot, not yet a row-level multi-device replication engine. Avoid editing the same account concurrently on multiple devices.
- The current account system does not yet provide email verification, password reset/recovery, MFA, refresh-token rotation, or production-grade rate limiting. A verified email delivery provider and additional security work are needed before public production launch.
- The snapshot API currently caps each backup at approximately 800 KB. Larger shops need chunked backups or normalized cloud tables.
- Local customer phone numbers are stored in SQLite without database encryption. Use test data until encryption and privacy controls are added.
- Keep a separate backup until restore has been tested on a second clean installation.

## Repository policy

Active branch: `main`.
