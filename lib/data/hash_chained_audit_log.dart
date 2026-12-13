import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

class HashChainedAuditLog {
  static Future<int> append(
    DatabaseExecutor db, {
    required String entityType,
    required int entityId,
    required String action,
    required String details,
    String? beforeJson,
    String? afterJson,
    required String createdAt,
  }) async {
    final previous = await db.query(
      'audit_log',
      columns: ['current_hash'],
      orderBy: 'id DESC',
      limit: 1,
    );
    final previousHash = previous.isEmpty
        ? ''
        : previous.single['current_hash'] as String;
    final id = await db.insert('audit_log', {
      'entity_type': entityType,
      'entity_id': entityId,
      'action': action,
      'details': details,
      'before_json': beforeJson,
      'after_json': afterJson,
      'created_at': createdAt,
      'previous_hash': previousHash,
      'current_hash': '',
    });
    final row = {
      'id': id,
      'entity_type': entityType,
      'entity_id': entityId,
      'action': action,
      'details': details,
      'before_json': beforeJson,
      'after_json': afterJson,
      'created_at': createdAt,
    };
    final currentHash = _hash(row, previousHash);
    await db.update(
      'audit_log',
      {'current_hash': currentHash},
      where: 'id=?',
      whereArgs: [id],
    );
    return id;
  }

  static Future<void> rebuild(DatabaseExecutor db) async {
    final rows = await db.query('audit_log', orderBy: 'id ASC');
    var previousHash = '';
    for (final row in rows) {
      final currentHash = _hash(row, previousHash);
      await db.update(
        'audit_log',
        {'previous_hash': previousHash, 'current_hash': currentHash},
        where: 'id=?',
        whereArgs: [row['id']],
      );
      previousHash = currentHash;
    }
  }

  static Future<bool> verifyIntegrity(DatabaseExecutor db) async {
    final rows = await db.query('audit_log', orderBy: 'id ASC');
    var previousHash = '';
    for (final row in rows) {
      if (row['previous_hash'] != previousHash) return false;
      final expectedHash = _hash(row, previousHash);
      if (row['current_hash'] != expectedHash) return false;
      previousHash = expectedHash;
    }
    return true;
  }

  static String _hash(Map<String, Object?> row, String previousHash) {
    final stableFields = [
      row['id'],
      row['entity_type'],
      row['entity_id'],
      row['action'],
      row['details'],
      row['before_json'],
      row['after_json'],
      row['created_at'],
      previousHash,
    ];
    return sha256.convert(utf8.encode(jsonEncode(stableFields))).toString();
  }

  static bool containsAnyHash(List<Map<String, Object?>> rows) =>
      rows.any((row) => (row['current_hash'] as String?)?.isNotEmpty == true);
}
