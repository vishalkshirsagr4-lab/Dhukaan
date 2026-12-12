/// Parse a rupee amount without floating-point arithmetic.
/// Accepts whole rupees or up to two decimal places (for example 125, 125.5,
/// or 125.50) and returns the exact integer paise value.
int? parseRupeesToPaise(String input) {
  final value = input.trim();
  if (!RegExp(r'^\d+(?:\.\d{1,2})?).hasMatch(value)) return null;
  final parts = value.split('.');
  final rupees = int.tryParse(parts[0]);
  if (rupees == null) return null;
  final fraction = parts.length == 1
      ? 0
      : int.parse(parts[1].padRight(2, '0'));
  return rupees * 100 + fraction;
}

/// Credit increases the amount owed; payment decreases it.
/// Negative balances are allowed to represent customer advances.
int calculateKhataBalancePaise(Iterable<Map<String, Object?>> entries) {
  var balance = 0;
  for (final entry in entries) {
    final amount = entry['amount_paise'];
    final type = entry['type'];
    if (amount is! int || amount <= 0 ||
        (type != 'credit' && type != 'payment')) {
      throw FormatException('Invalid Khata entry.');
    }
    balance += type == 'credit' ? amount : -amount;
  }
  return balance;
}
).hasMatch(value)) return null;
  final parts = value.split('.');
  final rupees = int.tryParse(parts[0]);
  if (rupees == null) return null;
  final fraction = parts.length == 1
      ? 0
      : int.parse(parts[1].padRight(2, '0'));
  return rupees * 100 + fraction;
}

/// Credit increases the amount owed; payment decreases it.
/// Negative balances are allowed to represent customer advances.
int calculateKhataBalancePaise(Iterable<Map<String, Object?>> entries) {
  var balance = 0;
  for (final entry in entries) {
    final amount = entry['amount_paise'];
    final type = entry['type'];
    if (amount is! int || amount <= 0 ||
        (type != 'credit' && type != 'payment')) {
      throw FormatException('Invalid Khata entry.');
    }
    balance += type == 'credit' ? amount : -amount;
  }
  return balance;
}
