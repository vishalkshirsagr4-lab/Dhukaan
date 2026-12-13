import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:sqflite/sqflite.dart';

import 'local_database.dart';
import 'hash_chained_audit_log.dart';
import 'sync_service.dart';

enum EncryptedBootstrapResult { encryptedAvailable, uploadedLocal, legacyBackupAvailable, recoveryKeyRequired }

/// End-to-end encrypted whole-database backup.
///
/// The recovery key is generated on-device and is never sent to the API.
/// Restore validates and decrypts the entire snapshot before opening a
/// transaction that replaces the local business tables.
class EncryptedBackupService {
  EncryptedBackupService._();
  static final instance = EncryptedBackupService._();

  static const _secure = FlutterSecureStorage();
  Future<String> _keyNameForAccount() async {
    final raw = await _secure.read(key: 'dhukaan_merchant_profile');
    if (raw == null) throw StateError('Sign in before accessing this account recovery key.');
    final profile = jsonDecode(raw) as Map<String, dynamic>;
    final id = (profile['id'] as num).toInt();
    return 'dhukaan_backup_recovery_key_$id';
  }
  static const _tables = <String>[
    'customers',
    'products',
    'bills',
    'bill_items',
    'ledger_entries',
    'stock_movements',
    'audit_log',
    'voice_notes',
    'sync_queue',
    'sync_conflicts',
  ];
  static const _deleteOrder = <String>[
    'bill_items',
    'stock_movements',
    'ledger_entries',
    'bills',
    'sync_conflicts',
    'sync_queue',
    'audit_log',
    'voice_notes',
    'products',
    'customers',
  ];

  final _random = Random.secure();
  final _algorithm = AesGcm.with256bits();
  bool _automaticBackupAllowed = false;

  Future<String?> get savedRecoveryKey async => _secure.read(key: await _keyNameForAccount());

  Future<String> createRecoveryKey() async {
    final existing = await savedRecoveryKey;
    if (existing != null) {
      throw StateError('A recovery key already exists on this device. Show or export your saved key instead of replacing it.');
    }
    final bytes = List<int>.generate(32, (_) => _random.nextInt(256));
    final key = base64Url.encode(bytes).replaceAll('=', '');
    await _secure.write(key: await _keyNameForAccount(), value: key);
    return key;
  }

  Future<String?> revealSavedRecoveryKey() => savedRecoveryKey;

  List<int> _decodeKey(String value) {
    final normalized = base64Url.normalize(value.trim());
    final bytes = base64Url.decode(normalized);
    if (bytes.length != 32) {
      throw const FormatException('Recovery key is invalid. Enter the complete 32-byte Dhukaan recovery key.');
    }
    return bytes;
  }

  Future<Map<String, Object?>> _makeSnapshot(Database db) async {
    final tables = <String, List<Map<String, Object?>>>{};
    for (final table in _tables) {
      tables[table] = await db.query(table);
    }
    return {
      'format_version': 1,
      'database_schema_version': 5,
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'tables': tables,
    };
  }

