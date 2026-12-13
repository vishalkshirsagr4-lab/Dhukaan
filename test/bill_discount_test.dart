import 'package:flutter_test/flutter_test.dart';

import 'package:dhukaan/data/bill_discount.dart';

void main() {
  test('fixed rupee discount is converted to paise', () {
    expect(
      BillDiscount.calculatePaise(
        subtotalPaise: 10000,
        value: 25.50,
        kind: BillDiscountKind.fixed,
      ),
      2550,
    );
  });

  test('percentage discount is calculated from the whole bill subtotal', () {
    expect(
      BillDiscount.calculatePaise(
        subtotalPaise: 10000,
        value: 12.5,
        kind: BillDiscountKind.percentage,
      ),
      1250,
    );
  });

  test('discounts above valid limits are rejected', () {
    expect(
      () => BillDiscount.calculatePaise(
        subtotalPaise: 10000,
        value: 100.1,
        kind: BillDiscountKind.percentage,
      ),
      throwsFormatException,
    );
    expect(
      () => BillDiscount.calculatePaise(
        subtotalPaise: 10000,
        value: 100.01,
        kind: BillDiscountKind.fixed,
      ),
      throwsFormatException,
    );
  });
}
