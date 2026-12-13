import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'hash_chained_audit_log.dart';

/// Local-first storage. Business changes and their outbox events are designed
/// to be committed in the same SQLite transaction.
class LocalDatabase {
  LocalDatabase._();
  static final LocalDatabase instance = LocalDatabase._();
  Database? _database;
  int? _merchantScope;
  final _uuid = const Uuid();

  String newOperationId() => _uuid.v4();

  /// Switch to an isolated SQLite file for the authenticated merchant.
  /// The pre-account dhukaan.db is claimed by the first account on this device
  /// so existing local records are preserved rather than discarded.
  Future<void> setMerchantScope(int? merchantId) async {
    if (_merchantScope == merchantId) return;
    final open = _database;
    _database = null;
    if (open != null) await open.close();
    _merchantScope = merchantId;
    if (merchantId == null) return;

    final root = await getDatabasesPath();
    final target = File(p.join(root, 'dhukaan_merchant_$merchantId.db'));
    final legacy = File(p.join(root, 'dhukaan.db'));
    final claimed = File(p.join(root, 'dhukaan_legacy_claimed.marker'));
    if (await target.exists()) {
      // Claim any leftover legacy file for this first account so a later
      // account can never inherit another merchant's records.
      if (await legacy.exists() && !await claimed.exists()) {
        await claimed.writeAsString('$merchantId');
      }
      return;
    }
    if (await legacy.exists() && !await claimed.exists()) {
      await legacy.rename(target.path);
      await claimed.writeAsString('$merchantId');
    }
  }

  Future<Database> get database async {
    if (_database != null) return _database!;
    final root = await getDatabasesPath();
    _database = await openDatabase(
      p.join(root, _merchantScope == null ? 'dhukaan.db' : 'dhukaan_merchant_${_merchantScope!}.db'),
      version: 5,
      onConfigure: (db) async => db.execute('PRAGMA foreign_keys = ON'),
      onCreate: (db, version) async => _createSchema(db),
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) await _upgradeToV2(db);
        if (oldVersion < 3) await _upgradeToV3(db);
        if (oldVersion < 4) await _upgradeToV4(db);
        if (oldVersion < 5) await _upgradeToV5(db);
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
      before_json TEXT, after_json TEXT, created_at TEXT NOT NULL,
      previous_hash TEXT NOT NULL DEFAULT '', current_hash TEXT NOT NULL DEFAULT '')''');
    await _createFeatureTables(db);
  }

  Future<void> _upgradeToV2(DatabaseExecutor db) async {
    await db.execute('ALTER TABLE audit_log ADD COLUMN before_json TEXT');
    await db.execute('ALTER TABLE audit_log ADD COLUMN after_json TEXT');
    await _createFeatureTables(db);
  }

  Future<void> _upgradeToV3(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS voice_notes(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      transcript TEXT NOT NULL,
      language_code TEXT NOT NULL,
      created_at TEXT NOT NULL)''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_voice_notes_created ON voice_notes(created_at DESC)');
  }

  Future<void> _upgradeToV4(DatabaseExecutor db) async {
    await db.execute("ALTER TABLE audit_log ADD COLUMN previous_hash TEXT NOT NULL DEFAULT ''");
    await db.execute("ALTER TABLE audit_log ADD COLUMN current_hash TEXT NOT NULL DEFAULT ''");
    await HashChainedAuditLog.rebuild(db);
  }

  Future<void> _upgradeToV5(DatabaseExecutor db) async {
    final columns = await db.rawQuery('PRAGMA table_info(bills)');
    if (columns.any((column) => column['name'] == 'discount_paise')) return;
    await db.execute(
      'ALTER TABLE bills ADD COLUMN discount_paise INTEGER NOT NULL DEFAULT 0',
    );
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
      discount_paise INTEGER NOT NULL DEFAULT 0,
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
    await db.execute('''CREATE TABLE IF NOT EXISTS voice_notes(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      transcript TEXT NOT NULL,
      language_code TEXT NOT NULL,
      created_at TEXT NOT NULL)''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_voice_notes_created ON voice_notes(created_at DESC)');
    await db.execute('''CREATE TABLE IF NOT EXISTS app_settings(
      key TEXT PRIMARY KEY, value TEXT NOT NULL)''');
    await db.insert('app_settings', {'key':'low_stock_default','value':'5'},
      conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  /// Export merchant-owned business records for account-based cloud backup.
  /// Infrastructure settings and authentication tokens are deliberately excluded.
  Future<Map<String, Object?>> exportCloudSnapshot() async {
    final db = await database;
    const tables = [
      'customers',
      'ledger_entries',
      'products',
      'stock_movements',
      'bills',
      'bill_items',
      'audit_log',
      'voice_notes',
    ];
    final data = <String, Object?>{};
    for (final table in tables) {
      data[table] = await db.query(table);
    }
    return {
      'schema_version': 1,
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      'tables': data,
    };
  }

  /// Replace local business records with a validated cloud snapshot atomically.
  Future<void> importCloudSnapshot(Map<String, Object?> snapshot) async {
    if (snapshot['schema_version'] != 1 || snapshot['tables'] is! Map) {
      throw const FormatException('Unsupported Dhukaan backup format.');
    }
    final tables = Map<String, dynamic>.from(snapshot['tables'] as Map);
    const expected = [
      'customers',
      'ledger_entries',
      'products',
      'stock_movements',
      'bills',
      'bill_items',
      'audit_log',
      'voice_notes',
    ];
    if (snapshot['schema_version'] == 1 && tables['voice_notes'] == null) {
      tables['voice_notes'] = <Map<String, Object?>>[];
    }
    for (final table in expected) {
      final rows = tables[table];
      if (rows is! List || rows.any((row) => row is! Map)) {
        throw FormatException('Backup is missing valid $table records.');
      }
    }
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('bill_items');
      await txn.delete('stock_movements');
      await txn.delete('ledger_entries');
      await txn.delete('bills');
      await txn.delete('products');
      await txn.delete('customers');
      await txn.delete('audit_log');
      await txn.delete('voice_notes');
      for (final table in [
        'customers',
        'products',
        'ledger_entries',
        'bills',
        'bill_items',
        'stock_movements',
        'audit_log',
        'voice_notes',
      ]) {
        final rows = (tables[table] as List).cast<Map>();
        for (final raw in rows) {
          await txn.insert(
            table,
            Map<String, Object?>.from(raw),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }
      final auditRows = await txn.query('audit_log');
      if (HashChainedAuditLog.containsAnyHash(auditRows)) {
        if (!await HashChainedAuditLog.verifyIntegrity(txn)) {
          throw const FormatException('Cloud audit history failed its integrity check.');
        }
      } else {
        await HashChainedAuditLog.rebuild(txn);
      }
      // Pending operations belong to the previous local copy, not the restored snapshot.
      await txn.delete('sync_queue');
      await txn.delete('sync_conflicts');
    });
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
    await HashChainedAuditLog.append(
      txn,
      entityType: entityType,
      entityId: entityId,
      action: action,
      details: details,
      beforeJson: before == null ? null : jsonEncode(before),
      afterJson: after == null ? null : jsonEncode(after),
      createdAt: createdAt,
    );
  }

  Future<bool> verifyAuditIntegrity() async =>
      HashChainedAuditLog.verifyIntegrity(await database);
}
