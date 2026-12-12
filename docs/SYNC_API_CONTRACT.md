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

## Mandatory server guarantees

1. Enforce a database UNIQUE constraint on `operation_id` in a durable mutation-receipt table.
2. Process receipt insertion and business mutation in the same database transaction. If the key already exists, return it as accepted without applying the mutation again.
3. Validate the authenticated merchant/tenant owns every referenced record.
4. Use optimistic concurrency (`version` or `updated_at`) for mutable entities. Return a conflict instead of silently overwriting a newer version.
5. Never trust a client-provided customer balance. Recompute balances from immutable ledger entries.
6. Apply a bill, its stock movements, and its ledger entry atomically on the server.
7. Return only operation IDs actually committed by the server in `accepted`.

## Important current limitation

This repository contains the Flutter client and protocol contract only. It does not yet contain a deployed server implementation, authentication, server-side unique constraint, or remote conflict-resolution policy. Therefore the client cannot claim end-to-end sync/idempotency until a compatible backend is deployed and configured in the Sync screen.
