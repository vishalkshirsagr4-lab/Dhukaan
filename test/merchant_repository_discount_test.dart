import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:dhukaan/data/local_database.dart';
import 'package:dhukaan/data/merchant_repository.dart';

void main() {
  late Database database;
  late int customerId;
  late int productId;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    database = await LocalDatabase.instance.database;
    await database.delete('bill_items');
    await database.delete('stock_movements');
    await database.delete('ledger_entries');
    await database.delete('bills');
    await database.delete('products');
    await database.delete('customers');
    await database.delete('audit_log');
    await database.delete('sync_queue');
    final now = DateTime.now().toUtc().toIso8601String();
    customerId = await database.insert('customers', {
      'name': 'Test customer',
      'phone': '',
      'created_at': now,
    });
    productId = await database.insert('products', {
      'name': 'Test product',
      'price_paise': 1000,
      'stock_qty': 10.0,
      'updated_at': now,
    });
  });

  test('discount reduces bill total and resulting customer credit', () async {
    await MerchantRepository.instance.createBill(
      lines: [BillLine(productId: productId, quantity: 2)],
      customerId: customerId,
      discountPaise: 200,
      paidPaise: 500,
    );

    final bill = (await database.query('bills')).single;
    final ledger = (await database.query('ledger_entries')).single;
    final product = (await database.query(
      'products',
      where: 'id=?',
      whereArgs: [productId],
    ))
        .single;

    expect(bill['subtotal_paise'], 2000);
    expect(bill['discount_paise'], 200);
    expect(bill['paid_paise'], 500);
    expect(ledger['amount_paise'], 1300);
    expect(product['stock_qty'], 8.0);
  });

  test('discount above subtotal rolls back the bill and stock change', () async {
    await expectLater(
      MerchantRepository.instance.createBill(
        lines: [BillLine(productId: productId, quantity: 2)],
        discountPaise: 2001,
        paidPaise: 0,
      ),
      throwsArgumentError,
    );

    expect(await database.query('bills'), isEmpty);
    expect(await database.query('stock_movements'), isEmpty);
    final product = (await database.query(
      'products',
      where: 'id=?',
      whereArgs: [productId],
    ))
        .single;
    expect(product['stock_qty'], 10.0);
  });
}
