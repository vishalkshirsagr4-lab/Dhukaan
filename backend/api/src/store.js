import { MongoClient } from "mongodb";

let connection;
const READABLE_COLLECTIONS = [
  "customers",
  "ledger_entries",
  "products",
  "stock_movements",
  "bills",
  "bill_items",
  "audit_log",
  "voice_notes"
];

const safeOperationLogId = (value) => String(value).replace(/[^A-Za-z0-9_-]/g, "?");

async function connect(env) {
  if (!env.MONGODB_URI) throw new Error("MONGODB_URI is not configured.");
  if (!connection) {
    const client = new MongoClient(env.MONGODB_URI);
    connection = client.connect().then(async () => {
      const database = client.db(env.MONGODB_DATABASE || "dhukaan");
      await Promise.all([
        database.collection("merchants").createIndex({ id: 1 }, { unique: true }),
        database.collection("merchants").createIndex({ mobile: 1 }, { unique: true }),
        database.collection("merchants").createIndex({ email: 1 }, { unique: true }),
        database.collection("auth_rate_limits").createIndex({ rate_key: 1 }, { unique: true }),
        database.collection("merchant_mutations").createIndex({ merchant_id: 1, operation_id: 1 }, { unique: true }),
        database.collection("mutation_receipts").createIndex({ merchant_id: 1, operation_id: 1 }, { unique: true }),
        database.collection("merchant_backups").createIndex({ merchant_id: 1 }, { unique: true }),
        database.collection("merchant_snapshots").createIndex({ merchant_id: 1 }, { unique: true }),
        ...READABLE_COLLECTIONS.map((name) =>
          database.collection(name).createIndex({ merchant_id: 1, id: 1 }, { unique: true })
        )
      ]);
      await database.collection("counters").updateOne(
        { _id: "merchant" },
        { $setOnInsert: { sequence: 0 } },
        { upsert: true }
      );
      return { client, database };
    }).catch((error) => {
      connection = undefined;
      return client.close().then(() => { throw error; }, (closeError) => {
        console.error("Could not close MongoDB after initialization failed", closeError);
        throw error;
      });
    });
  }
  return connection;
}

export async function getStore(env = process.env) {
  const { client, database } = await connect(env);
  const merchants = database.collection("merchants");
  const rateLimits = database.collection("auth_rate_limits");
  const mutations = database.collection("merchant_mutations");
  const receipts = database.collection("mutation_receipts");
  const backups = database.collection("merchant_backups");
  const snapshots = database.collection("merchant_snapshots");
  const counters = database.collection("counters");

  return {
    async health() {
      await database.command({ ping: 1 });
    },
    async authRateLimited(rateKey) {
      const now = Math.floor(Date.now() / 1000);
      const rate = await rateLimits.findOneAndUpdate(
        { rate_key: rateKey },
        [{
          $set: {
            attempts: {
              $cond: [
                { $lte: [{ $ifNull: ["$window_started_at", 0] }, now - 900] },
                1,
                { $add: [{ $ifNull: ["$attempts", 0] }, 1] }
              ]
            },
            window_started_at: {
              $cond: [
                { $lte: [{ $ifNull: ["$window_started_at", 0] }, now - 900] },
                now,
                { $ifNull: ["$window_started_at", now] }
              ]
            }
          }
        }],
        { upsert: true, returnDocument: "after" }
      );
      return Number(rate.attempts) > 5;
    },
    async createMerchant(merchant) {
      const counter = await counters.findOneAndUpdate(
        { _id: "merchant" },
        { $inc: { sequence: 1 } },
        { upsert: true, returnDocument: "after" }
      );
      const id = Number(counter.sequence);
      await merchants.insertOne({ ...merchant, id });
      return id;
    },
    findMerchantByMobile(mobile) {
      return merchants.findOne({ mobile });
    },
    clearAuthRateLimit(rateKey) {
      return rateLimits.deleteOne({ rate_key: rateKey });
    },
    async getLegacyBackup(merchantId) {
      const backup = await backups.findOne({ merchant_id: merchantId });
      if (!backup) return null;
      return {
        snapshot_json: typeof backup.snapshot_json === "string" ? JSON.parse(backup.snapshot_json) : backup.snapshot_json,
        updated_at: backup.updated_at
      };
    },
    async saveMutations(batch) {
      if (!batch.length) return;
      for (let attempt = 0; ; attempt++) {
        const session = client.startSession();
        let insertedOperationIds = [];
        let duplicateOperationIds = [];
        try {
          await session.withTransaction(async () => {
            insertedOperationIds = [];
            duplicateOperationIds = [];
            for (const mutation of batch) {
              const key = { merchant_id: mutation.merchant_id, operation_id: mutation.operation_id };
              if (await receipts.findOne(key, { session })) {
                duplicateOperationIds.push(mutation.operation_id);
                continue;
              }
              await mutations.insertOne(mutation, { session });
              await receipts.insertOne({ ...key, created_at: new Date().toISOString() }, { session });
              insertedOperationIds.push(mutation.operation_id);
            }
          });
          for (const operationId of insertedOperationIds) {
            console.info(`\u001b[32m[SYNC] accepted operation ${safeOperationLogId(operationId)}\u001b[0m`);
          }
          for (const operationId of duplicateOperationIds) {
            console.info(`\u001b[33m[SYNC] duplicate operation ignored ${safeOperationLogId(operationId)}\u001b[0m`);
          }
          return;
        } catch (error) {
          if (error.code !== 11000 || attempt > 0) throw error;
        } finally {
          await session.endSession();
        }
      }
    },
    saveSnapshot(snapshot) {
      return snapshots.updateOne(
        { merchant_id: snapshot.merchant_id },
        { $set: snapshot },
        { upsert: true }
      );
    },
    getSnapshot(merchantId) {
      return snapshots.findOne({ merchant_id: merchantId });
    },
    async replaceReadableSnapshot(merchantId, tables) {
      const session = client.startSession();
      try {
        await session.withTransaction(async () => {
          for (const name of READABLE_COLLECTIONS) {
            const collection = database.collection(name);
            await collection.deleteMany({ merchant_id: merchantId }, { session });
            const rows = tables[name].map((row) => ({ ...row, merchant_id: merchantId }));
            if (rows.length) await collection.insertMany(rows, { session, ordered: true });
          }
        });
      } finally {
        await session.endSession();
      }
      return Object.fromEntries(READABLE_COLLECTIONS.map((name) => [name, tables[name].length]));
    }
  };
}

export async function closeStore() {
  if (!connection) return;
  const current = connection;
  connection = undefined;
  const { client } = await current;
  await client.close();
}