  Future<void> uploadSnapshot() async {
    final keyText = await savedRecoveryKey;
    if (keyText == null) {
      throw StateError('Create and safely save your recovery key before enabling encrypted backup.');
    }
    final endpoint = await SyncService.instance.endpoint();
    if (endpoint == null || endpoint.isEmpty) {
      throw StateError('Cloud backup is not configured in this app build.');
    }
    final token = await _secure.read(key: 'dhukaan_access_token');
    if (token == null) throw StateError('Sign in before backing up.');

    final db = await LocalDatabase.instance.database;
    final snapshot = await _makeSnapshot(db);
    final nonce = List<int>.generate(12, (_) => _random.nextInt(256));
    final box = await _algorithm.encrypt(
      utf8.encode(jsonEncode(snapshot)),
      secretKey: SecretKey(_decodeKey(keyText)),
      nonce: nonce,
    );
    final combined = <int>[...box.cipherText, ...box.mac.bytes];

    final response = await http.post(
      Uri.parse(endpoint).resolve('/backup/snapshot'),
      headers: {
        'content-type': 'application/json',
        'authorization': 'Bearer $token',
      },
      body: jsonEncode({
        'format_version': 1,
        'nonce': base64Url.encode(nonce).replaceAll('=', ''),
        'ciphertext': base64Url.encode(combined).replaceAll('=', ''),
      }),
    ).timeout(const Duration(seconds: 45));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('Encrypted backup failed (HTTP ${response.statusCode}).');
    }
    final result = jsonDecode(response.body) as Map<String, dynamic>;
    if (result['saved'] != true) {
      throw StateError('The server did not confirm the encrypted backup.');
    }
    _automaticBackupAllowed = true;
  }

  Future<bool> _hasLegacyPlaintextBackup() async {
    final endpoint = await SyncService.instance.endpoint();
    if (endpoint == null || endpoint.isEmpty) {
      throw StateError('Cloud backup is not configured in this app build.');
    }
    final token = await _secure.read(key: 'dhukaan_access_token');
    if (token == null || token.isEmpty) {
      throw StateError('Sign in before checking cloud backup.');
    }
    final response = await http.get(
      Uri.parse(endpoint).resolve('/backup'),
      headers: {'authorization': 'Bearer $token'},
    ).timeout(const Duration(seconds: 25));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('Could not check older cloud backup (HTTP ${response.statusCode}).');
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('The backup server returned an invalid response.');
    }
    return decoded['exists'] == true;
  }

  /// Checks encrypted and legacy backup availability without restoring or
  /// uploading plaintext data. Legacy backups are left untouched for review.
  Future<EncryptedBootstrapResult> afterAuthentication() async {
    final encryptedExists = await hasCloudSnapshot();
    final key = await savedRecoveryKey;
    if (encryptedExists) {
      _automaticBackupAllowed = key != null;
      return EncryptedBootstrapResult.encryptedAvailable;
    }
    if (await _hasLegacyPlaintextBackup()) {
      _automaticBackupAllowed = false;
      return EncryptedBootstrapResult.legacyBackupAvailable;
    }
    // Never create the first cloud copy silently. The UI must display the
    // recovery key and obtain confirmation that the user saved it.
    _automaticBackupAllowed = false;
    return EncryptedBootstrapResult.recoveryKeyRequired;
  }

  Future<bool> hasCloudSnapshot() async {
    final endpoint = await SyncService.instance.endpoint();
    if (endpoint == null || endpoint.isEmpty) {
      throw StateError('Cloud backup is not configured in this app build.');
    }
    final token = await _secure.read(key: 'dhukaan_access_token');
    if (token == null) throw StateError('Sign in before checking cloud backup.');
    final response = await http.get(
      Uri.parse(endpoint).resolve('/backup/snapshot'),
      headers: {'authorization': 'Bearer $token'},
    ).timeout(const Duration(seconds: 25));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('Could not check cloud backup (HTTP ${response.statusCode}).');
    }
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    return decoded['snapshot'] != null;
  }

  Future<void> automaticBackupIfSafe() async {
    if (!_automaticBackupAllowed || await savedRecoveryKey == null) return;
    final token = await _secure.read(key: 'dhukaan_access_token');
    if (token == null || token.isEmpty) return;
    await uploadSnapshot();
  }

  Future<void> restoreSnapshot(String recoveryKey) async {
    final endpoint = await SyncService.instance.endpoint();
    if (endpoint == null || endpoint.isEmpty) {
      throw StateError('Cloud backup is not configured in this app build.');
    }
    final token = await _secure.read(key: 'dhukaan_access_token');
    if (token == null) throw StateError('Sign in before restoring a backup.');

    final response = await http.get(
      Uri.parse(endpoint).resolve('/backup/snapshot'),
      headers: {'authorization': 'Bearer $token'},
    ).timeout(const Duration(seconds: 25));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('Could not download the backup (HTTP ${response.statusCode}).');
    }

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final envelope = decoded['snapshot'];
    if (envelope == null) throw StateError('No cloud backup exists for this account.');
    if (envelope is! Map || envelope['format_version'] != 1) {
      throw const FormatException('This backup format is not supported by this app version.');
    }

    final nonce = base64Url.decode(base64Url.normalize(envelope['nonce'] as String));
    final combined = base64Url.decode(base64Url.normalize(envelope['ciphertext'] as String));
    if (nonce.length != 12 || combined.length <= 16) {
      throw const FormatException('The encrypted backup envelope is incomplete.');
    }
    final cipherText = combined.sublist(0, combined.length - 16);
    final mac = Mac(combined.sublist(combined.length - 16));
    final clearText = await _algorithm.decrypt(
      SecretBox(cipherText, nonce: nonce, mac: mac),
      secretKey: SecretKey(_decodeKey(recoveryKey)),
    );

    final snapshot = jsonDecode(utf8.decode(clearText));
    if (snapshot is! Map || snapshot['format_version'] != 1 ||
        ![2, 3, 4, 5].contains(snapshot['database_schema_version']) || snapshot['tables'] is! Map) {
      throw const FormatException('The decrypted backup is not a supported Dhukaan database snapshot.');
    }
    final schemaVersion = snapshot['database_schema_version'] as int;
    final rawTables = Map<String, dynamic>.from(snapshot['tables'] as Map);
    // Version-2 backups predate voice notes; restore them with an empty table.
    rawTables.putIfAbsent('voice_notes', () => <Map<String, Object?>>[]);
    for (final table in _tables) {
      if (rawTables[table] is! List) {
        throw FormatException('Backup is missing the $table table. No local data was changed.');
      }
      for (final row in rawTables[table] as List) {
        if (row is! Map) {
          throw FormatException('Backup contains an invalid row in $table. No local data was changed.');
        }
      }
    }

    // All cryptographic and structural validation is complete before this
    // transaction. A failed restore rolls back without leaving half a database.
    final db = await LocalDatabase.instance.database;
    await db.transaction((txn) async {
      await txn.execute('PRAGMA defer_foreign_keys = ON');
      for (final table in _deleteOrder) {
        await txn.delete(table);
      }
      for (final table in _tables) {
        final rows = rawTables[table] as List;
        for (final raw in rows) {
          final row = Map<String, Object?>.from(raw as Map);
          await txn.insert(table, row, conflictAlgorithm: ConflictAlgorithm.abort);
        }
      }
      if (schemaVersion < 4) {
        await HashChainedAuditLog.rebuild(txn);
      } else if (!await HashChainedAuditLog.verifyIntegrity(txn)) {
        throw const FormatException('Encrypted backup audit history failed its integrity check.');
      }
    });
    await _secure.write(key: await _keyNameForAccount(), value: recoveryKey.trim());
    _automaticBackupAllowed = true;
  }
}
