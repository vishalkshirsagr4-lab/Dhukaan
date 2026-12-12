import 'package:flutter/material.dart';
import '../data/local_database.dart';
import '../data/sync_service.dart';
import '../data/cloud_backup_service.dart';

class SyncPage extends StatefulWidget {
  const SyncPage({super.key});

  @override
  State<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends State<SyncPage> {
  final email = TextEditingController();
  final password = TextEditingController();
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
    super.dispose();
  }

  Future<void> refresh() async {
    try {
      final db = await LocalDatabase.instance.database;
      final savedEndpoint = await SyncService.instance.endpoint() ??
          'https://dhukaan-api.vishalkshirsagr4.workers.dev';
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
      final result = await CloudBackupService.instance.afterAuthentication();
      password.clear();
      await refresh();
      switch (result) {
        case CloudBootstrapResult.restored:
          message('Signed in. Your cloud shop data has been restored.');
        case CloudBootstrapResult.uploadedLocal:
          message('Account ready. Your existing shop data was backed up.');
        case CloudBootstrapResult.remoteAvailable:
          message('Signed in. A cloud backup exists; use Restore only after reviewing the warning.');
      }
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
      final savedAt = await CloudBackupService.instance.backupNow();
      message('All shop records backed up successfully at ${savedAt.toLocal()}.');
    } catch (error) {
      message(error.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) {
        setState(() => running = false);
        await refresh();
      }
    }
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
    setState(() => running = true);
    try {
      final restoredAt = await CloudBackupService.instance.restoreNow();
      await refresh();
      message('Cloud backup restored from ${restoredAt.toLocal()}.');
    } catch (error) {
      message(error.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => running = false);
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
                      ? 'Your account is connected. Your shop data is backed up to your cloud account.'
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
            if (authenticated) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: running ? null : restoreCloudBackup,
                  icon: const Icon(Icons.cloud_download_outlined),
                  label: const Text('Restore cloud backup'),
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
              'Automatic cloud backups run periodically while the app is open and when it goes into the background. Keep the app online periodically so the latest changes can upload.',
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
