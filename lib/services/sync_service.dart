import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:sqflite/sqflite.dart';
import '../data/local_database.dart';

/// Credentials come from the app's authentication flow; never embed Turso secrets.
class SyncService {
  SyncService({required this.apiBaseUrl, required this.accessToken, http.Client? client})
      : _client = client ?? http.Client();
  final String apiBaseUrl, accessToken;
  final http.Client _client;
  Future<Database> get _db => LocalDatabase.instance.database;

  Future<Map<String, int>> syncOnce() async {
    final db = await _db;
    final rows = await db.query('sync_queue',
      where: "status IN ('pending','failed')", orderBy: 'created_at', limit: 100);
    if (rows.isEmpty) return {'sent': 0, 'duplicates': 0, 'rejected': 0};
    final body = {'mutations': rows.map((r) => {
      'mutation_id': r['mutation_id'], 'entity_type': r['entity_type'],
      'entity_id': r['entity_id'], 'operation': r['operation'],
      'payload_json': r['payload_json'], 'created_at': r['created_at'],
    }).toList()};
    final response = await _client.post(Uri.parse(apiBaseUrl + '/v1/sync/push'),
      headers: {'content-type': 'application/json', 'authorization': 'Bearer ' + accessToken},
      body: jsonEncode(body)).timeout(const Duration(seconds: 25));
    if (response.statusCode != 200) throw Exception('Sync failed, HTTP ' + response.statusCode.toString());
    final result = jsonDecode(response.body) as Map<String, dynamic>;
    final accepted = (result['accepted'] as List).cast<String>();
    final duplicates = (result['duplicates'] as List).cast<String>();
    final rejected = (result['rejected'] as List).cast<Map>();
    await db.transaction((tx) async {
      for (final id in [...accepted, ...duplicates]) {
        await tx.update('sync_queue', {'status': 'synced', 'last_error': null},
          where: 'mutation_id=?', whereArgs: [id]);
        await tx.insert('audit_log', {'entity_type': 'sync', 'entity_id': 0,
          'action': 'mutation_synced', 'details': id,
          'created_at': DateTime.now().toUtc().toIso8601String()});
      }
      for (final item in rejected) {
        final id = item['mutation_id']?.toString();
        if (id != null) await tx.update('sync_queue', {
          'status': 'failed', 'attempts': 1,
          'last_error': item['reason']?.toString() ?? 'Rejected',
        }, where: 'mutation_id=?', whereArgs: [id]);
      }
    });
    return {'sent': accepted.length, 'duplicates': duplicates.length, 'rejected': rejected.length};
  }

  Future<Map<String, dynamic>> pull() async {
    final db = await _db;
    final saved = await db.query('sync_state', where: 'key=?', whereArgs: ['server_cursor']);
    final cursor = saved.isEmpty ? 0 : int.tryParse(saved.first['value'] as String) ?? 0;
    final response = await _client.get(
      Uri.parse(apiBaseUrl + '/v1/sync/pull?cursor=' + cursor.toString()),
      headers: {'authorization': 'Bearer ' + accessToken},
    ).timeout(const Duration(seconds: 25));
    if (response.statusCode != 200) throw Exception('Sync download failed, HTTP ' + response.statusCode.toString());
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final events = (data['events'] as List).cast<Map<String, dynamic>>();
    await db.transaction((tx) async {
      await tx.execute('''CREATE TABLE IF NOT EXISTS remote_events(
        seq INTEGER PRIMARY KEY, mutation_id TEXT NOT NULL UNIQUE,
        entity_type TEXT NOT NULL, entity_id TEXT NOT NULL, operation TEXT NOT NULL,
        payload_json TEXT NOT NULL, client_created_at TEXT NOT NULL,
        server_received_at TEXT NOT NULL)''');
      for (final e in events) {
        await tx.insert('remote_events', {
          'seq': e['seq'], 'mutation_id': e['mutation_id'],
          'entity_type': e['entity_type'], 'entity_id': e['entity_id'],
          'operation': e['operation'], 'payload_json': e['payload_json'],
          'client_created_at': e['client_created_at'],
          'server_received_at': e['server_received_at'],
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      await tx.insert('sync_state', {'key': 'server_cursor',
        'value': data['next_cursor'].toString(),
        'updated_at': DateTime.now().toUtc().toIso8601String()},
        conflictAlgorithm: ConflictAlgorithm.replace);
    });
    return {'downloaded': events.length, 'cursor': data['next_cursor'], 'has_more': data['has_more']};
  }

  void close() => _client.close();
}
