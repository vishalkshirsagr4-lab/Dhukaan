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
    // Login must fetch the merchant's cloud records immediately. A network
    // failure must not invalidate a successfully-created authentication session.
    try {
      final base = await endpoint();
      if (base != null) {
        final remoteCount = await _pullRemoteRecords(base, token);
        if (remoteCount == 0) await _enqueueLocalSnapshot();
        await syncNow();
      }
    } catch (error) {
      debugPrint('Initial Dhukaan cloud sync failed: $error');
    }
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

  Future<int> _pullRemoteRecords(String base, String token) async {
    final response = await http.get(
      Uri.parse(base).resolve('/sync/pull?limit=5000'),
      headers: {'authorization': 'Bearer $token'},
    ).timeout(const Duration(seconds: 30));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('Cloud download returned HTTP ${response.statusCode}.');
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic> || decoded['records'] is! List) {
      throw const FormatException('Invalid cloud download response.');
    }
    final records = (decoded['records'] as List).whereType<Map>().toList();
    final db = await local.database;
    var applied = 0;
    await db.transaction((txn) async {
      for (final record in records) {
        final type = record['entity_type']?.toString();
        final payload = record['payload'];
        if (payload is! Map) continue;
        final data = Map<String, Object?>.from(payload);
        switch (type) {
          case 'customer':
            if (data['id'] is num && data['name'] is String) {
              await txn.insert('customers', {
                'id': (data['id'] as num).toInt(),
                'name': data['name'],
                'phone': data['phone']?.toString() ?? '',
                'created_at': data['created_at']?.toString() ??
                    record['updated_at']?.toString() ?? DateTime.now().toUtc().toIso8601String(),
              }, conflictAlgorithm: ConflictAlgorithm.replace);
              applied++;
            }
            break;
          case 'product':
            if (data['id'] is num && data['name'] is String) {
              await txn.insert('products', {
                'id': (data['id'] as num).toInt(),
                'name': data['name'],
                'sku': data['sku']?.toString() ?? '',
                'unit': data['unit']?.toString() ?? 'pcs',
                'price_paise': (data['price_paise'] as num?)?.toInt() ?? 0,
                'stock_qty': (data['stock_qty'] as num?)?.toDouble() ?? 0,
                'low_stock_threshold': (data['low_stock_threshold'] as num?)?.toDouble() ?? 5,
                'is_active': (data['is_active'] as num?)?.toInt() ?? 1,
                'updated_at': data['updated_at']?.toString() ??
                    record['updated_at']?.toString() ?? DateTime.now().toUtc().toIso8601String(),
              }, conflictAlgorithm: ConflictAlgorithm.replace);
              applied++;
            }
            break;
          case 'ledger_entry':
            if (data['id'] is num && data['customer_id'] is num &&
                await txn.query('customers', where: 'id=?',
                    whereArgs: [(data['customer_id'] as num).toInt()], limit: 1).then((rows) => rows.isNotEmpty)) {
              await txn.insert('ledger_entries', {
                'id': (data['id'] as num).toInt(),
                'customer_id': (data['customer_id'] as num).toInt(),
                'type': data['type']?.toString() ?? 'credit',
                'amount_paise': (data['amount_paise'] as num?)?.toInt() ?? 0,
                'note': data['note']?.toString() ?? '',
                'created_at': data['created_at']?.toString() ??
                    record['updated_at']?.toString() ?? DateTime.now().toUtc().toIso8601String(),
              }, conflictAlgorithm: ConflictAlgorithm.replace);
              applied++;
            }
            break;
          case 'stock':
            final productId = (data['product_id'] as num?)?.toInt();
            final after = (data['after_qty'] as num?)?.toDouble();
            if (productId != null && after != null && after >= 0) {
              await txn.update('products', {
                'stock_qty': after,
                'updated_at': record['updated_at']?.toString() ?? DateTime.now().toUtc().toIso8601String(),
              }, where: 'id=?', whereArgs: [productId]);
              applied++;
            }
            break;
          case 'bill':
            final billUid = data['bill_uid']?.toString();
            if (billUid != null && billUid.isNotEmpty) {
              final billId = await txn.insert('bills', {
                'bill_uid': billUid,
                'customer_id': (data['customer_id'] as num?)?.toInt(),
                'subtotal_paise': (data['subtotal_paise'] as num?)?.toInt() ?? 0,
                'paid_paise': (data['paid_paise'] as num?)?.toInt() ?? 0,
                'note': data['note']?.toString() ?? '',
                'created_at': data['created_at']?.toString() ??
                    record['updated_at']?.toString() ?? DateTime.now().toUtc().toIso8601String(),
              }, conflictAlgorithm: ConflictAlgorithm.replace);
              final saved = await txn.query('bills', columns: ['id'],
                  where: 'bill_uid=?', whereArgs: [billUid], limit: 1);
              final actualBillId = saved.isEmpty ? billId : saved.first['id'] as int;
              await txn.delete('bill_items', where: 'bill_id=?', whereArgs: [actualBillId]);
              final items = data['items'];
              if (items is List) {
                for (final raw in items.whereType<Map>()) {
                  final productId = (raw['product_id'] as num?)?.toInt();
                  if (productId == null) continue;
                  final products = await txn.query('products', where: 'id=?',
                      whereArgs: [productId], limit: 1);
                  if (products.isEmpty) continue;
                  final quantity = (raw['quantity'] as num?)?.toDouble() ?? 0;
                  final price = (raw['unit_price_paise'] as num?)?.toInt() ?? 0;
                  if (quantity <= 0) continue;
                  await txn.insert('bill_items', {
                    'bill_id': actualBillId,
                    'product_id': productId,
                    'product_name': products.first['name'],
                    'quantity': quantity,
                    'unit_price_paise': price,
                    'line_total_paise': (price * quantity).round(),
                  }, conflictAlgorithm: ConflictAlgorithm.replace);
                }
              }
              applied++;
            }
            break;
        }
      }
    });
    return records.length;
  }

  /// Seed cloud storage for shop data created before the sync queue existed.
  Future<void> _enqueueLocalSnapshot() async {
    final db = await local.database;
    final now = DateTime.now().toUtc().toIso8601String();
    final customers = await db.query('customers');
    final products = await db.query('products');
    final ledger = await db.query('ledger_entries');
    final bills = await db.query('bills');
    final pending = await db.query('sync_queue', where: "status IN ('pending','retry')");
    if (pending.isNotEmpty) return;
    await db.transaction((txn) async {
      Future<void> add(String type, String id, Map<String, Object?> payload) async {
        await txn.insert('sync_queue', {
          'operation_id': 'bootstrap-' + type + '-' + id,
          'entity_type': type, 'entity_id': id, 'operation': 'create',
          'payload_json': jsonEncode(payload), 'created_at': now,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      for (final row in customers) {
        await add('customer', row['id'].toString(), Map<String, Object?>.from(row));
      }
      for (final row in products) {
        await add('product', row['id'].toString(), Map<String, Object?>.from(row));
      }
      for (final row in ledger) {
        await add('ledger_entry', row['id'].toString(), Map<String, Object?>.from(row));
      }
      for (final row in bills) {
        final billId = row['id'] as int;
        final items = await txn.query('bill_items', where: 'bill_id=?', whereArgs: [billId]);
        final payload = Map<String, Object?>.from(row);
        payload['items'] = items.map((item) => <String, Object?>{
          'product_id': item['product_id'], 'quantity': item['quantity'],
          'unit_price_paise': item['unit_price_paise'],
        }).toList();
        await add('bill', row['bill_uid'].toString(), payload);
      }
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
      await _pullRemoteRecords(base, token);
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

    await _pullRemoteRecords(base, token);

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
