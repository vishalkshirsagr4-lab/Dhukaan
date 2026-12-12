import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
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
  String _whatsAppNumber(Object? rawPhone) {
    final digits = (rawPhone ?? '').toString().replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length == 10) return '91$digits';
    if (digits.length == 12 && digits.startsWith('91')) return digits;
    return '';
  }

  Future<void> _openWhatsApp({
    required Map<String, Object?> customer,
    required String message,
  }) async {
    final phone = _whatsAppNumber(customer['phone']);
    if (phone.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add a valid 10-digit Indian mobile number for this customer first.')),
      );
      return;
    }
    final uri = Uri.https('wa.me', '/$phone', {'text': message});
    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open WhatsApp. Make sure WhatsApp is installed.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open WhatsApp. You can copy the reminder instead.')),
        );
      }
    }
  }

  Future<void> draft(Map<String, Object?> customer) async {
    final message = await MerchantRepository.instance.paymentReminderDraft(customer['id'] as int);
    final controller = TextEditingController(text: message);
    if (!mounted) { controller.dispose(); return; }
    await showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(
      title: const Text('WhatsApp payment reminder'),
      content: SizedBox(width: 420, child: TextField(
        controller: controller,
        maxLines: 5,
        decoration: const InputDecoration(labelText: 'Review and edit message'),
      )),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Cancel'),
        ),
        TextButton.icon(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: controller.text));
            if (dialogContext.mounted) Navigator.pop(dialogContext);
            if (mounted) ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Reminder copied.')),
            );
          },
          icon: const Icon(Icons.copy),
          label: const Text('Copy'),
        ),
        FilledButton.icon(
          onPressed: () async {
            final phone = _whatsAppNumber(customer['phone']);
            if (phone.isEmpty) {
              if (dialogContext.mounted) {
                ScaffoldMessenger.of(dialogContext).showSnackBar(
                  const SnackBar(content: Text('This customer has no valid mobile number. Add it before opening WhatsApp.')),
                );
              }
              return;
            }
            Navigator.pop(dialogContext);
            await _openWhatsApp(customer: customer, message: controller.text.trim());
          },
          icon: const Icon(Icons.chat),
          label: const Text('Open WhatsApp'),
        ),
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
                trailing: IconButton(tooltip: 'Send WhatsApp reminder', onPressed: balance > 0 ? () => draft(customer) : null, icon: const Icon(Icons.chat_outlined)),
              ));
            },
          ),
    ));
  }
}
