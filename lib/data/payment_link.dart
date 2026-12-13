class PaymentLink {
  static final _upiIdPattern =
      RegExp(r'^[A-Za-z0-9._-]{2,256}@[A-Za-z0-9.-]{2,64}$');

  static bool isValidUpiId(String value) =>
      _upiIdPattern.hasMatch(value.trim());

  static Uri create({
    required String upiId,
    required String payeeName,
    required int amountPaise,
  }) {
    final normalizedId = upiId.trim();
    if (!isValidUpiId(normalizedId)) {
      throw ArgumentError.value(upiId, 'upiId', 'Enter a valid UPI ID.');
    }
    if (amountPaise <= 0) {
      throw ArgumentError.value(amountPaise, 'amountPaise', 'Amount must be positive.');
    }
    final name = payeeName.trim();
    if (name.isEmpty) {
      throw ArgumentError.value(payeeName, 'payeeName', 'Payee name is required.');
    }
    return Uri(
      scheme: 'upi',
      host: 'pay',
      queryParameters: {
        'pa': normalizedId,
        'pn': name,
        'am': (amountPaise / 100).toStringAsFixed(2),
        'cu': 'INR',
      },
    );
  }
}
