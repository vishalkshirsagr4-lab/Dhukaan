import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../data/local_database.dart';

class CustomerDetailPage extends StatefulWidget {
  const CustomerDetailPage({super.key, required this.customerId});

  final int customerId;

  @override
  State<CustomerDetailPage> createState() => _CustomerDetailPageState();
}

class _CustomerDetailPageState extends State<CustomerDetailPage> {
  Map<String, Object?>? _customer;
  List<Map<String, Object?>> _entries = [];
  int _balancePaise = 0;
  bool _loading = true;
  String? _error;

  final _money =
      NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);
  final _date = DateFormat('dd MMM yyyy, hh:mm a');

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final db = await LocalDatabase.instance.database;
      final customers = await db.query(
        'customers',
        where: 'id=?',
        whereArgs: [widget.customerId],
        limit: 1,
      );
      if (customers.isEmpty) throw StateError('Customer no longer exists.');
      final entries = await db.query(
        'ledger_entries',
        where: 'customer_id=?',
        whereArgs: [widget.customerId],
        orderBy: 'created_at DESC, id DESC',
      );
      final balanceRows = await db.rawQuery(
        '''SELECT COALESCE(SUM(
             CASE WHEN type='credit' THEN amount_paise ELSE -amount_paise END
           ), 0) AS balance
           FROM ledger_entries WHERE customer_id=?''',
        [widget.customerId],
      );
      if (!mounted) return;
      setState(() {
        _customer = customers.single;
        _entries = entries;
        _balancePaise = (balanceRows.single['balance'] as num).toInt();
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString().replaceFirst('Bad state: ', '');
        _loading = false;
      });
    }
  }

  Widget _entryTile(Map<String, Object?> entry) {
    final isCredit = entry['type'] == 'credit';
    final amount = (entry['amount_paise'] as num).toInt() / 100;
    final createdAt = DateTime.tryParse(entry['created_at'] as String);
    final note = (entry['note'] as String?) ?? '';
    return Card(
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: isCredit
              ? const Color(0xFFFFE8E5)
              : const Color(0xFFE4F3EA),
          child: Icon(
            isCredit ? Icons.arrow_upward : Icons.arrow_downward,
            color: isCredit ? Colors.red.shade700 : Colors.green.shade700,
          ),
        ),
        title: Text(isCredit ? 'Credit given' : 'Payment received'),
        subtitle: Text([
          if (createdAt != null) _date.format(createdAt),
          if (note.isNotEmpty) note,
        ].join('\n')),
        isThreeLine: note.isNotEmpty,
        trailing: Text(
          '${isCredit ? '+' : '−'}${_money.format(amount)}',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: isCredit ? Colors.red.shade700 : Colors.green.shade700,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final customer = _customer;
    return Scaffold(
      appBar: AppBar(
        title: Text(customer?['name'] as String? ?? 'Customer'),
        actions: [
          IconButton(
            tooltip: 'Refresh customer',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_error != null)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          'Could not load customer: $_error',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    )
                  else ...[
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              (customer?['phone'] as String?)?.isNotEmpty == true
                                  ? customer!['phone'] as String
                                  : 'No phone added',
                              style: Theme.of(context).textTheme.bodyLarge,
                            ),
                            const SizedBox(height: 12),
                            const Text('Current balance'),
                            Text(
                              _money.format(_balancePaise / 100),
                              style: Theme.of(context)
                                  .textTheme
                                  .headlineSmall
                                  ?.copyWith(fontWeight: FontWeight.w800),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Khata history',
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 8),
                    if (_entries.isEmpty)
                      const Card(
                        child: Padding(
                          padding: EdgeInsets.all(16),
                          child: Text('No khata entries for this customer yet.'),
                        ),
                      )
                    else
                      ..._entries.map(_entryTile),
                  ],
                ],
              ),
            ),
    );
  }
}
