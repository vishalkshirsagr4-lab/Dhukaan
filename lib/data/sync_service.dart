import 'dart:convert';
import 'package:flutter/foundation.dart';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:sqflite/sqflite.dart';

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

class SyncService {
  SyncService._();
  static final instance = SyncService._();
  final local = LocalDatabase.instance;
  static const _secure = FlutterSecureStorage();
  final ValueNotifier<bool> authState = ValueNotifier<bool>(false);

  Future<void> refreshAuthState() async {
    final token = await _secure.read(key: 'dhukaan_access_token');
    final rawProfile = await _secure.read(key: 'dhukaan_merchant_profile');
    if (token == null || token.isEmpty || rawProfile == null) {
      await local.setMerchantScope(null);
      authState.value = false;
      return;
    }
    try {
      final profile = jsonDecode(rawProfile) as Map<String, dynamic>;
      final id = (profile['id'] as num).toInt();
      await local.setMerchantScope(id);
      authState.value = true;
    } catch (_) {
      await _secure.delete(key: 'dhukaan_access_token');
      await _secure.delete(key: 'dhukaan_merchant_profile');
      await local.setMerchantScope(null);
      authState.value = false;
    }
  }
  static const _apiBaseUrl = String.fromEnvironment(
    'DHUKAAN_API_BASE_URL',
    defaultValue: 'https://dhukaan-api.vishalkshirsagr4.workers.dev',
  );

  Future<bool> get isAuthenticated async =>
      (await _secure.read(key: 'dhukaan_access_token'))?.isNotEmpty == true;

  Future<String?> endpoint() async {
    final configured = _apiBaseUrl.trim();
    if (configured.isNotEmpty) return configured.replaceFirst(RegExp(r'/+$'), '');
    final db = await local.database;
    final rows = await db.query(
      'app_settings',
      where: 'key=?',
      whereArgs: ['sync_endpoint'],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return (rows.first['value'] as String).replaceFirst(RegExp(r'/+$'), '');
  }

  Future<void> authenticate({
    required String baseUrl,
    required String mobile,
    required String password,
    required bool register,
    String name = '',
    String? email,
  }) async {
    final base = Uri.parse(baseUrl.trim());
    final payload = <String, Object?>{
      'mobile': mobile.replaceAll(RegExp(r'\D'), ''),
      'password': password,
    };
    if (register) {
      payload['name'] = name.trim();
      final optionalEmail = email?.trim() ?? '';
      if (optionalEmail.isNotEmpty) payload['email'] = optionalEmail;
    }
    final response = await http.post(
      base.resolve(register ? '/auth/register' : '/auth/login'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode(payload),
    ).timeout(const Duration(seconds: 25));
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid authentication response.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(decoded['error']?.toString() ?? 'Authentication failed.');
    }
    final token = decoded['token'];
    final merchant = decoded['merchant'];
    if (token is! String || token.isEmpty || merchant is! Map) {
      throw StateError('The server did not return a valid account session.');
    }
    await _secure.write(key: 'dhukaan_access_token', value: token);
    await _secure.write(key: 'dhukaan_merchant_profile', value: jsonEncode(merchant));
    final merchantId = (merchant['id'] as num).toInt();
    await local.setMerchantScope(merchantId);
    authState.value = true;
  }

  Future<void> signOut() async {
    await _secure.delete(key: 'dhukaan_access_token');
    await _secure.delete(key: 'dhukaan_merchant_profile');
    await local.setMerchantScope(null);
    authState.value = false;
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
      if (rows.isEmpty) throw StateError('Conflict is no longer pending.');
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
    });
  }

  Future<SyncResult> syncNow() async {
    final base = await endpoint();
    if (base == null) throw StateError('Cloud sync is not configured.');
    final token = await _secure.read(key: 'dhukaan_access_token');
    if (token == null || token.isEmpty) {
      throw StateError('Sign in before syncing.');
    }

    final db = await local.database;
    final pending = await db.query(
      'sync_queue',
      where: "status IN ('pending','retry')",
      orderBy: 'created_at ASC',
      limit: 50,
    );
    if (pending.isEmpty) {
      return const SyncResult(sent: 0, synced: 0, conflicts: 0, failed: 0);
    }

    final operations = pending.map((row) => {
      'operation_id': row['operation_id'],
      'entity_type': row['entity_type'],
      'entity_id': row['entity_id'],
      'operation': row['operation'],
      'payload': jsonDecode(row['payload_json'] as String),
      'created_at': row['created_at'],
    }).toList();

    final response = await http.post(
      Uri.parse(base).resolve('/sync/batch'),
      headers: {
        'content-type': 'application/json',
        'authorization': 'Bearer $token',
      },
      body: jsonEncode({'protocol_version': 1, 'operations': operations}),
    ).timeout(const Duration(seconds: 30));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      await db.transaction((txn) async {
        for (final row in pending) {
          await txn.rawUpdate(
            "UPDATE sync_queue SET attempts=attempts+1,status='retry',last_error=? WHERE operation_id=?",
            ['HTTP ${response.statusCode}', row['operation_id']],
          );
        }
      });
      throw StateError('Sync server returned HTTP ${response.statusCode}.');
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid sync response.');
    }
    final accepted = (decoded['accepted'] as List? ?? const [])
        .map((value) => value.toString()).toSet();
    final conflicts = (decoded['conflicts'] as List? ?? const [])
        .whereType<Map>().toList();

    await db.transaction((txn) async {
      for (final row in pending) {
        final id = row['operation_id'] as String;
        if (accepted.contains(id)) {
          await txn.update(
            'sync_queue',
            {'status': 'synced', 'last_error': null},
            where: 'operation_id=?',
            whereArgs: [id],
          );
        }
      }
      for (final conflict in conflicts) {
        final id = conflict['operation_id']?.toString() ?? '';
        final row = pending.where((item) => item['operation_id'] == id);
        if (row.isEmpty) continue;
        await txn.insert('sync_conflicts', {
          'operation_id': id,
          'entity_type': row.first['entity_type'],
          'entity_id': row.first['entity_id'],
          'local_json': row.first['payload_json'],
          'remote_json': jsonEncode(conflict['remote'] ?? {}),
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
        await txn.update(
          'sync_queue',
          {'status': 'conflict', 'last_error': 'Server reported a conflict'},
          where: 'operation_id=?',
          whereArgs: [id],
        );
      }
    });

    final conflictIds = conflicts
        .map((item) => item['operation_id']?.toString() ?? '').toSet();
    return SyncResult(
      sent: pending.length,
      synced: accepted.length,
      conflicts: conflictIds.length,
      failed: pending.length - accepted.length - conflictIds.length,
    );
  }
}
