import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:dhukaan/data/hash_chained_audit_log.dart';

void main() {
  late Database database;

  setUp(() async {
    sqfliteFfiInit();
    database = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await database.execute('''CREATE TABLE audit_log(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      entity_type TEXT NOT NULL,
      entity_id INTEGER NOT NULL,
      action TEXT NOT NULL,
      details TEXT NOT NULL,
      before_json TEXT,
      after_json TEXT,
      created_at TEXT NOT NULL,
      previous_hash TEXT NOT NULL DEFAULT '',
      current_hash TEXT NOT NULL DEFAULT ''
    )''');
  });

  tearDown(() => database.close());

  test('appended entries verify and edits are detected', () async {
    await HashChainedAuditLog.append(
      database,
      entityType: 'customer',
      entityId: 7,
      action: 'created',
      details: 'Customer created',
      afterJson: '{"name":"Asha"}',
      createdAt: '2025-01-01T10:00:00Z',
    );
    await HashChainedAuditLog.append(
      database,
      entityType: 'ledger',
      entityId: 8,
      action: 'payment',
      details: 'Payment recorded',
      createdAt: '2025-01-01T10:01:00Z',
    );

    expect(await HashChainedAuditLog.verifyIntegrity(database), isTrue);
    await database.update(
      'audit_log',
      {'details': 'Edited after the fact'},
      where: 'id=1',
    );
    expect(await HashChainedAuditLog.verifyIntegrity(database), isFalse);
  });

  test('legacy rows can be backfilled into a verifiable chain', () async {
    await database.insert('audit_log', {
      'entity_type': 'customer',
      'entity_id': 2,
      'action': 'created',
      'details': 'Legacy event',
      'created_at': '2024-01-01T00:00:00Z',
    });

    expect(await HashChainedAuditLog.verifyIntegrity(database), isFalse);
    await HashChainedAuditLog.rebuild(database);
    expect(await HashChainedAuditLog.verifyIntegrity(database), isTrue);
  });
}
