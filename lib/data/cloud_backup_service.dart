import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'local_database.dart';

enum CloudBootstrapResult { restored, uploadedLocal, remoteAvailable }

class CloudBackupService {
  CloudBackupService._();
  static final instance = CloudBackupService._();
  bool _automaticBackupAllowed = false;
  static const _secure = FlutterSecureStorage();
  static const _apiBaseUrl = String.fromEnvironment(
    'DHUKAAN_API_BASE_URL',
    defaultValue: 'https://dhukaan-api.vishalkshirsagr4.workers.dev',
  );

  Uri _uri(String path) => Uri.parse(_apiBaseUrl).resolve(path);

  Future<Map<String, String>> _headers() async {
    final token = await _secure.read(key: 'dhukaan_access_token');
    if (token == null || token.isEmpty) {
      throw StateError('Sign in to your Dhukaan account first.');
    }
    return {
      'content-type': 'application/json',
      'authorization': 'Bearer $token',
    };
  }

  Future<Map<String, dynamic>> _getRemote() async {
    final response = await http.get(_uri('/backup'), headers: await _headers())
        .timeout(const Duration(seconds: 30));
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('The backup server returned an invalid response.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(decoded['error']?.toString() ?? 'Could not check cloud backup.');
    }
    return decoded;
  }

  Future<bool> get _hasLocalData async {
    final db = await LocalDatabase.instance.database;
    for (final table in ['customers', 'ledger_entries', 'products', 'bills']) {
      final rows = await db.rawQuery('SELECT COUNT(*) AS count FROM $table');
      if ((rows.first['count'] as num).toInt() > 0) return true;
    }
    return false;
  }

  /// Restore an existing cloud copy onto an empty install. If no cloud copy
  /// exists, preserve and upload local records. Never overwrite non-empty
  /// local data silently.
  Future<CloudBootstrapResult> afterAuthentication() async {
    final remote = await _getRemote();
    if (remote['exists'] == true) {
      if (await _hasLocalData) {
        _automaticBackupAllowed = false;
        return CloudBootstrapResult.remoteAvailable;
      }
      final snapshot = remote['snapshot'];
      if (snapshot is! Map) {
        throw const FormatException('Cloud backup contents are invalid.');
      }
      await LocalDatabase.instance.importCloudSnapshot(
        Map<String, Object?>.from(snapshot),
      );
      _automaticBackupAllowed = true;
      return CloudBootstrapResult.restored;
    }
    await backupNow();
    return CloudBootstrapResult.uploadedLocal;
  }

  Future<DateTime> backupNow() async {
    final snapshot = await LocalDatabase.instance.exportCloudSnapshot();
    final response = await http.put(
      _uri('/backup'),
      headers: await _headers(),
      body: jsonEncode({'version': 1, 'snapshot': snapshot}),
    ).timeout(const Duration(seconds: 45));
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic> ||
        response.statusCode < 200 ||
        response.statusCode >= 300 ||
        decoded['ok'] != true) {
      final error = decoded is Map ? decoded['error'] : null;
      throw StateError(error?.toString() ??
          'Cloud backup failed (${response.statusCode}).');
    }
    final localDb = await LocalDatabase.instance.database;
    await localDb.transaction((txn) async {
      await txn.delete('sync_queue');
      await txn.delete('sync_conflicts');
    });
    _automaticBackupAllowed = true;
    return DateTime.tryParse(decoded['updated_at']?.toString() ?? '') ??
        DateTime.now().toUtc();
  }

  Future<void> automaticBackupIfSafe() async {
    if (!_automaticBackupAllowed) return;
    final token = await _secure.read(key: 'dhukaan_access_token');
    if (token == null || token.isEmpty) return;
    await backupNow();
  }

  Future<DateTime> restoreNow() async {
    final remote = await _getRemote();
    if (remote['exists'] != true || remote['snapshot'] is! Map) {
      throw StateError('No cloud backup exists for this account yet.');
    }
    await LocalDatabase.instance.importCloudSnapshot(
      Map<String, Object?>.from(remote['snapshot'] as Map),
    );
    _automaticBackupAllowed = true;
    return DateTime.tryParse(remote['updated_at']?.toString() ?? '') ??
        DateTime.now().toUtc();
  }
}
