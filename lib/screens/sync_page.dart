import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../data/local_database.dart';
import '../data/sync_service.dart';
import '../data/encrypted_backup_service.dart';
import 'conflict_resolution_screen.dart';

class SyncPage extends StatefulWidget {
  const SyncPage({super.key});

  @override
  State<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends State<SyncPage> {
  final name = TextEditingController();
  final mobile = TextEditingController();
  final password = TextEditingController();
  bool loading = true;
  bool running = false;
  bool register = true;
  bool authenticated = false;
  bool readableSyncEnabled = false;
  List<Map<String, Object?>> pending = [];
  List<Map<String, Object?>> conflicts = [];
  String? endpoint;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  @override
  void dispose() {
    name.dispose();
    mobile.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    try {
      final db = await LocalDatabase.instance.database;
      final savedEndpoint = await SyncService.instance.endpoint() ??
          'http://10.0.2.2:3000';
      final p = await db.query(
        'sync_queue',
        where: "status!='synced'",
        orderBy: 'created_at DESC',
        limit: 100,
      );
      final c = await db.query(
        'sync_conflicts',
        where: "resolution='pending'",
        orderBy: 'created_at DESC',
        limit: 100,
      );
      final auth = await SyncService.instance.isAuthenticated;
      final readable = auth && await SyncService.instance.readableCloudSyncEnabled;
      if (!mounted) return;
      setState(() {
        endpoint = savedEndpoint;
        pending = p;
        conflicts = c;
        authenticated = auth;
        readableSyncEnabled = readable;
        loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => loading = false);
      message('Could not load backup status: $error');
    }
  }

  void message(String value) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(value)),
      );
    }
  }

  Future<void> authAction() async {
    if (endpoint == null || endpoint!.isEmpty) {
      message('Cloud backup is not enabled in this app build yet. Your data is still saved on this device.');
      return;
    }
    if (mobile.text.replaceAll(RegExp(r'\D'), '').length != 10 || password.text.isEmpty || (register && name.text.trim().length < 2)) {
      message('Enter your name (for registration), 10-digit mobile number and password.');
      return;
    }
    setState(() => running = true);
    try {
      await SyncService.instance.authenticate(
        baseUrl: endpoint!,
        name: name.text,
        mobile: mobile.text,
        password: password.text,
        register: register,
      );
      final result = await EncryptedBackupService.instance.afterAuthentication();
      password.clear();
      await refresh();
      switch (result) {
        case EncryptedBootstrapResult.encryptedAvailable:
          message('Signed in. An encrypted cloud backup is available. Restore it with your recovery key when needed.');
        case EncryptedBootstrapResult.uploadedLocal:
          message('Account ready. Your shop data was backed up with encryption.');
        case EncryptedBootstrapResult.legacyBackupAvailable:
          message('An older plaintext backup exists. It was left untouched; create a recovery key and make a separate encrypted backup.');
        case EncryptedBootstrapResult.recoveryKeyRequired:
          message('Account ready. Create and save a recovery key before your first encrypted backup.');
      }
    } catch (error) {
      message(error.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => running = false);
    }
  }

  Future<void> signOut() async {
    await SyncService.instance.signOut();
    if (!mounted) return;
    setState(() {
      authenticated = false;
      pending = [];
      conflicts = [];
    });
  }

  Future<void> runSync() async {
    if (endpoint == null || endpoint!.isEmpty) {
      message('Cloud backup is not configured in this app build.');
      return;
    }
    if (!readableSyncEnabled) {
      final allowed = await _confirmReadableCloudStorage();
      if (!allowed) return;
      await SyncService.instance.enableReadableCloudSync();
      if (mounted) setState(() => readableSyncEnabled = true);
    }
    setState(() => running = true);
    try {
      // Check the cloud first. Never generate a new key when an encrypted
      // snapshot already exists: doing so could overwrite data that this
      // device can no longer decrypt.
      final hasEncryptedCopy = await EncryptedBackupService.instance.hasCloudSnapshot();
      var key = await EncryptedBackupService.instance.savedRecoveryKey;

      if (hasEncryptedCopy && key == null) {
        throw StateError(
          'An encrypted cloud backup already exists, but this device does not have its recovery key. '
          'Do not create a new key or upload yet. Choose Restore encrypted backup and enter the original recovery key first.',
        );
      }

      if (!hasEncryptedCopy) {
        key ??= await EncryptedBackupService.instance.createRecoveryKey();
        final saved = await _showRecoveryKey(key);
        if (!saved) {
          message('Backup paused. Save the recovery key before creating your first encrypted cloud copy.');
          return;
        }
      }

      await SyncService.instance.uploadReadableSnapshot();
      await SyncService.instance.syncNow();
      await EncryptedBackupService.instance.uploadSnapshot();
      message('Shop records synced to MongoDB and encrypted backup saved.');
    } catch (error) {
      message(error.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) {
        setState(() => running = false);
        await refresh();
      }
    }
  }

  Future<bool> _confirmReadableCloudStorage() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Allow readable MongoDB storage?'),
        content: const Text(
          'This sends customer names and phone numbers, ledger entries, products, stock, bills, audit records and voice notes to MongoDB as readable records. Database administrators can read this information. Continue only if you accept this.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Allow readable sync'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<bool> _showRecoveryKey(String key) async {
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Save your recovery key'),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('This key is required to decrypt your cloud backup on a new or reinstalled device. Dhukaan cannot recover it for you. Store it somewhere private and safe.'),
              const SizedBox(height: 14),
              SelectableText(key, style: const TextStyle(fontFamily: 'monospace')),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: key));
                  if (dialogContext.mounted) {
                    ScaffoldMessenger.of(dialogContext).showSnackBar(
                      const SnackBar(content: Text('Recovery key copied. Store it safely.')),
                    );
                  }
                },
                icon: const Icon(Icons.copy),
                label: const Text('Copy recovery key'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Not yet')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('I saved my key')),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> revealRecoveryKey() async {
    final key = await EncryptedBackupService.instance.revealSavedRecoveryKey();
    if (key == null) {
      message('No recovery key exists on this device yet. Use Back up with encryption to create one.');
      return;
    }
    await _showRecoveryKey(key);
  }

  Future<void> restoreCloudBackup() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Replace this device data?'),
        content: const Text(
          'Restore replaces the shop records currently on this device with the latest cloud backup. '
          'Back up this device first if it contains newer changes.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Restore cloud copy'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final savedKey = await EncryptedBackupService.instance.savedRecoveryKey;
    if (!mounted) return;
    final keyController = TextEditingController(text: savedKey ?? '');
    final recoveryKey = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Decrypt cloud backup'),
        content: TextField(
          controller: keyController,
          minLines: 2,
          maxLines: 3,
          autocorrect: false,
          decoration: const InputDecoration(labelText: 'Recovery key', hintText: 'Paste your 32-byte Dhukaan recovery key'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, keyController.text.trim()), child: const Text('Continue')),
        ],
      ),
    );
    keyController.dispose();
    if (recoveryKey == null || recoveryKey.isEmpty) return;
    setState(() => running = true);
    try {
      await EncryptedBackupService.instance.restoreSnapshot(recoveryKey);
      await refresh();
      message('Encrypted cloud backup restored successfully.');
    } catch (error) {
      message(error.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => running = false);
    }
  }

  Future<void> inspectConflict(Map<String, Object?> conflict) async {
    try {
      final local = jsonDecode(conflict['local_json'] as String);
      final server = jsonDecode(conflict['remote_json'] as String);
      if (local is! Map || server is! Map) {
        throw const FormatException('Conflict data must be JSON objects.');
      }
      final serverData = Map<String, Object?>.from(server);
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => ConflictResolutionScreen(
            localData: Map<String, Object?>.from(local),
            serverData: serverData,
            canKeepServer: false,
            onKeepDevice: () async {
              await SyncService.instance.keepLocalAndRetry(conflict['id'] as int);
              await refresh();
              message('Local change queued to retry.');
            },
            onKeepServer: () async {
              throw StateError('The API does not provide an authoritative server record.');
            },
          ),
        ),
      );
    } catch (error) {
      message('Could not open conflict review: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (loading) return const Center(child: CircularProgressIndicator());
    final cloudReady = endpoint != null && endpoint!.isNotEmpty;

    return Scaffold(
      body: RefreshIndicator(
        onRefresh: refresh,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              'Backup & sync',
              style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            Text(
              'Keep your shop records safe and up to date.',
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 18),
            _statusCard(
              context,
              icon: cloudReady ? (authenticated ? Icons.cloud_done_rounded : Icons.cloud_outlined) : Icons.phone_android_rounded,
              title: cloudReady
                  ? (authenticated ? 'Dhukaan account connected' : 'Cloud backup available')
                  : 'Saved safely on this device',
              subtitle: cloudReady
                  ? (authenticated
                      ? 'Your account is connected. Sync data & back up now once; after setup, changes sync when internet reconnects while the app is open.'
                      : 'Sign in to enable account-based backup.')
                  : 'Your customers, khata, stock and bills continue working offline. Cloud backup will appear here when enabled for this app.',
              color: cloudReady ? const Color(0xFF146B55) : const Color(0xFF64748B),
            ),
            const SizedBox(height: 14),
            if (authenticated)
              Card(
                child: ListTile(
                  leading: Icon(
                    readableSyncEnabled ? Icons.storage_rounded : Icons.lock_outline_rounded,
                  ),
                  title: const Text('Readable MongoDB collections'),
                  subtitle: Text(
                    readableSyncEnabled
                        ? 'Enabled. Shop records sync as readable documents when internet is available.'
                        : 'Off. Sync data & back up now will ask before uploading readable customer and shop data.',
                  ),
                  trailing: readableSyncEnabled
                      ? TextButton(
                          onPressed: running
                              ? null
                              : () async {
                                  await SyncService.instance.disableReadableCloudSync();
                                  if (!mounted) return;
                                  setState(() => readableSyncEnabled = false);
                                  message('Future readable uploads stopped. Existing MongoDB records were not deleted.');
                                },
                          child: const Text('Turn off'),
                        )
                      : null,
                ),
              ),
            if (authenticated) const SizedBox(height: 14),
            if (!authenticated && cloudReady) ...[
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(register ? 'Create your Dhukaan account' : 'Welcome back',
                          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 5),
                      Text(
                        register
                            ? 'Name, mobile and password are required.'
                            : 'Sign in with your registered mobile number and password.',
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 16),
                      if (register) ...[
                        TextField(
                          controller: name,
                          textCapitalization: TextCapitalization.words,
                          decoration: const InputDecoration(labelText: 'Full name *', prefixIcon: Icon(Icons.person_outline)),
                        ),
                        const SizedBox(height: 12),
                      ],
                      TextField(
                        controller: mobile,
                        keyboardType: TextInputType.phone,
                        maxLength: 10,
                        decoration: const InputDecoration(labelText: 'Mobile number *', prefixIcon: Icon(Icons.phone_android), prefixText: '+91 ', counterText: ''),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: password,
                        obscureText: true,
                        decoration: InputDecoration(labelText: 'Password', helperText: register ? 'At least 10 characters.' : null, prefixIcon: const Icon(Icons.lock_outline)),
                      ),
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: running ? null : authAction,
                          child: Text(running ? 'Please wait…' : register ? 'Create account' : 'Sign in'),
                        ),
                      ),
                      TextButton(
                        onPressed: running ? null : () => setState(() => register = !register),
                        child: Text(register ? 'Already have an account? Sign in' : 'New to Dhukaan? Create account'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (authenticated)
              Card(
                child: ListTile(
                  leading: const CircleAvatar(child: Icon(Icons.verified_user_outlined)),
                  title: const Text('Account is signed in'),
                  subtitle: const Text('Your sign-in token is stored securely on this device.'),
                  trailing: TextButton(onPressed: signOut, child: const Text('Sign out')),
                ),
              ),
            if (authenticated) ...[
              const SizedBox(height: 8),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.key_rounded),
                  title: const Text('Encrypted backup recovery key'),
                  subtitle: const Text('Keep this key somewhere private. It is needed to restore backups on another device.'),
                  trailing: TextButton(
                    onPressed: running ? null : revealRecoveryKey,
                    child: const Text('Show key'),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(child: _metric(context, 'Pending', pending.length.toString(), Icons.cloud_upload_outlined)),
                const SizedBox(width: 10),
                Expanded(child: _metric(context, 'Needs review', conflicts.length.toString(), Icons.rule_folder_outlined)),
              ],
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: running || !authenticated || !cloudReady ? null : runSync,
                icon: running
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.sync_rounded),
                label: Text(running ? 'Syncing…' : 'Sync data & back up now'),
              ),
            ),
            if (authenticated) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: running ? null : restoreCloudBackup,
                  icon: const Icon(Icons.cloud_download_outlined),
                  label: const Text('Restore encrypted backup'),
                ),
              ),
            ],
            const SizedBox(height: 22),
            Row(
              children: [
                Expanded(child: Text('Recent activity', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
                IconButton(onPressed: refresh, tooltip: 'Refresh', icon: const Icon(Icons.refresh_rounded)),
              ],
            ),
            if (pending.isEmpty)
              const Card(child: ListTile(leading: Icon(Icons.check_circle_outline), title: Text('Everything is up to date on this device'), subtitle: Text('New changes are saved locally first.')))
            else
              ...pending.map((item) => Card(
                    child: ListTile(
                      leading: const Icon(Icons.schedule_rounded),
                      title: Text('${item['entity_type']} · ${item['operation']}'),
                      subtitle: Text(
                        'Status: ${item['status']} · Attempts: ${item['attempts']}'
                        '${item['last_error'] == null ? '' : '\nLast error: ${item['last_error']}'}',
                      ),
                    ),
                  )),
            if (conflicts.isNotEmpty) ...[
              const SizedBox(height: 18),
              Text('Items needing review', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              ...conflicts.map((item) => Card(
                    child: ListTile(
                      leading: const Icon(Icons.warning_amber_rounded, color: Colors.deepOrange),
                      title: Text('${item['entity_type']} · ${item['entity_id']}'),
                      subtitle: const Text('Two versions need your attention. Tap to review.'),
                      onTap: () => inspectConflict(item),
                    ),
                  )),
            ],
            const SizedBox(height: 18),
            Text(
              'Encrypted backups run periodically only after a recovery key is saved and an encrypted backup has been established. Older plaintext backups are not automatically restored or overwritten.',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statusCard(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required Color color,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              backgroundColor: color.withValues(alpha: 0.12),
              foregroundColor: color,
              child: Icon(icon),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 5),
                  Text(subtitle),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _metric(BuildContext context, String label, String value, IconData icon) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 10),
            Text(value, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
            Text(label, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
