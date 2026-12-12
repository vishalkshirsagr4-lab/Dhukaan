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
  @override Widget build(BuildContext context) {
    return Scaffold(
      body: loading ? const Center(child: CircularProgressIndicator()) : RefreshIndicator(
        onRefresh: load,
        child: rows.isEmpty
          ? ListView(children: const [SizedBox(height: 220), Center(child: Text('No activity recorded yet.'))])
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: rows.length,
              separatorBuilder: (_, __) => const SizedBox(height: 6),
              itemBuilder: (context, index) {
                final row = rows[index];
                final date = DateTime.tryParse(row['created_at'] as String);
                final title = '${row['entity_type']} • ${row['action']}';
                final detail = row['details'] as String;
                final timestamp = date == null ? '' : DateFormat('dd MMM yyyy, hh:mm a').format(date);
                return Card(child: ListTile(
                  leading: const CircleAvatar(child: Icon(Icons.history)),
                  title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('$detail\n$timestamp'),
                  isThreeLine: true,
                  trailing: Text('#${row['entity_id']}'),
                ));
              },
            ),
      ),
    );
  }
}
