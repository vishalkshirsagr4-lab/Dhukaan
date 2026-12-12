import 'package:flutter_test/flutter_test.dart';
import 'package:dhukaan/data/merchant_repository.dart';

void main() {
  group('bill money calculations', () {
    test('rounds each bill line in paise before summing', () {
      const lines = [
        BillLine(productId: 1, quantity: 0.5),
        BillLine(productId: 1, quantity: 0.5),
      ];

      // Each 0.5-paise line rounds to 1 paise. Combining the quantities first
      // would incorrectly round the whole bill to only 1 paise.
      expect(
        calculateBillSubtotalPaise(lines, const {1: 1}),
        2,
      );
    });

    test('matches the sum shown for different products', () {
      const lines = [
        BillLine(productId: 1, quantity: 1.25),
        BillLine(productId: 2, quantity: 2),
      ];

      expect(
        calculateBillSubtotalPaise(lines, const {1: 99, 2: 250}),
        624,
      );
    });

    test('rejects invalid quantities and missing product prices', () {
      expect(
        () => calculateBillLineTotalPaise(
          unitPricePaise: 100,
          quantity: double.nan,
        ),
        throwsArgumentError,
      );
      expect(
        () => calculateBillSubtotalPaise(
          const [BillLine(productId: 9, quantity: 1)],
          const {},
        ),
        throwsStateError,
      );
    });
  });
}
