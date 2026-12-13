# Dhukaan sync API contract (protocol v1)

The Flutter app stores mutations in SQLite `sync_queue` and sends batches to `POST /sync/batch`.

## Request

```json
{
  "protocol_version": 1,
  "operations": [
    {
      "operation_id": "stable-client-generated-id",
      "entity_type": "ledger_entry",
      "entity_id": "42",
      "operation": "create",
      "payload": {"id": 42, "customer_id": 7, "type": "credit", "amount_paise": 12500},
      "created_at": "2026-12-12T10:00:00.000Z"
    }
  ]
}
```

## Success response

```json
{
  "accepted": ["stable-client-generated-id"],
  "conflicts": []
}
```

## Conflict response

HTTP `200` may return per-operation conflicts, or HTTP `409` may return a conflict body. For a per-operation conflict:

```json
{
  "accepted": [],
  "conflicts": [
    {"operation_id": "stable-client-generated-id", "remote": {"version": 4, "updated_at": "2026-12-12T10:02:00.000Z"}}
  ]
}
```

## `/sync/batch` guarantees

1. A unique `{merchant_id, operation_id}` index protects durable mutation receipts.
2. The inbox entry and receipt are inserted in one MongoDB transaction. A duplicate receipt is acknowledged without inserting the mutation twice.
3. This endpoint is an idempotent inbox; it does not itself apply operations to the readable business collections.
4. The API logs accepted and duplicate operation IDs after the transaction commits; it does not log customer payloads.

## Conflict review

The app presents local and server response data in a side-by-side conflict screen. The current `/sync/batch` implementation only returns validation reasons such as `invalid_operation`, not an authoritative server-side business record. Therefore, the app permits retrying the device copy but disables “Keep Server”; discarding local work without a real server record would risk data loss. This inbox is not multi-device conflict resolution.

## Audit history and payment reminders

Local audit entries are SHA-256 chained in SQLite. Database upgrades backfill existing entries, and old backups are re-chained on restore; current backups are checked before replacement. The audit page can verify the chain. This is tamper-evident, not tamper-proof: a privileged editor could rewrite the full chain, and removing only the newest entries cannot be detected without an external trusted checkpoint.

WhatsApp reminders can include a UPI payment URI when the merchant configures their real UPI ID in Reminder settings. The app opens an editable WhatsApp draft; the merchant reviews and sends it manually. No sample UPI ID is embedded and no message is sent automatically.

## Client sync behavior

The authenticated app assigns UUIDs to outbox operations and attempts queued sync on startup when a network is available, when connectivity returns, when the app resumes, and periodically while it is open. Transient request failures retry after 2, 4, and 8 seconds. Offline operations remain in SQLite; successful rows are marked `synced` rather than deleted, preserving local status/history. Simultaneous sync attempts in the app share one in-flight request.

Readable business snapshots require the server flag and one-time per-account consent in the app. After setup, the client uploads a fresh snapshot on reconnect. Each snapshot transaction replaces that merchant's collection records, and the unique `{merchant_id, id}` indexes prevent duplicate documents from retries. This is not multi-device conflict resolution: concurrent edits from multiple devices can still overwrite each other's snapshots.

## Readable business snapshot

`POST /sync/snapshot` accepts the current device's version-1 export from `LocalDatabase.exportCloudSnapshot()`. After both the server flag and per-account app consent are enabled, it transactionally replaces that merchant's documents in `customers`, `ledger_entries`, `products`, `stock_movements`, `bills`, `bill_items`, `audit_log`, and `voice_notes`.

This is a one-device snapshot, not conflict-resolved multi-device replication. Concurrent edits from multiple devices can overwrite each other's snapshot. Documents are stored as readable plaintext; use the encrypted `/backup/snapshot` endpoint instead when database-readable business data is not desired.
