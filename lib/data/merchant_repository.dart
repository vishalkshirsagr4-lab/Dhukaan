import 'dart:convert';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import '../data/local_database.dart';

/// Local-first business operations. Every mutation and its outbox event commit
/// together, so an app crash cannot leave a business change unscheduled for sync.
class MerchantRepository {
  MerchantRepository._();
  static final instance = MerchantRepository._();
  final _ids = const Uuid();
  Future<Database> get _db => LocalDatabase.instance.database;
  String get _now => DateTime.now().toUtc().toIso8601String();

  Future<void> _audit(Transaction t, String type, int id, String action,
      Map<String, Object?>? before, Map<String, Object?> after) async {
    await t.insert('audit_log', {
      'entity_type': type, 'entity_id': id, 'action': action,
      'details': action, 'created_at': _now,
      'before_json': before == null ? null : jsonEncode(before),
      'after_json': jsonEncode(after),
    });
  }

  Future<void> _enqueue(Transaction t, String mutation, String type,
      Object id, String operation, Map<String, Object?> payload) async {
    await t.insert('sync_queue', {
      'mutation_id': mutation, 'entity_type': type, 'entity_id': id.toString(),
      'operation': operation, 'payload_json': jsonEncode(payload),
      'created_at': _now, 'status': 'pending',
    });
  }

  Future<int> addProduct({required String name, required int sellingPricePaise,
    int purchasePricePaise = 0, int openingStock = 0,
    int lowStockThreshold = 5, String sku = '', String unit = 'pcs'}) async {
    if (name.trim().isEmpty || sellingPricePaise < 0 ||
        purchasePricePaise < 0 || openingStock < 0 || lowStockThreshold < 0) {
      throw ArgumentError('Invalid product details.');
    }
    final db = await _db;
    return db.transaction((t) async {
      final now = _now, mutation = _ids.v4();
      final values = <String, Object?>{
        'name': name.trim(), 'sku': sku.trim(), 'unit': unit,
        'purchase_price_paise': purchasePricePaise,
        'selling_price_paise': sellingPricePaise, 'stock_quantity': openingStock,
        'low_stock_threshold': lowStockThreshold, 'created_at': now,
        'updated_at': now, 'mutation_id': mutation,
      };
      final id = await t.insert('products', values);
      if (openingStock > 0) {
        await t.insert('stock_movements', {
          'product_id': id, 'movement_type': 'opening',
          'quantity_delta': openingStock, 'note': 'Opening stock',
          'mutation_id': _ids.v4(), 'created_at': now,
        });
      }
      await _audit(t, 'product', id, 'created', null, values);
      await _enqueue(t, mutation, 'product', id, 'create', {'id': id, ...values});
      return id;
    });
  }

  Future<void> adjustStock({required int productId, required int delta,
    required String note}) async {
    if (delta == 0) throw ArgumentError('Stock change cannot be zero.');
    final db = await _db;
    await db.transaction((t) async {
      final rows = await t.query('products', where: 'id=? AND is_active=1', whereArgs: [productId]);
      if (rows.isEmpty) throw StateError('Product not found.');
      final before = rows.first, next = (before['stock_quantity'] as int) + delta;
      if (next < 0) throw StateError('Stock cannot become negative.');
      final now = _now, mutation = _ids.v4();
      await t.update('products', {'stock_quantity': next, 'updated_at': now}, where: 'id=?', whereArgs: [productId]);
      await t.insert('stock_movements', {
        'product_id': productId, 'movement_type': delta > 0 ? 'purchase' : 'adjustment',
        'quantity_delta': delta, 'note': note.trim(),
        'mutation_id': mutation, 'created_at': now,
      });
      final after = {...before, 'stock_quantity': next, 'updated_at': now};
      await _audit(t, 'product', productId, 'stock_adjusted', before, after);
      await _enqueue(t, mutation, 'stock_movement', productId, 'create', {
        'product_id': productId, 'quantity_delta': delta, 'note': note.trim(), 'created_at': now,
      });
    });
  }

