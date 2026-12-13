import test from "node:test";
import assert from "node:assert/strict";
import { createHandler } from "../src/index.js";

function createMemoryStore() {
  const merchants = new Map();
  const attempts = new Map();
  const backups = new Map();
  const snapshots = new Map();
  const mutations = new Map();
  const readableSnapshots = new Map();
  let nextId = 1;
  return {
    async health() {},
    async authRateLimited(key) {
      const count = (attempts.get(key) || 0) + 1;
      attempts.set(key, count);
      return count > 5;
    },
    async createMerchant(merchant) {
      if ([...merchants.values()].some((item) => item.mobile === merchant.mobile)) {
        const error = new Error("duplicate key");
        error.code = 11000;
        throw error;
      }
      merchant.id = nextId++;
      merchants.set(merchant.mobile, { ...merchant });
      return merchant.id;
    },
    async findMerchantByMobile(mobile) {
      return merchants.get(mobile) || null;
    },
    async clearAuthRateLimit(key) {
      attempts.delete(key);
    },
    async getLegacyBackup(id) {
      return backups.get(id) || null;
    },
    async saveMutations(batch) {
      for (const item of batch) {
        mutations.set(`${item.merchant_id}:${item.operation_id}`, item);
      }
    },
    countMutations(operationId) {
      return [...mutations.values()].filter((item) => item.operation_id === operationId).length;
    },
    async saveSnapshot(snapshot) {
      snapshots.set(snapshot.merchant_id, snapshot);
    },
    async getSnapshot(id) {
      return snapshots.get(id) || null;
    },
    async replaceReadableSnapshot(id, tables) {
      readableSnapshots.set(id, tables);
      return Object.fromEntries(Object.entries(tables).map(([name, rows]) => [name, rows.length]));
    },
    getReadableSnapshot(id) {
      return readableSnapshots.get(id) || null;
    }
  };
}

const testStore = createMemoryStore();
const env = {
  JWT_SECRET: "test-secret-with-more-than-thirty-two-characters",
  DEEPSEEK_API_KEY: "test-key",
  MONGODB_STORE_READABLE_DATA: "true",
  fetch: async () => Response.json({ choices: [{ message: { content: "Corrected transcript." } }] })
};
const handler = createHandler({ env, getStore: async () => testStore });
const post = (path, payload, token) => handler(new Request(`http://localhost${path}`, {
  method: "POST",
  headers: {
    "content-type": "application/json",
    ...(token ? { authorization: `Bearer ${token}` } : {})
  },
  body: JSON.stringify(payload)
}));
const get = (path, token) => handler(new Request(`http://localhost${path}`, {
  headers: token ? { authorization: `Bearer ${token}` } : {}
}));
const read = async (response) => ({ status: response.status, body: await response.json() });

test("health confirms database availability", async () => {
  const result = await read(await get("/health"));
  assert.equal(result.status, 200);
  assert.equal(result.body.database, true);
});

test("register, duplicate registration, and login preserve numeric merchant IDs", async () => {
  const registered = await read(await post("/auth/register", {
    name: "  Shop   Owner ",
    mobile: "9876543210",
    password: "long-password-123"
  }));
  assert.equal(registered.status, 201);
  assert.equal(registered.body.merchant.id, 1);
  assert.equal(registered.body.merchant.name, "Shop Owner");
  assert.equal(registered.body.merchant.email, null);
  assert.ok(registered.body.token);

  const duplicate = await read(await post("/auth/register", {
    name: "Shop Owner",
    mobile: "9876543210",
    password: "long-password-123"
  }));
  assert.equal(duplicate.status, 409);

  const login = await read(await post("/auth/login", {
    mobile: "9876543210",
    password: "long-password-123"
  }));
  assert.equal(login.status, 200);
  assert.equal(login.body.merchant.id, 1);
  assert.ok(login.body.token);
});

test("authentication validation and protected /me route", async () => {
  assert.equal((await read(await post("/auth/register", { name: "x", mobile: "1", password: "123" }))).status, 400);
  assert.equal((await read(await get("/me"))).status, 401);
  const registered = await read(await post("/auth/register", {
    name: "Second Owner",
    mobile: "9876543211",
    password: "long-password-123"
  }));
  const me = await read(await get("/me", registered.body.token));
  assert.equal(me.status, 200);
  assert.equal(me.body.merchant.id, 2);
});

test("malformed requests are rejected and account attempts are throttled", async () => {
  const malformed = await handler(new Request("http://localhost/auth/register", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: "{"
  }));
  assert.equal(malformed.status, 400);
  const oversized = await handler(new Request("http://localhost/auth/register", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ value: "x".repeat(16_100) })
  }));
  assert.equal(oversized.status, 413);

  const input = {
    name: "Rate Limit Owner",
    mobile: "9876543215",
    password: "long-password-123"
  };
  assert.equal((await post("/auth/register", input)).status, 201);
  for (let attempt = 0; attempt < 4; attempt++) {
    assert.equal((await post("/auth/register", input)).status, 409);
  }
  assert.equal((await post("/auth/register", input)).status, 429);
});

test("AI assist validates authentication and returns corrected text", async () => {
  assert.equal((await read(await post("/ai/assist", { text: "hello" }))).status, 401);
  const registered = await read(await post("/auth/register", {
    name: "AI Owner",
    mobile: "9876543212",
    password: "long-password-123"
  }));
  const result = await read(await post("/ai/assist", { text: "  transcript  ", language: "en" }, registered.body.token));
  assert.equal(result.status, 200);
  assert.equal(result.body.text, "Corrected transcript.");
});

