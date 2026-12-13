import 'package:flutter_test/flutter_test.dart';
import 'package:dhukaan/data/payment_link.dart';

void main() {
  test('creates an encoded INR UPI payment URI', () {
    final link = PaymentLink.create(
      upiId: 'shop.name@bank',
      payeeName: 'My Shop & Store',
      amountPaise: 123450,
    );

    expect(link.scheme, 'upi');
    expect(link.host, 'pay');
    expect(link.queryParameters, {
      'pa': 'shop.name@bank',
      'pn': 'My Shop & Store',
      'am': '1234.50',
      'cu': 'INR',
    });
  });

  test('rejects invalid handles and non-positive amounts', () {
    expect(PaymentLink.isValidUpiId('not-a-upi-id'), isFalse);
    expect(
      () => PaymentLink.create(
        upiId: 'shop@bank',
        payeeName: 'Shop',
        amountPaise: 0,
      ),
      throwsArgumentError,
    );
  });
}
