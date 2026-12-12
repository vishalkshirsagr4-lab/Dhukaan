import 'package:flutter/material.dart';
import '../data/local_database.dart';
import '../data/sync_service.dart';
import '../data/encrypted_backup_service.dart';

class SyncPage extends StatefulWidget {
  const SyncPage({super.key});

  @override
  State<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends State<SyncPage> {
  final email = TextEditingController();
  final password = TextEditingController();
  final recoveryKeyInput = TextEditingController();
  bool loading = true;
  bool running = false;
  bool register = true;
  bool authenticated = false;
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
    email.dispose();
    password.dispose();
    recoveryKeyInput.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    try {
      final db = await LocalDatabase.instance.database;
      final savedEndpoint = await SyncService.instance.endpoint();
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
      if (!mounted) return;
      setState(() {
        endpoint = savedEndpoint;
        pending = p;
        conflicts = c;
        authenticated = auth;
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
    if (email.text.trim().isEmpty || password.text.isEmpty) {
      message('Enter your email and password.');
      return;
    }
    setState(() => running = true);
    try {
      await SyncService.instance.authenticate(
        baseUrl: endpoint!,
        email: email.text,
        password: password.text,
        register: register,
      );
      password.clear();
      await refresh();
      message(register ? 'Your Dhukaan account is ready.' : 'You are signed in.');
    } catch (error) {
      message(error.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => running = false);
    }
  }

  Future<void> setupRecoveryKey() async {
    try {
      var key = await EncryptedBackupService.instance.revealSavedRecoveryKey();
      if (key == null) key = await EncryptedBackupService.instance.createRecoveryKey();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Your Dhukaan recovery key'),
          content: SingleChildScrollView(
            child: SelectableText(
              '$key\\n\\nSave this key somewhere private and safe. Anyone with this key and access to your account backup can read your shop records. Dhukaan cannot recover it if you lose it.',
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('I saved my key'),
            ),
          ],
        ),
      );
    } catch (error) {
      message(error.toString().replaceFirst('Bad state: ', ''));
    }
  }

  Future<void> uploadEncryptedBackup() async {
    setState(() => running = true);
    try {
      await EncryptedBackupService.instance.uploadSnapshot();
      message('Encrypted shop backup saved to your account.');
    } catch (error) {
      message(error.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) {
        setState(() => running = false);
        await refresh();
      }
    }
  }

  Future<void> restoreEncryptedBackup() async {
    recoveryKeyInput.text =
        await EncryptedBackupService.instance.revealSavedRecoveryKey() ?? '';
    if (!mounted) return;
    final key = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Restore encrypted backup'),
        content: TextField(
          controller: recoveryKeyInput,
          minLines: 2,
          maxLines: 3,
          decoration: const InputDecoration(labelText: 'Recovery key'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, recoveryKeyInput.text.trim()),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (key == null || key.isEmpty || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Replace this device data?'),
        content: const Text(
          'Restoring replaces the customers, ledger, products, bills, and sync history currently stored on this device. First make sure this device has its own backup.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Restore and replace'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => running = true);
    try {
      await EncryptedBackupService.instance.restoreSnapshot(key);
      message('Backup restored. This device now has the cloud snapshot.');
      await refresh();
    } catch (error) {
      message(error.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => running = false);
    }
  }

  Future<void> signOut() async {
    await SyncService.instance.signOut();
    await refresh();
    message('Signed out on this device.');
  }

  Future<void> runSync() async {
    if (endpoint == null || endpoint!.isEmpty) {
      message('Cloud backup is not enabled in this app build yet.');
      return;
    }
    setState(() => running = true);
    try {
      final result = await SyncService.instance.syncNow();
      message(
        'Sent ${result.sent} • Saved to cloud ${result.synced} • '
        'Needs review ${result.conflicts} • Not confirmed ${result.failed}',
      );
    } catch (error) {
      message(error.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) {
        setState(() => running = false);
        await refresh();
      }
    }
  }

  Future<void> inspectConflict(Map<String, Object?> conflict) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Backup item needs review'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: SelectableText(
              'ON THIS DEVICE\n${conflict['local_json']}\n\nCLOUD COPY\n${conflict['remote_json']}',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
          FilledButton(
            onPressed: () async {
              try {
                await SyncService.instance.keepLocalAndRetry(conflict['id'] as int);
                if (dialogContext.mounted) Navigator.pop(dialogContext);
                await refresh();
                message('Local change queued to retry.');
              } catch (error) {
                message(error.toString());
              }
            },
            child: const Text('Keep this device copy'),
          ),
        ],
      ),
    );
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
                      ? 'Your account is signed in. You can send pending changes when online.'
                      : 'Sign in to enable account-based backup.')
                  : 'Your customers, khata, stock and bills continue working offline. Cloud backup will appear here when enabled for this app.',
              color: cloudReady ? const Color(0xFF146B55) : const Color(0xFF64748B),
            ),
            const SizedBox(height: 14),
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
                            ? 'Use an email and a password of at least 10 characters.'
                            : 'Sign in to continue backing up your shop records.',
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: email,
                        keyboardType: TextInputType.emailAddress,
                        autocorrect: false,
                        decoration: const InputDecoration(labelText: 'Email address', prefixIcon: Icon(Icons.mail_outline)),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: password,
                        obscureText: true,
                        decoration: const InputDecoration(labelText: 'Password', prefixIcon: Icon(Icons.lock_outline)),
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
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Encrypted device-to-device backup',
                          style: TextStyle(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 6),
                      const Text('Your shop database is encrypted on this device before upload. Keep the recovery key safe; it is required to restore on another device.'),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: running ? null : setupRecoveryKey,
                        icon: const Icon(Icons.key_outlined),
                        label: const Text('Show / set up recovery key'),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: running ? null : uploadEncryptedBackup,
                              icon: const Icon(Icons.cloud_upload_outlined),
                              label: const Text('Encrypted backup'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: running ? null : restoreEncryptedBackup,
                              icon: const Icon(Icons.cloud_download_outlined),
                              label: const Text('Restore'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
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
                label: Text(running ? 'Backing up…' : 'Back up now'),
              ),
            ),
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
                      subtitle: Text('Status: ${item['status']} · Attempts: ${item['attempts']}'),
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
              'Your device remains the working copy. Keep a separate backup until cloud restore and multi-device sync are fully available.',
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
