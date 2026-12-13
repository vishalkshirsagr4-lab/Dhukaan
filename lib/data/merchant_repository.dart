import 'package:sqflite/sqflite.dart';
import 'local_database.dart';

class BillLine {
  const BillLine({required this.productId, required this.quantity});
  final int productId;
  final double quantity;
}

/// Transaction-safe local operations used by inventory and billing screens.
/// No network call is required for any method in this repository.
class MerchantRepository {
  MerchantRepository._();
  static final MerchantRepository instance = MerchantRepository._();
  final _local = LocalDatabase.instance;
  String _operationId() => _local.newOperationId();

  Future<void> deleteCustomer(int customerId) async {
    if (customerId <= 0) throw ArgumentError.value(customerId, 'customerId');
    final db = await _local.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final customers = await txn.query(
        'customers',
        where: 'id=?',
        whereArgs: [customerId],
        limit: 1,
      );
      if (customers.isEmpty) throw StateError('Customer no longer exists.');

      final ledgerCount = Sqflite.firstIntValue(await txn.rawQuery(
            'SELECT COUNT(*) FROM ledger_entries WHERE customer_id=?',
            [customerId],
          )) ??
          0;
      final billCount = Sqflite.firstIntValue(await txn.rawQuery(
            'SELECT COUNT(*) FROM bills WHERE customer_id=?',
            [customerId],
          )) ??
          0;
      if (ledgerCount > 0 || billCount > 0) {
        throw StateError(
          'This customer has khata entries or bills and cannot be deleted without removing financial history.',
        );
      }

      final customer = customers.single;
      await _local.audit(
        txn,
        entityType: 'customer',
        entityId: customerId,
        action: 'deleted',
        details: 'Customer deleted',
        before: {'name': customer['name']},
        createdAt: now,
      );
      await txn.delete(
        'customers',
        where: 'id=?',
        whereArgs: [customerId],
      );
      await _local.enqueue(
        txn,
        operationId: _operationId(),
        entityType: 'customer',
        entityId: '$customerId',
        operation: 'delete',
        payload: {'id': customerId},
        createdAt: now,
      );
    });
  }

  Future<int> addLedgerEntry({
    required int customerId,
    required String type,
    required int amountPaise,
    String note = '',
  }) async {
    if (customerId <= 0 ||
        (type != 'credit' && type != 'payment') ||
        amountPaise <= 0) {
      throw ArgumentError('Enter a customer, entry type and positive amount.');
    }
    final db = await _local.database;
    final now = DateTime.now().toUtc().toIso8601String();
    return db.transaction((txn) async {
      final customer = await txn.query(
        'customers',
        columns: ['id'],
        where: 'id=?',
        whereArgs: [customerId],
        limit: 1,
      );
      if (customer.isEmpty) throw StateError('Customer not found.');

      final id = await txn.insert('ledger_entries', {
        'customer_id': customerId,
        'type': type,
        'amount_paise': amountPaise,
        'note': note.trim(),
        'created_at': now,
      });
      final payload = {
        'id': id,
        'customer_id': customerId,
        'type': type,
        'amount_paise': amountPaise,
        'note': note.trim(),
        'created_at': now,
      };
      await _local.audit(
        txn,
        entityType: 'ledger_entry',
        entityId: id,
        action: 'created',
        details: '$type:$amountPaise',
        after: payload,
        createdAt: now,
      );
      await _local.enqueue(
        txn,
        operationId: _operationId(),
        entityType: 'ledger_entry',
        entityId: '$id',
        operation: 'create',
        payload: payload,
        createdAt: now,
      );
      return id;
    });
  }

  Future<int> addProduct({
    required String name,
    required String sku,
    required String unit,
    required int pricePaise,
    required double openingStock,
    required double lowStockThreshold,
  }) async {
    if (name.trim().isEmpty ||
        pricePaise < 0 ||
        openingStock < 0 ||
        lowStockThreshold < 0) {
      throw ArgumentError('Enter valid product details.');
    }
    final db = await _local.database;
    final now = DateTime.now().toUtc().toIso8601String();
    return db.transaction((txn) async {
      final id = await txn.insert('products', {
        'name': name.trim(),
        'sku': sku.trim(),
        'unit': unit,
        'price_paise': pricePaise,
        'stock_qty': openingStock,
        'low_stock_threshold': lowStockThreshold,
        'updated_at': now,
      });
      await _local.audit(txn,
          entityType: 'product',
          entityId: id,
          action: 'created',
          details: 'Product created',
          after: {
            'name': name.trim(),
            'sku': sku.trim(),
            'price_paise': pricePaise,
            'stock_qty': openingStock
          },
          createdAt: now);
      await _local.enqueue(txn,
          operationId: _operationId(),
          entityType: 'product',
          entityId: '$id',
          operation: 'create',
          payload: {
            'id': id,
            'name': name.trim(),
            'sku': sku.trim(),
            'unit': unit,
            'price_paise': pricePaise,
            'stock_qty': openingStock,
            'low_stock_threshold': lowStockThreshold
          },
          createdAt: now);
      if (openingStock > 0) {
        await txn.insert('stock_movements', {
          'product_id': id,
          'change_qty': openingStock,
          'reason': 'opening_stock',
          'before_qty': 0,
          'after_qty': openingStock,
          'created_at': now,
        });
      }
      return id;
    });
  }

  Future<void> adjustStock({
    required int productId,
    required double change,
    required String reason,
  }) async {
    if (change == 0 || reason.trim().isEmpty) {
      throw ArgumentError('Enter a stock change and reason.');
    }
    final db = await _local.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      final rows = await txn.query('products',
          where: 'id=?', whereArgs: [productId], limit: 1);
      if (rows.isEmpty) throw StateError('Product not found.');
      final before = (rows.first['stock_qty'] as num).toDouble();
      final after = before + change;
      if (after < 0) throw StateError('Stock cannot become negative.');
      await txn.update('products', {'stock_qty': after, 'updated_at': now},
          where: 'id=?', whereArgs: [productId]);
      final movementId = await txn.insert('stock_movements', {
        'product_id': productId,
        'change_qty': change,
        'reason': reason.trim(),
        'before_qty': before,
        'after_qty': after,
        'created_at': now,
      });
      await _local.audit(txn,
          entityType: 'stock',
          entityId: movementId,
          action: 'adjusted',
          details: reason.trim(),
          before: {'stock_qty': before},
          after: {'stock_qty': after},
          createdAt: now);
      await _local.enqueue(txn,
          operationId: _operationId(),
          entityType: 'stock',
          entityId: '$productId',
          operation: 'adjust',
          payload: {
            'product_id': productId,
            'change_qty': change,
            'reason': reason.trim(),
            'before_qty': before,
            'after_qty': after
          },
          createdAt: now);
    });
  }

  Future<int> createBill({
    required List<BillLine> lines,
    int? customerId,
    int discountPaise = 0,
    required int paidPaise,
    String note = '',
  }) async {
    if (lines.isEmpty || discountPaise < 0 || paidPaise < 0) {
      throw ArgumentError('Add bill items and a valid payment amount.');
    }
    final db = await _local.database;
    final now = DateTime.now().toUtc().toIso8601String();
    final uid = _operationId();
    return db.transaction((txn) async {
      // Aggregate repeated product lines before stock validation. This prevents
      // two individually-valid lines from overselling the same stock.
      final quantities = <int, double>{};
      for (final line in lines) {
        if (!line.quantity.isFinite || line.quantity <= 0) {
          throw ArgumentError('Quantity must be a positive finite number.');
        }
        quantities.update(line.productId, (value) => value + line.quantity,
            ifAbsent: () => line.quantity);
      }
      var subtotal = 0;
      final resolved = <Map<String, Object?>>[];
      for (final entry in quantities.entries) {
        final rows = await txn.query('products',
            where: 'id=? AND is_active=1', whereArgs: [entry.key], limit: 1);
        if (rows.isEmpty)
          throw StateError('A selected product is unavailable.');
        final product = rows.first;
        final stock = (product['stock_qty'] as num).toDouble();
        final quantity = entry.value;
        if (stock < quantity) {
          throw StateError('Insufficient stock for ${product['name']}.');
        }
        final price = product['price_paise'] as int;
        final lineTotal = (price * quantity).round();
        subtotal += lineTotal;
        resolved.add({
          'product': product,
          'quantity': quantity,
          'price': price,
          'line_total': lineTotal,
          'before': stock,
          'after': stock - quantity
        });
      }
      if (discountPaise > subtotal) {
        throw ArgumentError('Discount cannot exceed the bill subtotal.');
      }
      final total = subtotal - discountPaise;
      if (paidPaise > total) {
        throw ArgumentError('Payment cannot exceed the discounted bill total.');
      }
      final billId = await txn.insert('bills', {
        'bill_uid': uid,
        'customer_id': customerId,
        'subtotal_paise': subtotal,
        'discount_paise': discountPaise,
        'paid_paise': paidPaise,
        'note': note.trim(),
        'created_at': now,
      });
      for (final item in resolved) {
        final product = item['product'] as Map<String, Object?>;
        final productId = product['id'] as int;
        final qty = item['quantity'] as double;
        final before = item['before'] as double;
        final after = item['after'] as double;
        await txn.insert('bill_items', {
          'bill_id': billId,
          'product_id': productId,
          'product_name': product['name'],
          'quantity': qty,
          'unit_price_paise': item['price'],
          'line_total_paise': item['line_total'],
        });
        await txn.update('products', {'stock_qty': after, 'updated_at': now},
            where: 'id=?', whereArgs: [productId]);
        final movementId = await txn.insert('stock_movements', {
          'product_id': productId,
          'change_qty': -qty,
          'reason': 'sale',
          'reference_id': uid,
          'before_qty': before,
          'after_qty': after,
          'created_at': now,
        });
        await _local.audit(txn,
            entityType: 'stock',
            entityId: movementId,
            action: 'sale_deduction',
            details: 'Stock deducted for bill $uid',
            before: {'stock_qty': before},
            after: {'stock_qty': after},
            createdAt: now);
      }
      if (customerId != null && total > paidPaise) {
        final credit = total - paidPaise;
        final ledgerId = await txn.insert('ledger_entries', {
          'customer_id': customerId,
          'type': 'credit',
          'amount_paise': credit,
          'note': 'Bill $uid',
          'created_at': now,
        });
        await _local.audit(txn,
            entityType: 'ledger_entry',
            entityId: ledgerId,
            action: 'created',
            details: 'Credit from bill $uid',
            after: {'customer_id': customerId, 'amount_paise': credit},
            createdAt: now);
      }
      await _local.audit(txn,
          entityType: 'bill',
          entityId: billId,
          action: 'created',
          details: 'Bill $uid',
          after: {
            'bill_uid': uid,
            'subtotal_paise': subtotal,
            'discount_paise': discountPaise,
            'total_paise': total,
            'paid_paise': paidPaise,
            'customer_id': customerId
          },
          createdAt: now);
      await _local.enqueue(txn,
          operationId: uid,
          entityType: 'bill',
          entityId: '$billId',
          operation: 'create',
          payload: {
            'bill_uid': uid,
            'customer_id': customerId,
            'subtotal_paise': subtotal,
            'discount_paise': discountPaise,
            'total_paise': total,
            'paid_paise': paidPaise,
            'note': note.trim(),
            'items': resolved.map((item) {
              final product = item['product'] as Map<String, Object?>;
              return {
                'product_id': product['id'],
                'quantity': item['quantity'],
                'unit_price_paise': item['price']
              };
            }).toList()
          },
          createdAt: now);
      return billId;
    });
  }

  Future<List<Map<String, Object?>>> lowStockProducts() async {
    final db = await _local.database;
    return db.rawQuery('''SELECT * FROM products
      WHERE is_active=1 AND stock_qty <= low_stock_threshold
      ORDER BY stock_qty ASC, name COLLATE NOCASE''');
  }

  Future<Map<String, int>> dailySummary(DateTime day) async {
    final db = await _local.database;
    // Timestamps are stored in UTC; convert local midnight boundaries to UTC.
    final start =
        DateTime(day.year, day.month, day.day).toUtc().toIso8601String();
    final end =
        DateTime(day.year, day.month, day.day + 1).toUtc().toIso8601String();
    final bills = await db.rawQuery('''SELECT
      COALESCE(SUM(subtotal_paise-discount_paise),0) AS sales,
      COALESCE(SUM(paid_paise),0) AS cash
      FROM bills WHERE created_at >= ? AND created_at < ?''', [start, end]);
    final ledger = await db.rawQuery('''SELECT
      COALESCE(SUM(CASE WHEN type='credit' THEN amount_paise ELSE 0 END),0) AS credit,
      COALESCE(SUM(CASE WHEN type='payment' THEN amount_paise ELSE 0 END),0) AS payments
      FROM ledger_entries WHERE created_at >= ? AND created_at < ?''',
        [start, end]);
    return {
      'sales': (bills.first['sales'] as num).toInt(),
      'cash': (bills.first['cash'] as num).toInt() +
          (ledger.first['payments'] as num).toInt(),
      'credit': (ledger.first['credit'] as num).toInt()
    };
  }

  Future<Map<String, int>> monthlySummary(DateTime month) async {
    final db = await _local.database;
    final start = DateTime(month.year, month.month).toUtc().toIso8601String();
    final end = DateTime(month.year, month.month + 1).toUtc().toIso8601String();
    final rows = await db.rawQuery(
        '''SELECT COALESCE(SUM(subtotal_paise-discount_paise),0) AS sales, COALESCE(SUM(paid_paise),0) AS cash FROM bills WHERE created_at >= ? AND created_at < ?''',
        [start, end]);
    final ledger = await db.rawQuery('''SELECT
      COALESCE(SUM(CASE WHEN type='credit' THEN amount_paise ELSE 0 END),0) AS credit,
      COALESCE(SUM(CASE WHEN type='payment' THEN amount_paise ELSE 0 END),0) AS payments
      FROM ledger_entries WHERE created_at >= ? AND created_at < ?''',
        [start, end]);
    return {
      'sales': (rows.first['sales'] as num).toInt(),
      'cash': (rows.first['cash'] as num).toInt() +
          (ledger.first['payments'] as num).toInt(),
      'credit': (ledger.first['credit'] as num).toInt()
    };
  }

  Future<List<Map<String, Object?>>> pendingSync() async {
    final db = await _local.database;
    return db.query('sync_queue',
        where: "status='pending'", orderBy: 'created_at ASC');
  }

  Future<String> paymentReminderDraft(int customerId) async {
    final db = await _local.database;
    final customers = await db.query('customers',
        where: 'id=?', whereArgs: [customerId], limit: 1);
    if (customers.isEmpty) throw StateError('Customer not found.');
    final balance = Sqflite.firstIntValue(await db.rawQuery('''
      SELECT COALESCE(SUM(CASE WHEN type='credit' THEN amount_paise
      ELSE -amount_paise END),0) FROM ledger_entries WHERE customer_id=?''',
            [customerId])) ??
        0;
    final name = customers.first['name'];
    return 'Hello $name, your outstanding balance is ₹${(balance / 100).toStringAsFixed(2)}. Please pay when convenient. Thank you.';
  }
}
