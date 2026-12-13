import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../data/local_database.dart';

class AuditPage extends StatefulWidget {
  const AuditPage({super.key});
  @override State<AuditPage> createState() => _AuditPageState();
}
class _AuditPageState extends State<AuditPage> {
  List<Map<String, Object?>> rows = [];
  bool loading = true;
  @override void initState() { super.initState(); load(); }
  Future<void> load() async {
    final db = await LocalDatabase.instance.database;
    final result = await db.query('audit_log', orderBy: 'created_at DESC', limit: 300);
    if (!mounted) return;
    setState(() { rows = result; loading = false; });
  }

  Future<void> verify() async {
    try {
      final valid = await LocalDatabase.instance.verifyAuditIntegrity();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(valid
            ? 'Audit chain verified. No changes were detected.'
            : 'Tampering detected: the audit chain is invalid.'),
        backgroundColor: valid ? Colors.green.shade700 : Colors.red.shade700,
      ));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not verify audit chain: $error')),
      );
    }
  }

  Widget _header() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
        child: Row(
          children: [
            const Expanded(
              child: Text(
                'Tamper-evident audit history',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            TextButton.icon(
              onPressed: verify,
              icon: const Icon(Icons.verified_outlined),
              label: const Text('Verify'),
            ),
          ],
        ),
      );

  @override Widget build(BuildContext context) {
    return Scaffold(
      body: loading ? const Center(child: CircularProgressIndicator()) : RefreshIndicator(
        onRefresh: load,
        child: ListView(
          children: [
            _header(),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Text('Hash chaining detects edits to saved entries; it cannot prevent someone with full database access from rewriting the entire chain.'),
            ),
            if (rows.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 100),
                child: Center(child: Text('No activity recorded yet.')),
              )
            else
              ...rows.map((row) {
                final date = DateTime.tryParse(row['created_at'] as String);
                final title = '${row['entity_type']} • ${row['action']}';
                final detail = row['details'] as String;
                final timestamp = date == null ? '' : DateFormat('dd MMM yyyy, hh:mm a').format(date);
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 3),
                  child: Card(child: ListTile(
                    leading: const CircleAvatar(child: Icon(Icons.history)),
                    title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text('$detail\n$timestamp'),
                    isThreeLine: true,
                    trailing: Text('#${row['entity_id']}'),
                  )),
                );
              }),
          ],
        ),
      ),
    );
  }
}