test("legacy and encrypted backup endpoints are authenticated and scoped", async () => {
  const registered = await read(await post("/auth/register", {
    name: "Backup Owner",
    mobile: "9876543213",
    password: "long-password-123"
  }));
  const token = registered.body.token;
  assert.deepEqual((await read(await get("/backup", token))).body, { exists: false });
  assert.equal((await handler(new Request("http://localhost/backup", { method: "PUT", headers: { authorization: `Bearer ${token}` } }))).status, 410);

  const absent = await read(await get("/backup/snapshot", token));
  assert.equal(absent.body.snapshot, null);
  const saved = await read(await post("/backup/snapshot", {
    format_version: 1,
    ciphertext: "abcdefghijklmnop",
    nonce: "abcdefghijklmnop"
  }, token));
  assert.equal(saved.status, 200);
  assert.equal(saved.body.saved, true);
  const restored = await read(await get("/backup/snapshot", token));
  assert.equal(restored.body.snapshot.ciphertext, "abcdefghijklmnop");
});

test("sync batch validates payloads and idempotently acknowledges operations", async () => {
  const registered = await read(await post("/auth/register", {
    name: "Sync Owner",
    mobile: "9876543214",
    password: "long-password-123"
  }));
  const token = registered.body.token;
  const operation = {
    operation_id: "operation-123",
    entity_type: "ledger_entry",
    operation: "create",
    payload: { amount_paise: 500 }
  };
  assert.equal((await read(await post("/sync/batch", { protocol_version: 2, operations: [] }, token))).status, 400);
  const result = await read(await post("/sync/batch", { protocol_version: 1, operations: [operation, operation, {}] }, token));
  assert.equal(result.status, 200);
  assert.deepEqual(result.body.accepted, ["operation-123", "operation-123"]);
  assert.equal(result.body.conflicts[0].remote.reason, "invalid_operation");
  const replay = await read(await post("/sync/batch", { protocol_version: 1, operations: [operation] }, token));
  assert.deepEqual(replay.body.accepted, ["operation-123"]);
  assert.equal(testStore.countMutations("operation-123"), 1);
  assert.equal((await read(await post("/sync/batch", { protocol_version: 1, operations: [] }))).status, 401);
});

test("readable snapshot validates tenant records and stores collection-shaped data", async () => {
  const registered = await read(await post("/auth/register", {
    name: "Readable Sync Owner",
    mobile: "9876543216",
    password: "long-password-123"
  }));
  const token = registered.body.token;
  assert.equal((await post("/sync/snapshot", {}, null)).status, 401);
  const snapshot = {
    schema_version: 1,
    tables: {
      customers: [{ id: 1, name: "Test customer", phone: "0000000000", created_at: "2026-01-01T00:00:00Z" }],
      ledger_entries: [{ id: 1, customer_id: 1, type: "credit", amount_paise: 12500, note: "", created_at: "2026-01-01T00:00:00Z" }],
      products: [{ id: 1, name: "Test product", sku: "", unit: "pcs", price_paise: 200, stock_qty: 5, low_stock_threshold: 1, is_active: 1, updated_at: "2026-01-01T00:00:00Z" }],
      stock_movements: [{ id: 1, product_id: 1, change_qty: 5, reason: "opening_stock", reference_id: null, before_qty: 0, after_qty: 5, created_at: "2026-01-01T00:00:00Z" }],
      bills: [{ id: 1, bill_uid: "bill-test", customer_id: 1, subtotal_paise: 200, paid_paise: 0, note: "", created_at: "2026-01-01T00:00:00Z" }],
      bill_items: [{ id: 1, bill_id: 1, product_id: 1, product_name: "Test product", quantity: 1, unit_price_paise: 200, line_total_paise: 200 }],
      audit_log: [{ id: 1, entity_type: "bill", entity_id: 1, action: "created", details: "", before_json: null, after_json: null, created_at: "2026-01-01T00:00:00Z" }],
      voice_notes: [{ id: 1, transcript: "Test note", language_code: "en", created_at: "2026-01-01T00:00:00Z" }]
    }
  };
  const result = await read(await post("/sync/snapshot", snapshot, token));
  assert.equal(result.status, 200);
  assert.equal(result.body.storage, "readable");
  assert.equal(result.body.counts.customers, 1);
  assert.equal(result.body.counts.bills, 1);
  const persisted = testStore.getReadableSnapshot(registered.body.merchant.id);
  assert.equal(persisted.customers[0].name, "Test customer");
  const retry = await read(await post("/sync/snapshot", snapshot, token));
  assert.equal(retry.status, 200);
  assert.equal(testStore.getReadableSnapshot(registered.body.merchant.id).customers.length, 1);

  snapshot.tables.ledger_entries[0].customer_id = 99;
  assert.equal((await read(await post("/sync/snapshot", snapshot, token))).status, 400);
});

test("readable snapshot requires explicit server-side enablement", async () => {
  const registered = await read(await post("/auth/register", {
    name: "Disabled Sync Owner",
    mobile: "9876543217",
    password: "long-password-123"
  }));
  const enabled = env.MONGODB_STORE_READABLE_DATA;
  env.MONGODB_STORE_READABLE_DATA = "false";
  try {
    assert.equal((await read(await post("/sync/snapshot", {}, registered.body.token))).status, 503);
  } finally {
    env.MONGODB_STORE_READABLE_DATA = enabled;
  }
});

test("CORS preflight and unknown routes are handled", async () => {
  const preflight = await handler(new Request("http://localhost/health", {
    method: "OPTIONS",
    headers: { origin: "https://example.test" }
  }));
  assert.equal(preflight.status, 204);
  assert.equal(preflight.headers.get("access-control-allow-origin"), "https://example.test");
  assert.equal((await read(await get("/missing"))).status, 404);
});
