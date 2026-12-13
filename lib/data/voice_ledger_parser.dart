enum VoiceLedgerEntryType { credit, payment }

class ParsedVoiceLedgerEntry {
  const ParsedVoiceLedgerEntry({
    required this.customerId,
    required this.customerName,
    required this.amountPaise,
    required this.type,
  });

  final int customerId;
  final String customerName;
  final int amountPaise;
  final VoiceLedgerEntryType type;
}

class VoiceLedgerParser {
  static final _amountPattern = RegExp(r'\d+(?:,\d{3})*(?:\.\d{1,2})?');
  static const _creditPhrases = [
    'credit',
    'add',
    'added',
    'add to',
    'increase',
    'due',
    'owed',
    'owes',
    'udhaar',
    'उधार',
    'बाकी',
    'जोड़',
    'जोड़ो',
    'जोड़ें',
    'बढ़ाओ',
    'खाते में जोड़ो',
    'ಸಾಲ',
    'ಬಾಕಿ',
    'ಸೇರಿಸು',
    'ಸೇರಿಸಿ',
    'ಹೆಚ್ಚಿಸಿ',
    'ಹೆಚ್ಚಿಸು',
    'ಖಾತೆಗೆ ಸೇರಿಸಿ',
  ];
  static const _paymentPhrases = [
    'paid',
    'pay',
    'payment',
    'received',
    'receive',
    'gave',
    'returned',
    'settle',
    'settled',
    'collected',
    'भुगतान',
    'चुकाया',
    'चुकाई',
    'दिया',
    'दिए',
    'जमा किया',
    'मिला',
    'मिले',
    'प्राप्त',
    'ಕೊಟ್ಟ',
    'ಕೊಟ್ಟರು',
    'ನೀಡಿದ',
    'ಪಾವತಿ',
    'ಪಾವತಿಸಿದ',
    'ತೀರಿಸಿದ',
    'ಹಿಂತಿರುಗಿಸಿದ',
    'ಪಾವತಿಸಿ',
  ];

  static ParsedVoiceLedgerEntry? parse({
    required String transcript,
    required List<Map<String, Object?>> customers,
  }) {
    final asciiTranscript = _normalizeDigits(transcript);
    final amountMatches = _amountPattern.allMatches(asciiTranscript).toList();
    if (amountMatches.length != 1) return null;

    final rupees =
        double.tryParse(amountMatches.single.group(0)!.replaceAll(',', ''));
    if (rupees == null || !rupees.isFinite || rupees <= 0) return null;
    final paiseValue = rupees * 100;
    if (paiseValue > 9007199254740991) return null;
    final amountPaise = paiseValue.round();
    if (amountPaise <= 0) return null;

    final normalizedTranscript = _normalize(asciiTranscript);
    final isCredit = _containsAny(normalizedTranscript, _creditPhrases);
    final isPayment = _containsAny(normalizedTranscript, _paymentPhrases);
    if (isCredit == isPayment) return null;

    final matches = <({int id, String name, int length})>[];
    for (final customer in customers) {
      final id = customer['id'];
      final name = customer['name'];
      if (id is! int || id <= 0 || name is! String) continue;
      final normalizedName = _normalize(name);
      if (normalizedName.isEmpty) continue;
      if (' $normalizedTranscript '.contains(' $normalizedName ')) {
        matches.add((id: id, name: name, length: normalizedName.length));
      }
    }
    if (matches.isEmpty) return null;

    final longestName = matches.map((match) => match.length).reduce(
          (left, right) => left > right ? left : right,
        );
    final bestMatches =
        matches.where((match) => match.length == longestName).toList();
    if (bestMatches.length != 1) return null;

    return ParsedVoiceLedgerEntry(
      customerId: bestMatches.single.id,
      customerName: bestMatches.single.name,
      amountPaise: amountPaise,
      type:
          isCredit ? VoiceLedgerEntryType.credit : VoiceLedgerEntryType.payment,
    );
  }

  static bool _containsAny(String text, List<String> phrases) {
    final padded = ' $text ';
    return phrases.any((phrase) => padded.contains(' ${_normalize(phrase)} '));
  }

  static String _normalize(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'[,!?;:(){}\[\]/\\]'), ' ')
      .replaceAll(RegExp(r'''["'’]'''), ' ')
      .replaceAll('-', ' ')
      .replaceAll('.', ' ')
      .replaceAll('।', ' ')
      .replaceAll('₹', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static String _normalizeDigits(String value) => String.fromCharCodes(
        value.runes.map((rune) {
          if (rune >= 0x0966 && rune <= 0x096f) return rune - 0x0966 + 0x30;
          if (rune >= 0x0ce6 && rune <= 0x0cef) return rune - 0x0ce6 + 0x30;
          return rune;
        }),
      );
}
