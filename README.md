# Dhukaan

Offline-first merchant credit ledger and inventory app.

## Development status

This repository is being initialized for an Android-first Flutter MVP. The first milestone focuses on reliable local data storage, customer khata, inventory, sales, and payment history. Cloud sync and additional platforms will follow after the local workflow is tested.

## Planned stack

- Flutter / Dart
- SQLite on Android (via `sqflite`)
- Repository-based data access
- Explicit transaction history for auditability

## Getting started

Install the Flutter SDK and Android Studio, then run:

```bash
flutter pub get
flutter run
```

## Current milestone

Android-first offline MVP. Do not treat cloud sync as implemented until a sync service and server-side idempotency are added and tested.