  /// Atomic checkout: validates all stock before writing, then records bill,
  /// items, stock movements, customer balance and sync outbox as one transaction.
  Future<int> createSale({required List<Map<String, int>> items,
    int? customerId, int paidPaise = 0, int discountPaise = 0, String note = ''}) async {
    if (items.isEmpty || paidPaise < 0 || discountPaise < 0) throw ArgumentError('Invalid bill.');
    final db = await _db;
    return db.transaction((t) async {
      final now = _now;
      var subtotal = 0;
      final lines = <Map<String, Object?>>[];
      for (final item in items) {
        final productId = item['product_id']!, quantity = item['quantity']!;
        if (quantity <= 0) throw ArgumentError('Quantity must be positive.');
        final rows = await t.query('products', where: 'id=? AND is_active=1', whereArgs: [productId]);
        if (rows.isEmpty) throw StateError('Product unavailable.');
        final product = rows.first;
        if ((product['stock_quantity'] as int) < quantity) {
          throw StateError('Insufficient stock: ' + (product['name'] as String));
        }
        final price = product['selling_price_paise'] as int, lineTotal = price * quantity;
        subtotal += lineTotal;
        lines.add({'product': product, 'product_id': productId, 'quantity': quantity,
          'price': price, 'line_total': lineTotal});
      }
      final total = subtotal - discountPaise;
      if (total < 0 || paidPaise > total) throw ArgumentError('Invalid discount/payment.');
      if (customerId == null && paidPaise != total) throw StateError('Customer required for unpaid bill.');
      if (customerId != null && (await t.query('customers', where: 'id=?', whereArgs: [customerId])).isEmpty) {
        throw StateError('Customer not found.');
      }
      final saleMutation = _ids.v4();
      final saleId = await t.insert('sales', {
        'customer_id': customerId, 'subtotal_paise': subtotal,
        'discount_paise': discountPaise, 'total_paise': total,
        'paid_paise': paidPaise,
        'payment_status': paidPaise == total ? 'paid' : (paidPaise == 0 ? 'credit' : 'partial'),
        'note': note.trim(), 'mutation_id': saleMutation, 'created_at': now,
      });
      for (final line in lines) {
        final product = line['product'] as Map<String, Object?>;
        final pid = line['product_id'] as int, qty = line['quantity'] as int;
        await t.insert('sale_items', {
          'sale_id': saleId, 'product_id': pid, 'product_name': product['name'],
          'quantity': qty, 'unit_price_paise': line['price'],
          'line_total_paise': line['line_total'],
        });
        final newStock = (product['stock_quantity'] as int) - qty;
        await t.update('products', {'stock_quantity': newStock, 'updated_at': now}, where: 'id=?', whereArgs: [pid]);
        final stockMutation = _ids.v4();
        await t.insert('stock_movements', {
          'product_id': pid, 'movement_type': 'sale', 'quantity_delta': -qty,
          'reference_type': 'sale', 'reference_id': saleId,
          'note': 'Sale #' + saleId.toString(),
          'mutation_id': stockMutation, 'created_at': now,
        });
        await _enqueue(t, stockMutation, 'stock_movement', pid, 'create', {
          'product_id': pid, 'quantity_delta': -qty, 'reference_type': 'sale',
          'reference_id': saleId, 'created_at': now,
        });
        await _audit(t, 'product', pid, 'stock_sold', product,
          {...product, 'stock_quantity': newStock});
      }
      if (customerId != null) {
        final due = total - paidPaise;
        if (due > 0) {
          final mutation = _ids.v4();
          final ledgerId = await t.insert('ledger_entries', {
            'customer_id': customerId, 'type': 'credit', 'amount_paise': due,
            'note': 'Credit from sale #' + saleId.toString(),
            'created_at': now, 'updated_at': now, 'mutation_id': mutation,
          });
          await _enqueue(t, mutation, 'ledger_entry', ledgerId, 'create', {
            'customer_id': customerId, 'type': 'credit', 'amount_paise': due,
            'note': 'Credit from sale #' + saleId.toString(), 'created_at': now,
          });
        }
        if (paidPaise > 0) {
          final mutation = _ids.v4();
          final paymentId = await t.insert('payments', {
            'customer_id': customerId, 'sale_id': saleId, 'amount_paise': paidPaise,
            'method': 'cash', 'note': 'Paid at billing',
            'mutation_id': mutation, 'created_at': now,
          });
          final ledgerId = await t.insert('ledger_entries', {
            'customer_id': customerId, 'type': 'payment', 'amount_paise': paidPaise,
            'note': 'Payment for sale #' + saleId.toString(),
            'created_at': now, 'updated_at': now, 'mutation_id': mutation,
          });
          await _enqueue(t, mutation, 'payment', paymentId, 'create', {
            'customer_id': customerId, 'sale_id': saleId, 'amount_paise': paidPaise,
            'method': 'cash', 'created_at': now,
          });
        }
      }
      final payload = {'customer_id': customerId, 'subtotal_paise': subtotal,
        'discount_paise': discountPaise, 'total_paise': total, 'paid_paise': paidPaise,
        'created_at': now, 'items': lines.map((e) => {
          'product_id': e['product_id'], 'quantity': e['quantity'],
          'unit_price_paise': e['price'], 'line_total_paise': e['line_total'],
        }).toList()};
      await _audit(t, 'sale', saleId, 'created', null, payload);
      await _enqueue(t, saleMutation, 'sale', saleId, 'create', {'id': saleId, ...payload});
      return saleId;
    });
  }

