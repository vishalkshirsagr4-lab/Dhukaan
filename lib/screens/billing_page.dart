import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../data/bill_discount.dart';
import '../data/local_database.dart';
import '../data/merchant_repository.dart';

class BillingPage extends StatefulWidget {
  const BillingPage({super.key});

  @override
  State<BillingPage> createState() => _BillingPageState();
}

class _BillDraft {
  _BillDraft(this.productId, this.quantity);

  int productId;
  final TextEditingController quantity;
}

class _BillingPageState extends State<BillingPage> {
  List<Map<String, Object?>> products = [];
  List<Map<String, Object?>> customers = [];
  final List<_BillDraft> lines = [];
  final paid = TextEditingController(text: '0');
  final discount = TextEditingController(text: '0');
  final note = TextEditingController();
  int? customerId;
  BillDiscountKind discountKind = BillDiscountKind.fixed;
  bool loading = true;
  bool saving = false;

  final money =
      NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    for (final line in lines) {
      line.quantity.dispose();
    }
    paid.dispose();
    discount.dispose();
    note.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final db = await LocalDatabase.instance.database;
    final results = await Future.wait([
      db.query(
        'products',
        where: 'is_active=1 AND stock_qty>0',
        orderBy: 'name COLLATE NOCASE',
      ),
      db.query('customers', orderBy: 'name COLLATE NOCASE'),
    ]);
    if (!mounted) return;
    setState(() {
      products = results[0];
      customers = results[1];
      customerId = customers.isEmpty ? null : customers.first['id'] as int;
      loading = false;
    });
  }

  Map<String, Object?>? product(int id) {
    for (final item in products) {
      if (item['id'] == id) return item;
    }
    return null;
  }

  int get total {
    var amount = 0;
    for (final line in lines) {
      final item = product(line.productId);
      final quantity = double.tryParse(line.quantity.text) ?? 0;
      if (item != null && quantity > 0 && quantity.isFinite) {
        amount += ((item['price_paise'] as int) * quantity).round();
      }
    }
    return amount;
  }

  String? get discountError {
    final value = double.tryParse(discount.text.trim());
    if (value == null || !value.isFinite || value < 0) {
      return 'Enter a valid discount.';
    }
    try {
      BillDiscount.calculatePaise(
        subtotalPaise: total,
        value: value,
        kind: discountKind,
      );
    } on FormatException catch (error) {
      return error.message.toString();
    }
    return null;
  }

  int get discountPaise {
    final value = double.tryParse(discount.text.trim());
    if (value == null || !value.isFinite || value < 0) return 0;
    try {
      return BillDiscount.calculatePaise(
        subtotalPaise: total,
        value: value,
        kind: discountKind,
      );
    } on FormatException {
      return 0;
    }
  }

  int get discountedTotal => total - discountPaise;

  void msg(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  void addLine() {
    if (products.isEmpty) {
      msg('Add products with stock first.');
      return;
    }
    setState(() {
      lines.add(
        _BillDraft(
          products.first['id'] as int,
          TextEditingController(text: '1'),
        ),
      );
    });
  }

  Future<void> saveBill() async {
    if (lines.isEmpty) {
      msg('Add at least one product.');
      return;
    }
    final subtotalPaise = total;
    final discountValue = double.tryParse(discount.text.trim());
    if (discountValue == null ||
        !discountValue.isFinite ||
        discountValue < 0) {
      msg('Enter a valid discount.');
      return;
    }
    final int discountAmountPaise;
    try {
      discountAmountPaise = BillDiscount.calculatePaise(
        subtotalPaise: subtotalPaise,
        value: discountValue,
        kind: discountKind,
      );
    } on FormatException catch (error) {
      msg(error.message.toString());
      return;
    }

    final amountReceived = double.tryParse(paid.text.trim());
    if (amountReceived == null ||
        !amountReceived.isFinite ||
        amountReceived < 0) {
      msg('Enter a valid payment.');
      return;
    }
    final netTotal = subtotalPaise - discountAmountPaise;
    if (amountReceived > netTotal / 100) {
      msg('Payment cannot exceed the discounted bill total.');
      return;
    }
    final paidPaise = (amountReceived * 100).round();

    final parsed = <BillLine>[];
    for (final line in lines) {
      final quantity = double.tryParse(line.quantity.text.trim());
      if (quantity == null || !quantity.isFinite || quantity <= 0) {
        msg('Enter a valid quantity for every item.');
        return;
      }
      parsed.add(BillLine(productId: line.productId, quantity: quantity));
    }
    if (paidPaise < netTotal && customerId == null) {
      msg('Select a customer for unpaid credit.');
      return;
    }

    setState(() => saving = true);
    try {
      await MerchantRepository.instance.createBill(
        lines: parsed,
        customerId: customerId,
        discountPaise: discountAmountPaise,
        paidPaise: paidPaise,
        note: note.text.trim(),
      );
      if (!mounted) return;
      for (final line in lines) {
        line.quantity.dispose();
      }
      setState(() => lines.clear());
      paid.text = '0';
      discount.text = '0';
      note.clear();
      await load();
      msg('Bill saved offline with discount applied.');
    } catch (error) {
      msg(error.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final subtotalPaise = total;
    final discountAmountPaise = discountPaise;
    final netTotalPaise = discountedTotal;
    final received = double.tryParse(paid.text.trim());
    final receivedPaise =
        received != null && received.isFinite && received > 0
            ? (received * 100).round()
            : 0;
    final balanceDuePaise =
        (netTotalPaise - receivedPaise).clamp(0, netTotalPaise);

    return Scaffold(
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : products.isEmpty
              ? const Center(
                  child: Text(
                    'No products with available stock. Add products in Inventory first.',
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'New bill',
                            style: Theme.of(context)
                                .textTheme
                                .titleLarge
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                        ),
                        Text(
                          'Offline ready',
                          style: TextStyle(color: Colors.green.shade700),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: DropdownButtonFormField<int?>(
                          initialValue: customerId,
                          decoration:
                              const InputDecoration(labelText: 'Customer'),
                          items: [
                            const DropdownMenuItem<int?>(
                              value: null,
                              child: Text('Walk-in customer'),
                            ),
                            ...customers.map(
                              (customer) => DropdownMenuItem<int?>(
                                value: customer['id'] as int,
                                child: Text(customer['name'] as String),
                              ),
                            ),
                          ],
                          onChanged: (value) =>
                              setState(() => customerId = value),
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Items',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: addLine,
                          icon: const Icon(Icons.add),
                          label: const Text('Add item'),
                        ),
                      ],
                    ),
                    if (lines.isEmpty)
                      const Card(
                        child: Padding(
                          padding: EdgeInsets.all(16),
                          child: Text('Add products to this bill.'),
                        ),
                      ),
                    ...lines.asMap().entries.map((entry) {
                      final line = entry.value;
                      final item = product(line.productId);
                      final quantity =
                          double.tryParse(line.quantity.text) ?? 0;
                      final lineTotal = item == null
                          ? 0
                          : ((item['price_paise'] as int) * quantity).round();
                      return Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: DropdownButtonFormField<int>(
                                      initialValue: line.productId,
                                      decoration: const InputDecoration(
                                        labelText: 'Product',
                                      ),
                                      items: products.map((product) {
                                        return DropdownMenuItem<int>(
                                          value: product['id'] as int,
                                          child: Text(
                                            product['name'] as String,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        );
                                      }).toList(),
                                      onChanged: (value) {
                                        if (value != null) {
                                          setState(
                                            () => line.productId = value,
                                          );
                                        }
                                      },
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Remove item',
                                    onPressed: () => setState(() {
                                      lines.removeAt(entry.key).quantity.dispose();
                                    }),
                                    icon: const Icon(Icons.delete_outline),
                                  ),
                                ],
                              ),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: line.quantity,
                                      keyboardType:
                                          const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                      decoration: InputDecoration(
                                        labelText: 'Quantity',
                                        helperText:
                                            'Available: ${item?['stock_qty'] ?? 0} ${item?['unit'] ?? ''}',
                                      ),
                                      onChanged: (_) => setState(() {}),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Text(
                                    money.format(lineTotal / 100),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text('Subtotal'),
                                Text(money.format(subtotalPaise / 100)),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: DropdownButtonFormField<BillDiscountKind>(
                                    initialValue: discountKind,
                                    decoration: const InputDecoration(
                                      labelText: 'Discount type',
                                    ),
                                    items: const [
                                      DropdownMenuItem(
                                        value: BillDiscountKind.fixed,
                                        child: Text('Fixed amount'),
                                      ),
                                      DropdownMenuItem(
                                        value: BillDiscountKind.percentage,
                                        child: Text('Percentage'),
                                      ),
                                    ],
                                    onChanged: (value) {
                                      if (value != null) {
                                        setState(() => discountKind = value);
                                      }
                                    },
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: TextField(
                                    controller: discount,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                    decoration: InputDecoration(
                                      labelText: 'Discount',
                                      suffixText:
                                          discountKind == BillDiscountKind.percentage
                                              ? '%'
                                              : '₹',
                                      errorText: discountError,
                                    ),
                                    onChanged: (_) => setState(() {}),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text('Discount amount'),
                                Text(
                                  '-${money.format(discountAmountPaise / 100)}',
                                ),
                              ],
                            ),
                            const Divider(height: 24),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text(
                                  'Total after discount',
                                  style: TextStyle(fontWeight: FontWeight.w700),
                                ),
                                Text(
                                  money.format(netTotalPaise / 100),
                                  style: const TextStyle(
                                    fontSize: 22,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: paid,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              decoration: const InputDecoration(
                                labelText: 'Amount received',
                                prefixText: '₹ ',
                              ),
                              onChanged: (_) => setState(() {}),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: note,
                              decoration: const InputDecoration(
                                labelText: 'Note (optional)',
                              ),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text('Balance due'),
                                Text(
                                  money.format(balanceDuePaise / 100),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: Colors.deepOrange,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: saving ? null : saveBill,
                      icon: saving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.receipt_long),
                      label: Text(saving ? 'Saving…' : 'Save bill offline'),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Discount is applied to the bill total. Stock deduction and any unpaid Khata credit are saved with the bill in one SQLite transaction.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.grey),
                    ),
                  ],
                ),
    );
  }
}
