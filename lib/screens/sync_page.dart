import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../data/local_database.dart';
import '../data/sync_service.dart';

class SyncPage extends StatefulWidget {
  const SyncPage({super.key});
  @override State<SyncPage> createState() => _SyncPageState();
}
class _SyncPageState extends State<SyncPage> {
  final endpoint = TextEditingController();
  bool loading = true, running = false;
  List<Map<String, Object?>> pending = [], conflicts = [];
  String? configured;
  @override void initState() { super.initState(); refresh(); }
  @override void dispose() { endpoint.dispose(); super.dispose(); }
  Future<void> refresh() async {
    final db = await LocalDatabase.instance.database;
    final saved = await SyncService.instance.endpoint();
    final p = await db.query('sync_queue', where: "status!='synced'", orderBy: 'created_at DESC', limit: 100);
    final c = await db.query('sync_conflicts', where: "resolution='pending'", orderBy: 'created_at DESC', limit: 100);
    if (!mounted) return;
    setState(() { configured = saved; endpoint.text = saved ?? ''; pending = p; conflicts = c; loading = false; });
  }
  void message(String value) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value))); }
  Future<void> saveEndpoint() async {
    try { await SyncService.instance.saveEndpoint(endpoint.text); await refresh(); message('Sync endpoint saved.'); }
    catch (error) { message(error.toString()); }
  }
  Future<void> runSync() async {
    setState(() => running = true);
    try {
      final result = await SyncService.instance.syncNow();
      message('Sent ${result.sent}; synced ${result.synced}; conflicts ${result.conflicts}; not acknowledged ${result.failed}.');
    } catch (error) { message(error.toString().replaceFirst('Bad state: ', '')); }
    finally { if (mounted) { setState(() => running = false); await refresh(); } }
  }
  Future<void> inspectConflict(Map<String, Object?> conflict) async {
    await showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(
      title: const Text('Conflict details'),
      content: SizedBox(width: 480, child: SingleChildScrollView(child: SelectableText('LOCAL\n${conflict['local_json']}\n\nREMOTE\n${conflict['remote_json']}'))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close')),
        TextButton(onPressed: () async {
          final text = 'LOCAL\n${conflict['local_json']}\nREMOTE\n${conflict['remote_json']}';
          await Clipboard.setData(ClipboardData(text: text));
          if (dialogContext.mounted) Navigator.pop(dialogContext);
          message('Conflict details copied.');
        }, child: const Text('Copy details')),
        FilledButton(onPressed: () async {
          try {
            await SyncService.instance.keepLocalAndRetry(conflict['id'] as int);
            if (dialogContext.mounted) Navigator.pop(dialogContext);
            await refresh();
            message('Local operation queued for retry.');
          } catch (error) { message(error.toString()); }
        }, child: const Text('Keep local & retry')),
      ],
    ));
  }
  @override Widget build(BuildContext context) {
    return Scaffold(body: loading ? const Center(child: CircularProgressIndicator()) : RefreshIndicator(
      onRefresh: refresh,
      child: ListView(padding: const EdgeInsets.all(16), children: [
        Text('Cloud synchronization', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        const Text('Local changes remain saved without internet. Configure a compatible server endpoint before syncing.'),
        const SizedBox(height: 16),
        Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Server URL', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          TextField(controller: endpoint, keyboardType: TextInputType.url, decoration: const InputDecoration(hintText: 'https://your-api.example.com')),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: OutlinedButton(onPressed: saveEndpoint, child: const Text('Save endpoint'))),
            const SizedBox(width: 10),
            Expanded(child: FilledButton.icon(onPressed: running || configured == null ? null : runSync, icon: running ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.sync), label: Text(running ? 'Syncing…' : 'Sync now'))),
          ]),
        ]))),
        const SizedBox(height: 16),
        Row(children: [Expanded(child: Text('Pending operations (${pending.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17))), TextButton(onPressed: refresh, child: const Text('Refresh'))]),
        if (pending.isEmpty) const Card(child: ListTile(leading: Icon(Icons.check_circle_outline, color: Colors.green), title: Text('No pending operations')))
        else ...pending.map((row) => Card(child: ListTile(
          leading: const Icon(Icons.cloud_upload_outlined),
          title: Text('${row['entity_type']} • ${row['operation']}'),
          subtitle: Text('Status: ${row['status']} • Attempts: ${row['attempts']}\n${row['last_error'] ?? row['operation_id']}'),
          isThreeLine: true,
        ))),
        const SizedBox(height: 16),
        Text('Unresolved conflicts (${conflicts.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
        if (conflicts.isEmpty) const Card(child: ListTile(leading: Icon(Icons.verified_outlined), title: Text('No unresolved conflicts')))
        else ...conflicts.map((item) => Card(child: ListTile(
          leading: const Icon(Icons.warning_amber, color: Colors.deepOrange),
          title: Text('${item['entity_type']} • ${item['entity_id']}'),
          subtitle: Text('Operation: ${item['operation_id']}'),
          onTap: () => inspectConflict(item),
        ))),
        const SizedBox(height: 12),
        const Text('Server contract: POST /sync/batch with operation_id on every mutation. The server must enforce a unique operation_id constraint and return accepted operation IDs or conflict records. A client alone cannot guarantee server-side duplicate prevention.', style: TextStyle(color: Colors.grey)),
      ]),
    ));
  }
}
