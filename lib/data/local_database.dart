import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// Device SQLite is the source of truth for offline work. This class never
/// performs network operations.
class LocalDatabase {
  LocalDatabase._();
  static final LocalDatabase instance = LocalDatabase._();
  Database? _database;

  Future<Database> get database async {
    if (_database != null) return _database!;
    final root = await getDatabasesPath();
    _database = await openDatabase(
      p.join(root, 'dhukaan.db'),
      version: 2,
      onConfigure: (db) async => db.execute('PRAGMA foreign_keys = ON'),
      onCreate: (db, version) async {
        await _createBase(db);
        await _createExtended(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute('ALTER TABLE customers ADD COLUMN updated_at TEXT');
          await db.execute('ALTER TABLE customers ADD COLUMN sync_version INTEGER NOT NULL DEFAULT 1');
          await db.execute('ALTER TABLE ledger_entries ADD COLUMN mutation_id TEXT');
          await db.execute('ALTER TABLE ledger_entries ADD COLUMN updated_at TEXT');
          await db.execute('ALTER TABLE audit_log ADD COLUMN before_json TEXT');
          await db.execute('ALTER TABLE audit_log ADD COLUMN after_json TEXT');
          await _createExtended(db);
          await db.execute('UPDATE customers SET updated_at=created_at WHERE updated_at IS NULL');
          await db.execute('UPDATE ledger_entries SET updated_at=created_at WHERE updated_at IS NULL');
        }
      },
    );
    return _database!;
  }

  Future<void> _createBase(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE customers(
      id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL,
      phone TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL,
      updated_at TEXT, sync_version INTEGER NOT NULL DEFAULT 1)''');
    await db.execute('''CREATE TABLE ledger_entries(
      id INTEGER PRIMARY KEY AUTOINCREMENT, customer_id INTEGER NOT NULL,
      type TEXT NOT NULL CHECK(type IN ('credit','payment')),
      amount_paise INTEGER NOT NULL CHECK(amount_paise > 0),
      note TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL,
      mutation_id TEXT UNIQUE, updated_at TEXT,
      FOREIGN KEY(customer_id) REFERENCES customers(id))''');
    await db.execute('CREATE INDEX idx_ledger_customer ON ledger_entries(customer_id, created_at)');
    await db.execute('''CREATE TABLE audit_log(
      id INTEGER PRIMARY KEY AUTOINCREMENT, entity_type TEXT NOT NULL,
      entity_id INTEGER NOT NULL, action TEXT NOT NULL, details TEXT NOT NULL,
      created_at TEXT NOT NULL, before_json TEXT, after_json TEXT)''');
  }

  Future<void> _createExtended(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS products(
      id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL,
      sku TEXT NOT NULL DEFAULT '', unit TEXT NOT NULL DEFAULT 'pcs',
      purchase_price_paise INTEGER NOT NULL DEFAULT 0 CHECK(purchase_price_paise >= 0),
      selling_price_paise INTEGER NOT NULL CHECK(selling_price_paise >= 0),
      stock_quantity INTEGER NOT NULL DEFAULT 0 CHECK(stock_quantity >= 0),
      low_stock_threshold INTEGER NOT NULL DEFAULT 5 CHECK(low_stock_threshold >= 0),
      is_active INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL, mutation_id TEXT UNIQUE)''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_products_name ON products(name COLLATE NOCASE)');
    await db.execute('''CREATE TABLE IF NOT EXISTS stock_movements(
      id INTEGER PRIMARY KEY AUTOINCREMENT, product_id INTEGER NOT NULL,
      movement_type TEXT NOT NULL CHECK(movement_type IN ('opening','purchase','sale','adjustment','sale_reversal')),
      quantity_delta INTEGER NOT NULL CHECK(quantity_delta != 0),
      reference_type TEXT NOT NULL DEFAULT '', reference_id INTEGER,
      note TEXT NOT NULL DEFAULT '', mutation_id TEXT NOT NULL UNIQUE,
      created_at TEXT NOT NULL, FOREIGN KEY(product_id) REFERENCES products(id))''');
    await db.execute('''CREATE TABLE IF NOT EXISTS sales(
      id INTEGER PRIMARY KEY AUTOINCREMENT, customer_id INTEGER,
      subtotal_paise INTEGER NOT NULL CHECK(subtotal_paise >= 0),
      discount_paise INTEGER NOT NULL DEFAULT 0 CHECK(discount_paise >= 0),
      total_paise INTEGER NOT NULL CHECK(total_paise >= 0),
      paid_paise INTEGER NOT NULL DEFAULT 0 CHECK(paid_paise >= 0),
      payment_status TEXT NOT NULL CHECK(payment_status IN ('paid','partial','credit')),
      note TEXT NOT NULL DEFAULT '', mutation_id TEXT NOT NULL UNIQUE,
      created_at TEXT NOT NULL, FOREIGN KEY(customer_id) REFERENCES customers(id))''');
    await db.execute('''CREATE TABLE IF NOT EXISTS sale_items(
      id INTEGER PRIMARY KEY AUTOINCREMENT, sale_id INTEGER NOT NULL,
      product_id INTEGER NOT NULL, product_name TEXT NOT NULL,
      quantity INTEGER NOT NULL CHECK(quantity > 0),
      unit_price_paise INTEGER NOT NULL CHECK(unit_price_paise >= 0),
      line_total_paise INTEGER NOT NULL CHECK(line_total_paise >= 0),
      FOREIGN KEY(sale_id) REFERENCES sales(id),
      FOREIGN KEY(product_id) REFERENCES products(id))''');
    await db.execute('''CREATE TABLE IF NOT EXISTS payments(
      id INTEGER PRIMARY KEY AUTOINCREMENT, customer_id INTEGER, sale_id INTEGER,
      amount_paise INTEGER NOT NULL CHECK(amount_paise > 0),
      method TEXT NOT NULL DEFAULT 'cash', note TEXT NOT NULL DEFAULT '',
      mutation_id TEXT NOT NULL UNIQUE, created_at TEXT NOT NULL,
      FOREIGN KEY(customer_id) REFERENCES customers(id),
      FOREIGN KEY(sale_id) REFERENCES sales(id))''');
    await db.execute('''CREATE TABLE IF NOT EXISTS sync_queue(
      id INTEGER PRIMARY KEY AUTOINCREMENT, mutation_id TEXT NOT NULL UNIQUE,
      entity_type TEXT NOT NULL, entity_id TEXT NOT NULL, operation TEXT NOT NULL,
      payload_json TEXT NOT NULL, created_at TEXT NOT NULL,
      attempts INTEGER NOT NULL DEFAULT 0,
      status TEXT NOT NULL DEFAULT 'pending'
        CHECK(status IN ('pending','synced','conflict','failed')),
      last_error TEXT)''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_sync_pending ON sync_queue(status, created_at)');
    await db.execute('''CREATE TABLE IF NOT EXISTS reminders(
      id INTEGER PRIMARY KEY AUTOINCREMENT, customer_id INTEGER NOT NULL,
      draft_text TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'draft'
        CHECK(status IN ('draft','shared','dismissed')),
      created_at TEXT NOT NULL, FOREIGN KEY(customer_id) REFERENCES customers(id))''');
    await db.execute('''CREATE TABLE IF NOT EXISTS sync_state(
      key TEXT PRIMARY KEY, value TEXT NOT NULL, updated_at TEXT NOT NULL)''');
  }
}
