# Dhukaan

**Offline-first merchant credit ledger and inventory app.**

This repository is being developed Android-first with Flutter. The current starter milestone contains a local SQLite database, customer records, credit/payment entries, a dashboard, and an audit log.

## Current implementation

- Flutter Material 3 dashboard
- Customer create + search
- Khata entries: credit given and payment received
- Integer paise storage to avoid floating-point money errors
- SQLite local persistence (works without internet)
- Audit records for customer and ledger creation
- Outstanding balance and today's credit summary

## Not implemented yet

- Inventory / product management and stock-linked billing
- Background sync, server API, conflict resolution, and server-side idempotency
- Authentication, backups, export, and multi-device support
- iOS, web, Windows, macOS, and Linux platform runners

These are intentionally separate milestones; this starter must not be described as having cloud sync.

## Run on Android

1. Install Flutter SDK and Android Studio.
2. Generate the Android platform runner once (from the project root):
   `flutter create --platforms=android --org in.dhukaan .`
3. Run:
   `flutter pub get`
   `flutter analyze`
   `flutter test`
   `flutter run`

The generated Android runner is machine/toolchain-specific and should be committed after verifying it with the installed Flutter version.

## Database

SQLite database: `dhukaan.db`

Tables: `customers`, `ledger_entries`, `audit_log`.

Money is stored as integer paise. Ledger entries are append-only in this milestone; do not edit historical entries in place. Corrections should be implemented as reversing/new entries with an audit trail.

## Branches

- `main`: project baseline
- `android-mvp`: Android-first implementation
