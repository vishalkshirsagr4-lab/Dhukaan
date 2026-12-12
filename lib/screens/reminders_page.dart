import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../data/local_database.dart';
import '../data/merchant_repository.dart';

class RemindersPage extends StatefulWidget {
  const RemindersPage({super.key});
  @override State<RemindersPage> createState() => _RemindersPageState();
}
class _RemindersPageState extends State<RemindersPage> {
  List<Map<String, Object?>> customers = [];
  Map<int, int> balances = {};
  bool loading = true;
  final money = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);
  @override void initState() { super.initState(); load(); }
  Future<void> load() async {
    final db = await LocalDatabase.instance.database;
    final items = await db.query('customers', orderBy: 'name COLLATE NOCASE');
    final next = <int, int>{};
    for (final item in items) {
      final id = item['id'] as int;
      final result = await db.rawQuery("SELECT COALESCE(SUM(CASE WHEN type='credit' THEN amount_paise ELSE -amount_paise END),0) AS balance FROM ledger_entries WHERE customer_id=?", [id]);
      next[id] = (result.first['balance'] as num).toInt();
    }
    if (!mounted) return;
    setState(() { customers = items; balances = next; loading = false; });
  }
  Future<void> draft(Map<String, Object?> customer) async {
    final message = await MerchantRepository.instance.paymentReminderDraft(customer['id'] as int);
    final controller = TextEditingController(text: message);
    if (!mounted) { controller.dispose(); return; }
    await showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(
      title: const Text('Payment reminder draft'),
      content: SizedBox(width: 420, child: TextField(controller: controller, maxLines: 5, decoration: const InputDecoration(labelText: 'Edit message'))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close')),
        FilledButton.icon(onPressed: () async {
          await Clipboard.setData(ClipboardData(text: controller.text));
          if (dialogContext.mounted) Navigator.pop(dialogContext);
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Reminder copied.')));
        }, icon: const Icon(Icons.copy), label: const Text('Copy')),
      ],
    ));
    controller.dispose();
  }
  @override Widget build(BuildContext context) {
    return Scaffold(body: loading ? const Center(child: CircularProgressIndicator()) : RefreshIndicator(
      onRefresh: load,
      child: customers.isEmpty
        ? ListView(children: const [SizedBox(height: 220), Center(child: Text('Add customers to prepare payment reminders.'))])
        : ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: customers.length,
            separatorBuilder: (_, __) => const SizedBox(height: 6),
            itemBuilder: (context, index) {
              final customer = customers[index];
              final balance = balances[customer['id'] as int] ?? 0;
              return Card(child: ListTile(
                leading: const CircleAvatar(child: Icon(Icons.person_outline)),
                title: Text(customer['name'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text('Outstanding: ${money.format(balance / 100)}'),
                trailing: IconButton(tooltip: 'Prepare reminder', onPressed: balance > 0 ? () => draft(customer) : null, icon: const Icon(Icons.message_outlined)),
              ));
            },
          ),
    ));
  }
}
