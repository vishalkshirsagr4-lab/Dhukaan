# Dhukaan

**Offline-first merchant credit ledger and inventory app.**

Dhukaan is an Android-first Flutter application for neighborhood retailers. Its required MVP is defined by HackIgnite 1.0 problem statement PS05: offline customer credit, cash payments, inventory-linked billing, deterministic synchronization, payment reminders, financial summaries, and a complete audit history.

## Current implementation

- Flutter Material 3 dashboard
- Customer create + search
- Khata entries: credit given and payment received
- Integer paise storage to avoid floating-point money errors
- SQLite local persistence (works without internet)
- Audit records for customer and ledger creation
- Outstanding balance and today's credit summary

## PS05 implementation status

The repository is an MVP starter, not yet the complete PS05 solution. The following are still required:

- Product catalogue, stock adjustments, low-stock thresholds and alerts
- Billing with atomic stock deduction and customer-credit posting
- Durable outbox with unique mutation IDs, timestamps, retry state and idempotent server processing
- Turso cloud database accessed through a secure backend API (never embed the Turso auth token in the APK)
- Deterministic conflict policy and visible conflict-resolution history
- Editable, itemized payment reminder drafts
- Daily/monthly cashflow and credit summaries
- Complete audit history for sales, payments, stock changes, edits, sync events and conflict resolutions
- Offline/restart/reconnect/duplicate-replay/conflict tests

Do not describe cloud sync or the remaining features as complete until they are implemented and tested end-to-end.

## Run locally on Android

1. Install Flutter SDK and Android Studio.
2. Generate the Android platform runner from the project root:
   `flutter create --platforms=android --org in.dhukaan .`
3. Run:
   `flutter pub get`
   `flutter analyze`
   `flutter test`
   `flutter run`

## Database direction

- Local device database: SQLite via `sqflite` (offline source of truth for local work).
- Cloud database: Turso/libSQL.
- A backend API must mediate cloud access and keep Turso credentials server-side.
- Synchronization must use stable UUID mutation IDs, server-side uniqueness, safe retries, and an explicit conflict policy.

Current local tables: `customers`, `ledger_entries`, `audit_log`.

Money is stored as integer paise. Ledger entries are append-only; corrections should be represented by new reversing entries with an audit trail.

## Download and install the Android APK

GitHub Actions builds and tests the Android APK. On a branch or pull-request run, open the repository's **Actions** tab, select the latest **Dhukaan Android CI** run, and download the `dhukaan-android-apk` artifact.

For a permanent, easy-to-share download:

1. Create and push a version tag, for example: `git tag v0.1.0`
2. Push the tag: `git push origin v0.1.0`
3. Wait for **Dhukaan Android CI** to finish.
4. Open the repository's **Releases** page and download `app-release.apk`.
5. On the Android device, open the downloaded APK and approve the system's install prompt if asked.

The current workflow creates a CI release build for testing. It is not configured with a private Play Store signing key; configure a protected release keystore before publishing through Google Play. Android may show a confirmation before installing an APK downloaded from outside the Play Store.

## CI

Workflow: `.github/workflows/android.yml`

- Runs Flutter analyze and tests.
- Generates the Android platform runner on the GitHub-hosted build machine (the generated platform folder is not committed in this starter).
- Builds `app-release.apk` and uploads it as a 14-day workflow artifact.
- When a `v*` tag is pushed, attaches the APK to a GitHub Release.

## Branches

- `main`: project baseline
- `android-mvp`: Android-first implementation
- `feat/ps05-offline-sync-and-apk-release`: PS05 implementation work and Android APK CI
