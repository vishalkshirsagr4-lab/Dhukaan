enum BillDiscountKind { fixed, percentage }

class BillDiscount {
  static int calculatePaise({
    required int subtotalPaise,
    required double value,
    required BillDiscountKind kind,
  }) {
    if (subtotalPaise < 0 || !value.isFinite || value < 0) {
      throw const FormatException('Enter a valid non-negative discount.');
    }

    if (kind == BillDiscountKind.fixed && value > subtotalPaise / 100) {
      throw const FormatException('Discount cannot exceed the bill subtotal.');
    }

    final discountPaise = switch (kind) {
      BillDiscountKind.fixed => (value * 100).round(),
      BillDiscountKind.percentage when value <= 100 =>
        (subtotalPaise * value / 100).round(),
      BillDiscountKind.percentage =>
        throw const FormatException('Percentage discount cannot exceed 100%.'),
    };
    if (discountPaise > subtotalPaise) {
      throw const FormatException('Discount cannot exceed the bill subtotal.');
    }
    return discountPaise;
  }
}
