import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:sqflite/sqflite.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'local_database.dart';

class SyncResult {
  const SyncResult({
    required this.sent,
    required this.synced,
    required this.conflicts,
    required this.failed,
  });

  final int sent;
  final int synced;
  final int conflicts;
  final int failed;
}

/// Client for the documented Dhukaan batch-sync contract.
class SyncService {
  SyncService._();

  static final instance = SyncService._();
  final local = LocalDatabase.instance;
  static const _secure = FlutterSecureStorage();
  static const _configuredApiBaseUrl = String.fromEnvironment('DHUKAAN_API_BASE_URL');

  Future<bool> get isAuthenticated async =>
      (await _secure.read(key: 'dhukaan_access_token')) != null;

  Future<void> authenticate({
    required String baseUrl,
    required String email,
    required String password,
    required bool register,
  }) async {
    final base = Uri.parse(baseUrl.trim());
    final response = await http
        .post(
          base.resolve(register ? '/auth/register' : '/auth/login'),
          headers: {'content-type': 'application/json'},
          body: jsonEncode({
            'email': email.trim(),
            'password': password,
          }),
        )
        .timeout(const Duration(seconds: 20));

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(
        data['error']?.toString() ??
            'Authentication failed (${response.statusCode}).',
      );
    }

    final token = data['token'];
    if (token is! String || token.isEmpty) {
      throw StateError('Server did not return an access token.');
    }
    await _secure.write(key: 'dhukaan_access_token', value: token);
  }

  Future<void> signOut() async =>
      _secure.delete(key: 'dhukaan_access_token');

  /// The shop-facing app never asks merchants to enter infrastructure URLs.
  /// The production API base URL is injected when the app is built.
  Future<String?> endpoint() async {
    if (_configuredApiBaseUrl.trim().isNotEmpty) {
      return _configuredApiBaseUrl.trim().replaceFirst(RegExp(r'/+

  Future<void> saveEndpoint(String value) async {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty) {
      throw ArgumentError('Enter a valid http or https URL.');
    }
    final db = await local.database;
    await db.insert(
      'app_settings',
      {'key': 'sync_endpoint', 'value': value.trim()},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> keepLocalAndRetry(int conflictId) async {
    final db = await local.database;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'sync_conflicts',
        where: 'id=? AND resolution=?',
        whereArgs: [conflictId, 'pending'],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('Conflict is no longer pending.');
      }
      final operationId = rows.first['operation_id'] as String;
      await txn.update(
        'sync_conflicts',
        {
          'resolution': 'keep_local',
          'resolved_at': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id=?',
        whereArgs: [conflictId],
      );
      await txn.update(
        'sync_queue',
        {'status': 'pending', 'last_error': null},
        where: 'operation_id=?',
        whereArgs: [operationId],
      );
      await txn.insert('audit_log', {
        'entity_type': 'sync_conflict',
        'entity_id': conflictId,
        'action': 'keep_local_retry',
        'details':
            'User chose to retry local mutation after conflict review',
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
    });
  }

  Future<SyncResult> syncNow() async {
    final base = await endpoint();
    if (base == null || base.isEmpty) {
      throw StateError('Set your sync server URL first.');
    }

    final token = await _secure.read(key: 'dhukaan_access_token');
    if (token == null) {
      throw StateError('Sign in to your merchant account before syncing.');
    }

    final db = await local.database;
    final pending = await db.query(
      'sync_queue',
      where: "status IN ('pending','retry')",
      orderBy: 'created_at ASC',
      limit: 50,
    );
    if (pending.isEmpty) {
      return const SyncResult(
        sent: 0,
        synced: 0,
        conflicts: 0,
        failed: 0,
      );
    }

    final operations = pending
        .map(
          (row) => {
            'operation_id': row['operation_id'],
            'entity_type': row['entity_type'],
            'entity_id': row['entity_id'],
            'operation': row['operation'],
            'payload': jsonDecode(row['payload_json'] as String),
            'created_at': row['created_at'],
          },
        )
        .toList();

    final response = await http
        .post(
          Uri.parse(base).resolve('/sync/batch'),
          headers: {
            'content-type': 'application/json',
            'authorization': 'Bearer $token',
          },
          body: jsonEncode({
            'protocol_version': 1,
            'operations': operations,
          }),
        )
        .timeout(const Duration(seconds: 25));

    if (response.statusCode == 409) {
      await _recordConflicts(db, pending, response.body);
      return SyncResult(
        sent: pending.length,
        synced: 0,
        conflicts: pending.length,
        failed: 0,
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await _markRetry(
        db,
        pending,
        'HTTP ${response.statusCode}: ${response.body}',
      );
      throw StateError('Sync server returned HTTP ${response.statusCode}.');
    }

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final accepted = (decoded['accepted'] as List? ?? const [])
        .map((item) => item.toString())
        .toSet();
    final conflicts = (decoded['conflicts'] as List? ?? const [])
        .whereType<Map>()
        .toList();
    final conflictIds =
        conflicts.map((item) => item['operation_id'].toString()).toSet();

    await db.transaction((txn) async {
      for (final id in accepted) {
        final match = pending.where((row) => row['operation_id'] == id);
        await txn.update(
          'sync_queue',
          {'status': 'synced', 'last_error': null},
          where: 'operation_id=?',
          whereArgs: [id],
        );
        if (match.isNotEmpty) {
          await txn.insert('audit_log', {
            'entity_type': 'sync',
            'entity_id': match.first['id'],
            'action': 'acknowledged',
            'details': 'Server acknowledged operation $id',
            'created_at': DateTime.now().toUtc().toIso8601String(),
          });
        }
      }

      for (final item in conflicts) {
        final id = item['operation_id'].toString();
        Map<String, Object?>? localRow;
        for (final candidate in pending) {
          if (candidate['operation_id'] == id) {
            localRow = candidate;
            break;
          }
        }
        if (localRow == null) continue;

        await txn.insert('sync_conflicts', {
          'operation_id': id,
          'entity_type': localRow['entity_type'],
          'entity_id': localRow['entity_id'],
          'local_json': localRow['payload_json'],
          'remote_json': jsonEncode(item['remote'] ?? {}),
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
        await txn.update(
          'sync_queue',
          {
            'status': 'conflict',
            'last_error': 'Server reported a version conflict',
          },
          where: 'operation_id=?',
          whereArgs: [id],
        );
        await txn.insert('audit_log', {
          'entity_type': 'sync_conflict',
          'entity_id': localRow['id'],
          'action': 'detected',
          'details': 'Server reported conflict for $id',
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
      }

      for (final row in pending) {
        final id = row['operation_id'] as String;
        if (!accepted.contains(id) && !conflictIds.contains(id)) {
          await txn.rawUpdate(
            "UPDATE sync_queue SET attempts=attempts+1,status='retry',last_error=? WHERE operation_id=?",
            ['No acknowledgement returned', id],
          );
        }
      }
    });

    final failed = pending.length - accepted.length - conflictIds.length;
    return SyncResult(
      sent: pending.length,
      synced: accepted.length,
      conflicts: conflictIds.length,
      failed: failed < 0 ? 0 : failed,
    );
  }

  Future<void> _markRetry(
    Database db,
    List<Map<String, Object?>> rows,
    String error,
  ) async {
    await db.transaction((txn) async {
      for (final row in rows) {
        await txn.rawUpdate(
          "UPDATE sync_queue SET attempts=attempts+1,status='retry',last_error=? WHERE operation_id=?",
          [error, row['operation_id']],
        );
      }
    });
  }

  Future<void> _recordConflicts(
    Database db,
    List<Map<String, Object?>> rows,
    String body,
  ) async {
    dynamic remote;
    try {
      remote = jsonDecode(body);
    } catch (_) {
      remote = {'body': body};
    }
    await db.transaction((txn) async {
      for (final row in rows) {
        await txn.insert('sync_conflicts', {
          'operation_id': row['operation_id'],
          'entity_type': row['entity_type'],
          'entity_id': row['entity_id'],
          'local_json': row['payload_json'],
          'remote_json': jsonEncode(remote),
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
        await txn.update(
          'sync_queue',
          {'status': 'conflict', 'last_error': 'HTTP 409 conflict'},
          where: 'operation_id=?',
          whereArgs: [row['operation_id']],
        );
      }
    });
  }
}
), '');
    }
    // Keep compatibility with a developer-configured local build.
    final db = await local.database;
    final rows = await db.query(
      'app_settings',
      where: 'key=?',
      whereArgs: ['sync_endpoint'],
      limit: 1,
    );
    return rows.isEmpty ? null : (rows.first['value'] as String).replaceFirst(RegExp(r'/+

  Future<void> saveEndpoint(String value) async {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty) {
      throw ArgumentError('Enter a valid http or https URL.');
    }
    final db = await local.database;
    await db.insert(
      'app_settings',
      {'key': 'sync_endpoint', 'value': value.trim()},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> keepLocalAndRetry(int conflictId) async {
    final db = await local.database;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'sync_conflicts',
        where: 'id=? AND resolution=?',
        whereArgs: [conflictId, 'pending'],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('Conflict is no longer pending.');
      }
      final operationId = rows.first['operation_id'] as String;
      await txn.update(
        'sync_conflicts',
        {
          'resolution': 'keep_local',
          'resolved_at': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id=?',
        whereArgs: [conflictId],
      );
      await txn.update(
        'sync_queue',
        {'status': 'pending', 'last_error': null},
        where: 'operation_id=?',
        whereArgs: [operationId],
      );
      await txn.insert('audit_log', {
        'entity_type': 'sync_conflict',
        'entity_id': conflictId,
        'action': 'keep_local_retry',
        'details':
            'User chose to retry local mutation after conflict review',
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
    });
  }

  Future<SyncResult> syncNow() async {
    final base = await endpoint();
    if (base == null || base.isEmpty) {
      throw StateError('Set your sync server URL first.');
    }

    final token = await _secure.read(key: 'dhukaan_access_token');
    if (token == null) {
      throw StateError('Sign in to your merchant account before syncing.');
    }

    final db = await local.database;
    final pending = await db.query(
      'sync_queue',
      where: "status IN ('pending','retry')",
      orderBy: 'created_at ASC',
      limit: 50,
    );
    if (pending.isEmpty) {
      return const SyncResult(
        sent: 0,
        synced: 0,
        conflicts: 0,
        failed: 0,
      );
    }

    final operations = pending
        .map(
          (row) => {
            'operation_id': row['operation_id'],
            'entity_type': row['entity_type'],
            'entity_id': row['entity_id'],
            'operation': row['operation'],
            'payload': jsonDecode(row['payload_json'] as String),
            'created_at': row['created_at'],
          },
        )
        .toList();

    final response = await http
        .post(
          Uri.parse(base).resolve('/sync/batch'),
          headers: {
            'content-type': 'application/json',
            'authorization': 'Bearer $token',
          },
          body: jsonEncode({
            'protocol_version': 1,
            'operations': operations,
          }),
        )
        .timeout(const Duration(seconds: 25));

    if (response.statusCode == 409) {
      await _recordConflicts(db, pending, response.body);
      return SyncResult(
        sent: pending.length,
        synced: 0,
        conflicts: pending.length,
        failed: 0,
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await _markRetry(
        db,
        pending,
        'HTTP ${response.statusCode}: ${response.body}',
      );
      throw StateError('Sync server returned HTTP ${response.statusCode}.');
    }

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final accepted = (decoded['accepted'] as List? ?? const [])
        .map((item) => item.toString())
        .toSet();
    final conflicts = (decoded['conflicts'] as List? ?? const [])
        .whereType<Map>()
        .toList();
    final conflictIds =
        conflicts.map((item) => item['operation_id'].toString()).toSet();

    await db.transaction((txn) async {
      for (final id in accepted) {
        final match = pending.where((row) => row['operation_id'] == id);
        await txn.update(
          'sync_queue',
          {'status': 'synced', 'last_error': null},
          where: 'operation_id=?',
          whereArgs: [id],
        );
        if (match.isNotEmpty) {
          await txn.insert('audit_log', {
            'entity_type': 'sync',
            'entity_id': match.first['id'],
            'action': 'acknowledged',
            'details': 'Server acknowledged operation $id',
            'created_at': DateTime.now().toUtc().toIso8601String(),
          });
        }
      }

      for (final item in conflicts) {
        final id = item['operation_id'].toString();
        Map<String, Object?>? localRow;
        for (final candidate in pending) {
          if (candidate['operation_id'] == id) {
            localRow = candidate;
            break;
          }
        }
        if (localRow == null) continue;

        await txn.insert('sync_conflicts', {
          'operation_id': id,
          'entity_type': localRow['entity_type'],
          'entity_id': localRow['entity_id'],
          'local_json': localRow['payload_json'],
          'remote_json': jsonEncode(item['remote'] ?? {}),
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
        await txn.update(
          'sync_queue',
          {
            'status': 'conflict',
            'last_error': 'Server reported a version conflict',
          },
          where: 'operation_id=?',
          whereArgs: [id],
        );
        await txn.insert('audit_log', {
          'entity_type': 'sync_conflict',
          'entity_id': localRow['id'],
          'action': 'detected',
          'details': 'Server reported conflict for $id',
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
      }

      for (final row in pending) {
        final id = row['operation_id'] as String;
        if (!accepted.contains(id) && !conflictIds.contains(id)) {
          await txn.rawUpdate(
            "UPDATE sync_queue SET attempts=attempts+1,status='retry',last_error=? WHERE operation_id=?",
            ['No acknowledgement returned', id],
          );
        }
      }
    });

    final failed = pending.length - accepted.length - conflictIds.length;
    return SyncResult(
      sent: pending.length,
      synced: accepted.length,
      conflicts: conflictIds.length,
      failed: failed < 0 ? 0 : failed,
    );
  }

  Future<void> _markRetry(
    Database db,
    List<Map<String, Object?>> rows,
    String error,
  ) async {
    await db.transaction((txn) async {
      for (final row in rows) {
        await txn.rawUpdate(
          "UPDATE sync_queue SET attempts=attempts+1,status='retry',last_error=? WHERE operation_id=?",
          [error, row['operation_id']],
        );
      }
    });
  }

  Future<void> _recordConflicts(
    Database db,
    List<Map<String, Object?>> rows,
    String body,
  ) async {
    dynamic remote;
    try {
      remote = jsonDecode(body);
    } catch (_) {
      remote = {'body': body};
    }
    await db.transaction((txn) async {
      for (final row in rows) {
        await txn.insert('sync_conflicts', {
          'operation_id': row['operation_id'],
          'entity_type': row['entity_type'],
          'entity_id': row['entity_id'],
          'local_json': row['payload_json'],
          'remote_json': jsonEncode(remote),
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
        await txn.update(
          'sync_queue',
          {'status': 'conflict', 'last_error': 'HTTP 409 conflict'},
          where: 'operation_id=?',
          whereArgs: [row['operation_id']],
        );
      }
    });
  }
}
), '');
  }

  Future<void> saveEndpoint(String value) async {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty) {
      throw ArgumentError('Enter a valid http or https URL.');
    }
    final db = await local.database;
    await db.insert(
      'app_settings',
      {'key': 'sync_endpoint', 'value': value.trim()},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> keepLocalAndRetry(int conflictId) async {
    final db = await local.database;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'sync_conflicts',
        where: 'id=? AND resolution=?',
        whereArgs: [conflictId, 'pending'],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('Conflict is no longer pending.');
      }
      final operationId = rows.first['operation_id'] as String;
      await txn.update(
        'sync_conflicts',
        {
          'resolution': 'keep_local',
          'resolved_at': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id=?',
        whereArgs: [conflictId],
      );
      await txn.update(
        'sync_queue',
        {'status': 'pending', 'last_error': null},
        where: 'operation_id=?',
        whereArgs: [operationId],
      );
      await txn.insert('audit_log', {
        'entity_type': 'sync_conflict',
        'entity_id': conflictId,
        'action': 'keep_local_retry',
        'details':
            'User chose to retry local mutation after conflict review',
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
    });
  }

  Future<SyncResult> syncNow() async {
    final base = await endpoint();
    if (base == null || base.isEmpty) {
      throw StateError('Set your sync server URL first.');
    }

    final token = await _secure.read(key: 'dhukaan_access_token');
    if (token == null) {
      throw StateError('Sign in to your merchant account before syncing.');
    }

    final db = await local.database;
    final pending = await db.query(
      'sync_queue',
      where: "status IN ('pending','retry')",
      orderBy: 'created_at ASC',
      limit: 50,
    );
    if (pending.isEmpty) {
      return const SyncResult(
        sent: 0,
        synced: 0,
        conflicts: 0,
        failed: 0,
      );
    }

    final operations = pending
        .map(
          (row) => {
            'operation_id': row['operation_id'],
            'entity_type': row['entity_type'],
            'entity_id': row['entity_id'],
            'operation': row['operation'],
            'payload': jsonDecode(row['payload_json'] as String),
            'created_at': row['created_at'],
          },
        )
        .toList();

    final response = await http
        .post(
          Uri.parse(base).resolve('/sync/batch'),
          headers: {
            'content-type': 'application/json',
            'authorization': 'Bearer $token',
          },
          body: jsonEncode({
            'protocol_version': 1,
            'operations': operations,
          }),
        )
        .timeout(const Duration(seconds: 25));

    if (response.statusCode == 409) {
      await _recordConflicts(db, pending, response.body);
      return SyncResult(
        sent: pending.length,
        synced: 0,
        conflicts: pending.length,
        failed: 0,
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await _markRetry(
        db,
        pending,
        'HTTP ${response.statusCode}: ${response.body}',
      );
      throw StateError('Sync server returned HTTP ${response.statusCode}.');
    }

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final accepted = (decoded['accepted'] as List? ?? const [])
        .map((item) => item.toString())
        .toSet();
    final conflicts = (decoded['conflicts'] as List? ?? const [])
        .whereType<Map>()
        .toList();
    final conflictIds =
        conflicts.map((item) => item['operation_id'].toString()).toSet();

    await db.transaction((txn) async {
      for (final id in accepted) {
        final match = pending.where((row) => row['operation_id'] == id);
        await txn.update(
          'sync_queue',
          {'status': 'synced', 'last_error': null},
          where: 'operation_id=?',
          whereArgs: [id],
        );
        if (match.isNotEmpty) {
          await txn.insert('audit_log', {
            'entity_type': 'sync',
            'entity_id': match.first['id'],
            'action': 'acknowledged',
            'details': 'Server acknowledged operation $id',
            'created_at': DateTime.now().toUtc().toIso8601String(),
          });
        }
      }

      for (final item in conflicts) {
        final id = item['operation_id'].toString();
        Map<String, Object?>? localRow;
        for (final candidate in pending) {
          if (candidate['operation_id'] == id) {
            localRow = candidate;
            break;
          }
        }
        if (localRow == null) continue;

        await txn.insert('sync_conflicts', {
          'operation_id': id,
          'entity_type': localRow['entity_type'],
          'entity_id': localRow['entity_id'],
          'local_json': localRow['payload_json'],
          'remote_json': jsonEncode(item['remote'] ?? {}),
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
        await txn.update(
          'sync_queue',
          {
            'status': 'conflict',
            'last_error': 'Server reported a version conflict',
          },
          where: 'operation_id=?',
          whereArgs: [id],
        );
        await txn.insert('audit_log', {
          'entity_type': 'sync_conflict',
          'entity_id': localRow['id'],
          'action': 'detected',
          'details': 'Server reported conflict for $id',
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
      }

      for (final row in pending) {
        final id = row['operation_id'] as String;
        if (!accepted.contains(id) && !conflictIds.contains(id)) {
          await txn.rawUpdate(
            "UPDATE sync_queue SET attempts=attempts+1,status='retry',last_error=? WHERE operation_id=?",
            ['No acknowledgement returned', id],
          );
        }
      }
    });

    final failed = pending.length - accepted.length - conflictIds.length;
    return SyncResult(
      sent: pending.length,
      synced: accepted.length,
      conflicts: conflictIds.length,
      failed: failed < 0 ? 0 : failed,
    );
  }

  Future<void> _markRetry(
    Database db,
    List<Map<String, Object?>> rows,
    String error,
  ) async {
    await db.transaction((txn) async {
      for (final row in rows) {
        await txn.rawUpdate(
          "UPDATE sync_queue SET attempts=attempts+1,status='retry',last_error=? WHERE operation_id=?",
          [error, row['operation_id']],
        );
      }
    });
  }

  Future<void> _recordConflicts(
    Database db,
    List<Map<String, Object?>> rows,
    String body,
  ) async {
    dynamic remote;
    try {
      remote = jsonDecode(body);
    } catch (_) {
      remote = {'body': body};
    }
    await db.transaction((txn) async {
      for (final row in rows) {
        await txn.insert('sync_conflicts', {
          'operation_id': row['operation_id'],
          'entity_type': row['entity_type'],
          'entity_id': row['entity_id'],
          'local_json': row['payload_json'],
          'remote_json': jsonEncode(remote),
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
        await txn.update(
          'sync_queue',
          {'status': 'conflict', 'last_error': 'HTTP 409 conflict'},
          where: 'operation_id=?',
          whereArgs: [row['operation_id']],
        );
      }
    });
  }
}
