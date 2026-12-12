import 'package:flutter_test/flutter_test.dart';
import 'package:dhukaan/data/khata_calculations.dart';

void main() {
  group('Khata amount parsing', () {
    test('converts rupees to exact paise without floating point', () {
      expect(parseRupeesToPaise('125'), 12500);
      expect(parseRupeesToPaise('125.5'), 12550);
      expect(parseRupeesToPaise('125.05'), 12505);
      expect(parseRupeesToPaise('0.01'), 1);
    });

    test('rejects invalid or over-precise rupee values', () {
      expect(parseRupeesToPaise(''), isNull);
      expect(parseRupeesToPaise('-10'), isNull);
      expect(parseRupeesToPaise('10.999'), isNull);
      expect(parseRupeesToPaise('abc'), isNull);
    });
  });

  group('Khata balance', () {
    test('credits increase and payments reduce customer balance', () {
      final entries = [
        {'type': 'credit', 'amount_paise': 12500},
        {'type': 'payment', 'amount_paise': 5000},
        {'type': 'credit', 'amount_paise': 2500},
      ];
      expect(calculateKhataBalancePaise(entries), 10000);
    });

    test('advance payment is represented as a negative balance', () {
      final entries = [
        {'type': 'credit', 'amount_paise': 5000},
        {'type': 'payment', 'amount_paise': 7000},
      ];
      expect(calculateKhataBalancePaise(entries), -2000);
    });

    test('rejects malformed ledger entries', () {
      expect(
        () => calculateKhataBalancePaise([
          {'type': 'refund', 'amount_paise': 100},
        ]),
        throwsFormatException,
      );
    });
  });
}