  Future<void> recordPayment({required int customerId, required int amountPaise,
    String method = 'cash', String note = ''}) async {
    if (amountPaise <= 0) throw ArgumentError('Payment must be positive.');
    final db = await _db;
    await db.transaction((t) async {
      if ((await t.query('customers', where: 'id=?', whereArgs: [customerId])).isEmpty) {
        throw StateError('Customer not found.');
      }
      final now = _now, mutation = _ids.v4();
      final paymentId = await t.insert('payments', {
        'customer_id': customerId, 'amount_paise': amountPaise, 'method': method,
        'note': note.trim(), 'mutation_id': mutation, 'created_at': now,
      });
      final ledgerId = await t.insert('ledger_entries', {
        'customer_id': customerId, 'type': 'payment', 'amount_paise': amountPaise,
        'note': note.trim().isEmpty ? 'Payment received' : note.trim(),
        'created_at': now, 'updated_at': now, 'mutation_id': mutation,
      });
      await _audit(t, 'payment', paymentId, 'received', null, {
        'customer_id': customerId, 'amount_paise': amountPaise, 'method': method,
      });
      await _enqueue(t, mutation, 'payment', ledgerId, 'create', {
        'customer_id': customerId, 'amount_paise': amountPaise, 'method': method,
        'note': note.trim(), 'created_at': now,
      });
    });
  }

  Future<List<Map<String, Object?>>> lowStockProducts() async {
    final db = await _db;
    return db.rawQuery('SELECT * FROM products WHERE is_active=1 AND stock_quantity<=low_stock_threshold ORDER BY stock_quantity');
  }

  Future<Map<String, int>> summary(DateTime from, DateTime to) async {
    final db = await _db, a = from.toUtc().toIso8601String(), b = to.toUtc().toIso8601String();
    Future<int> sum(String sql) async => Sqflite.firstIntValue(await db.rawQuery(sql, [a,b])) ?? 0;
    return {
      'sales_paise': await sum('SELECT COALESCE(SUM(total_paise),0) FROM sales WHERE created_at>=? AND created_at<?'),
      'cash_received_paise': await sum('SELECT COALESCE(SUM(amount_paise),0) FROM payments WHERE created_at>=? AND created_at<?'),
      'credit_given_paise': await sum("SELECT COALESCE(SUM(amount_paise),0) FROM ledger_entries WHERE type='credit' AND created_at>=? AND created_at<?"),
    };
  }

  Future<String> reminderDraft(int customerId) async {
    final db = await _db;
    final rows = await db.rawQuery('''
      SELECT c.name, COALESCE(SUM(CASE WHEN l.type='credit' THEN l.amount_paise ELSE -l.amount_paise END),0) AS balance
      FROM customers c LEFT JOIN ledger_entries l ON l.customer_id=c.id
      WHERE c.id=? GROUP BY c.id
    ''', [customerId]);
    if (rows.isEmpty) throw StateError('Customer not found.');
    final row = rows.first, balance = row['balance'] as int;
    if (balance <= 0) throw StateError('No outstanding balance.');
    final draft = 'Hello ' + (row['name'] as String) + ', ₹' +
      (balance / 100).toStringAsFixed(2) +
      ' is pending in your account. Please pay when convenient. Thank you!';
    await db.insert('reminders', {'customer_id': customerId,
      'draft_text': draft, 'status': 'draft', 'created_at': _now});
    return draft;
  }

  Future<int> pendingSyncCount() async {
    final db = await _db;
    return Sqflite.firstIntValue(await db.rawQuery("SELECT COUNT(*) FROM sync_queue WHERE status='pending'")) ?? 0;
  }

  Future<int> addCustomer({required String name, String phone = ''}) async {
    if (name.trim().isEmpty) throw ArgumentError('Customer name is required.');
    final db = await _db;
    return db.transaction((t) async {
      final now = _now, mutation = _ids.v4();
      final values = {'name': name.trim(), 'phone': phone.trim(),
        'created_at': now, 'updated_at': now, 'sync_version': 1};
      final id = await t.insert('customers', values);
      await _audit(t, 'customer', id, 'created', null, values);
      await _enqueue(t, mutation, 'customer', id, 'create', {'id': id, ...values});
      return id;
    });
  }

  Future<int> addLedgerEntry({required int customerId, required String type,
    required int amountPaise, String note = ''}) async {
    if (!['credit','payment'].contains(type) || amountPaise <= 0) {
      throw ArgumentError('Invalid ledger entry.');
    }
    final db = await _db;
    return db.transaction((t) async {
      if ((await t.query('customers', where: 'id=?', whereArgs: [customerId])).isEmpty) {
        throw StateError('Customer not found.');
      }
      final now = _now, mutation = _ids.v4();
      final values = {'customer_id': customerId, 'type': type,
        'amount_paise': amountPaise, 'note': note.trim(),
        'created_at': now, 'updated_at': now, 'mutation_id': mutation};
      final id = await t.insert('ledger_entries', values);
      await _audit(t, 'ledger_entry', id, 'created', null, values);
      await _enqueue(t, mutation, 'ledger_entry', id, 'create', {'id': id, ...values});
      return id;
    });
  }
}
