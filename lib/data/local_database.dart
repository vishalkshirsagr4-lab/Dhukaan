import 'dart:convert';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// Local-first storage. Business changes and their outbox events are designed
/// to be committed in the same SQLite transaction.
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
      onCreate: (db, version) async => _createSchema(db),
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) await _upgradeToV2(db);
      },
    );
    return _database!;
  }

  Future<void> _createSchema(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE customers(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL, phone TEXT NOT NULL DEFAULT '',
      created_at TEXT NOT NULL)''');
    await db.execute('''CREATE TABLE ledger_entries(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      customer_id INTEGER NOT NULL,
      type TEXT NOT NULL CHECK(type IN ('credit','payment')),
      amount_paise INTEGER NOT NULL CHECK(amount_paise > 0),
      note TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL,
      FOREIGN KEY(customer_id) REFERENCES customers(id))''');
    await db.execute('CREATE INDEX idx_ledger_customer ON ledger_entries(customer_id, created_at)');
    await db.execute('''CREATE TABLE audit_log(
      id INTEGER PRIMARY KEY AUTOINCREMENT, entity_type TEXT NOT NULL,
      entity_id INTEGER NOT NULL, action TEXT NOT NULL, details TEXT NOT NULL,
      before_json TEXT, after_json TEXT, created_at TEXT NOT NULL)''');
    await _createFeatureTables(db);
  }

  Future<void> _upgradeToV2(DatabaseExecutor db) async {
    await db.execute('ALTER TABLE audit_log ADD COLUMN before_json TEXT');
    await db.execute('ALTER TABLE audit_log ADD COLUMN after_json TEXT');
    await _createFeatureTables(db);
  }

  Future<void> _createFeatureTables(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS products(
      id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL,
      sku TEXT NOT NULL DEFAULT '', unit TEXT NOT NULL DEFAULT 'pcs',
      price_paise INTEGER NOT NULL CHECK(price_paise >= 0),
      stock_qty REAL NOT NULL DEFAULT 0 CHECK(stock_qty >= 0),
      low_stock_threshold REAL NOT NULL DEFAULT 5 CHECK(low_stock_threshold >= 0),
      is_active INTEGER NOT NULL DEFAULT 1, updated_at TEXT NOT NULL)''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_products_name ON products(name COLLATE NOCASE)');
    await db.execute('''CREATE TABLE IF NOT EXISTS stock_movements(
      id INTEGER PRIMARY KEY AUTOINCREMENT, product_id INTEGER NOT NULL,
      change_qty REAL NOT NULL, reason TEXT NOT NULL, reference_id TEXT,
      before_qty REAL NOT NULL, after_qty REAL NOT NULL, created_at TEXT NOT NULL,
      FOREIGN KEY(product_id) REFERENCES products(id))''');
    await db.execute('''CREATE TABLE IF NOT EXISTS bills(
      id INTEGER PRIMARY KEY AUTOINCREMENT, bill_uid TEXT NOT NULL UNIQUE,
      customer_id INTEGER, subtotal_paise INTEGER NOT NULL,
      paid_paise INTEGER NOT NULL DEFAULT 0, note TEXT NOT NULL DEFAULT '',
      created_at TEXT NOT NULL,
      FOREIGN KEY(customer_id) REFERENCES customers(id))''');
    await db.execute('''CREATE TABLE IF NOT EXISTS bill_items(
      id INTEGER PRIMARY KEY AUTOINCREMENT, bill_id INTEGER NOT NULL,
      product_id INTEGER NOT NULL, product_name TEXT NOT NULL,
      quantity REAL NOT NULL CHECK(quantity > 0),
      unit_price_paise INTEGER NOT NULL, line_total_paise INTEGER NOT NULL,
      FOREIGN KEY(bill_id) REFERENCES bills(id) ON DELETE CASCADE,
      FOREIGN KEY(product_id) REFERENCES products(id))''');
    await db.execute('''CREATE TABLE IF NOT EXISTS sync_queue(
      id INTEGER PRIMARY KEY AUTOINCREMENT, operation_id TEXT NOT NULL UNIQUE,
      entity_type TEXT NOT NULL, entity_id TEXT NOT NULL,
      operation TEXT NOT NULL, payload_json TEXT NOT NULL,
      created_at TEXT NOT NULL, attempts INTEGER NOT NULL DEFAULT 0,
      status TEXT NOT NULL DEFAULT 'pending', last_error TEXT)''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_sync_status ON sync_queue(status, created_at)');
    await db.execute('''CREATE TABLE IF NOT EXISTS sync_conflicts(
      id INTEGER PRIMARY KEY AUTOINCREMENT, operation_id TEXT NOT NULL,
      entity_type TEXT NOT NULL, entity_id TEXT NOT NULL,
      local_json TEXT NOT NULL, remote_json TEXT NOT NULL,
      resolution TEXT NOT NULL DEFAULT 'pending',
      resolved_at TEXT, created_at TEXT NOT NULL)''');
    await db.execute('''CREATE TABLE IF NOT EXISTS app_settings(
      key TEXT PRIMARY KEY, value TEXT NOT NULL)''');
    await db.insert('app_settings', {'key':'low_stock_default','value':'5'},
      conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<void> enqueue(DatabaseExecutor txn, {
    required String operationId, required String entityType,
    required String entityId, required String operation,
    required Map<String, Object?> payload, required String createdAt,
  }) async {
    await txn.insert('sync_queue', {
      'operation_id': operationId, 'entity_type': entityType,
      'entity_id': entityId, 'operation': operation,
      'payload_json': jsonEncode(payload), 'created_at': createdAt,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<void> audit(DatabaseExecutor txn, {
    required String entityType, required int entityId,
    required String action, required String details,
    Map<String, Object?>? before, Map<String, Object?>? after,
    required String createdAt,
  }) async {
    await txn.insert('audit_log', {
      'entity_type': entityType, 'entity_id': entityId,
      'action': action, 'details': details,
      'before_json': before == null ? null : jsonEncode(before),
      'after_json': after == null ? null : jsonEncode(after),
      'created_at': createdAt,
    });
  }
}
