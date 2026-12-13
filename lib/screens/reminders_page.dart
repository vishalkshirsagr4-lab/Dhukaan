import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:sqflite/sqflite.dart';
import 'package:url_launcher/url_launcher.dart';
import '../data/local_database.dart';
import '../data/merchant_repository.dart';
import '../data/payment_link.dart';
import '../data/whatsapp_phone.dart';

class RemindersPage extends StatefulWidget {
  const RemindersPage({super.key});
  @override State<RemindersPage> createState() => _RemindersPageState();
}
class _RemindersPageState extends State<RemindersPage> {
  List<Map<String, Object?>> customers = [];
  Map<int, int> balances = {};
  String upiId = '';
  String shopName = 'Dhukaan';
  bool loading = true;
  final money = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);
  @override void initState() { super.initState(); load(); }
  Future<void> load() async {
    final db = await LocalDatabase.instance.database;
    final items = await db.query('customers', orderBy: 'name COLLATE NOCASE');
    final settings = await db.query(
      'app_settings',
      where: 'key IN (?, ?)',
      whereArgs: ['merchant_upi_id', 'shop_name'],
    );
    final savedSettings = {
      for (final setting in settings)
        setting['key'] as String: setting['value'] as String,
    };
    final next = <int, int>{};
    for (final item in items) {
      final id = item['id'] as int;
      final result = await db.rawQuery("SELECT COALESCE(SUM(CASE WHEN type='credit' THEN amount_paise ELSE -amount_paise END),0) AS balance FROM ledger_entries WHERE customer_id=?", [id]);
      next[id] = (result.first['balance'] as num).toInt();
    }
    if (!mounted) return;
    setState(() {
      customers = items;
      balances = next;
      upiId = savedSettings['merchant_upi_id'] ?? '';
      shopName = savedSettings['shop_name'] ?? 'Dhukaan';
      loading = false;
    });
  }

  Future<void> configureUpi() async {
    final upiController = TextEditingController(text: upiId);
    final shopController = TextEditingController(text: shopName);
    var invalid = false;
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Payment link settings'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Enter your real merchant UPI ID. Leave it empty to remove UPI links from reminders.'),
              const SizedBox(height: 12),
              TextField(
                controller: upiController,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'Merchant UPI ID',
                  hintText: 'yourname@bank',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: shopController,
                decoration: const InputDecoration(labelText: 'Payee name'),
              ),
              if (invalid)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    'Enter a valid UPI ID, or leave the field empty to disable UPI links.',
                    style: TextStyle(color: Colors.red),
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final value = upiController.text.trim();
                if (value.isNotEmpty && !PaymentLink.isValidUpiId(value)) {
                  setDialogState(() => invalid = true);
                  return;
                }
                if (shopController.text.trim().isEmpty) {
                  setDialogState(() => invalid = true);
                  return;
                }
                Navigator.pop(dialogContext, true);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) {
      final db = await LocalDatabase.instance.database;
      await db.insert(
        'app_settings',
        {'key': 'merchant_upi_id', 'value': upiController.text.trim()},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await db.insert(
        'app_settings',
        {'key': 'shop_name', 'value': shopController.text.trim()},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      if (mounted) {
        setState(() {
          upiId = upiController.text.trim();
          shopName = shopController.text.trim();
        });
      }
    }
    upiController.dispose();
    shopController.dispose();
  }
  Future<String?> _phoneForReminder(Map<String, Object?> customer) async {
    final saved = WhatsAppPhone.normalizeIndian((customer['phone'] ?? '').toString());
    if (saved.isNotEmpty) return saved;

    final controller = TextEditingController();
    var invalid = false;
    final phone = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Enter WhatsApp number'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Enter a 10-digit Indian mobile number. It will be used for this reminder only.'),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                autofocus: true,
                keyboardType: TextInputType.phone,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                maxLength: 10,
                decoration: const InputDecoration(
                  labelText: 'WhatsApp number',
                  hintText: '9876543210',
                  prefixText: '+91 ',
                ),
              ),
              if (invalid)
                const Text(
                  'Enter a valid 10-digit Indian mobile number.',
                  style: TextStyle(color: Colors.red),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final normalized = WhatsAppPhone.normalizeIndian(controller.text);
                if (normalized.isEmpty) {
                  setDialogState(() => invalid = true);
                  return;
                }
                Navigator.pop(dialogContext, normalized);
              },
              child: const Text('Continue'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    return phone;
  }

  Future<void> _openWhatsApp({
    required String phone,
    required String message,
  }) async {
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
    final phone = await _phoneForReminder(customer);
    if (phone == null || !mounted) return;
    var message = await MerchantRepository.instance.paymentReminderDraft(customer['id'] as int);
    final outstanding = balances[customer['id'] as int] ?? 0;
    if (upiId.isNotEmpty && outstanding > 0) {
      final paymentUri = PaymentLink.create(
        upiId: upiId,
        payeeName: shopName,
        amountPaise: outstanding,
      );
      message = '$message\nPay using UPI: $paymentUri';
    }
    if (!mounted) return;
    final controller = TextEditingController(text: message);
    await showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(
      title: const Text('WhatsApp payment reminder'),
      content: SizedBox(width: 420, child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: controller,
            maxLines: 5,
            decoration: const InputDecoration(labelText: 'Review and edit message'),
          ),
          const SizedBox(height: 8),
          const Text('WhatsApp opens with this draft. Review it and tap Send there.'),
        ],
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
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Reminder copied.')),
              );
            }
          },
          icon: const Icon(Icons.copy),
          label: const Text('Copy'),
        ),
        FilledButton.icon(
          onPressed: () async {
            if (!dialogContext.mounted) return;
            Navigator.pop(dialogContext);
            await _openWhatsApp(phone: phone, message: controller.text.trim());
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
      child: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Payment reminders',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
                  ),
                ),
                TextButton.icon(
                  onPressed: configureUpi,
                  icon: const Icon(Icons.account_balance_wallet_outlined),
                  label: Text(upiId.isEmpty ? 'Set up UPI' : 'UPI settings'),
                ),
              ],
            ),
          ),
          if (customers.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 100),
              child: Center(child: Text('Add customers to prepare payment reminders.')),
            )
          else
            ...customers.map((customer) {
              final balance = balances[customer['id'] as int] ?? 0;
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 3),
                child: Card(child: ListTile(
                  leading: const CircleAvatar(child: Icon(Icons.person_outline)),
                  title: Text(customer['name'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('Outstanding: ${money.format(balance / 100)}'),
                  trailing: IconButton(tooltip: 'Send WhatsApp reminder', onPressed: balance > 0 ? () => draft(customer) : null, icon: const Icon(Icons.chat_outlined)),
                )),
              );
            }),
        ],
      ),
    ));
  }
}
