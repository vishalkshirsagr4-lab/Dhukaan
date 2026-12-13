import 'package:dhukaan/data/voice_ledger_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final customers = <Map<String, Object?>>[
    {'id': 1, 'name': 'Ramesh'},
    {'id': 2, 'name': 'ರವಿ'},
    {'id': 3, 'name': 'रवि'},
  ];

  test('parses English credit and payment amounts', () {
    final credit = VoiceLedgerParser.parse(
      transcript: 'Add ₹1,000 to Ramesh',
      customers: customers,
    );
    expect(credit?.customerId, 1);
    expect(credit?.amountPaise, 100000);
    expect(credit?.type, VoiceLedgerEntryType.credit);

    final payment = VoiceLedgerParser.parse(
      transcript: 'Ramesh paid 125.50 rupees',
      customers: customers,
    );
    expect(payment?.amountPaise, 12550);
    expect(payment?.type, VoiceLedgerEntryType.payment);
  });

  test('parses Hindi commands and Devanagari digits', () {
    final credit = VoiceLedgerParser.parse(
      transcript: 'रवि को ५०० उधार जोड़ो',
      customers: customers,
    );
    expect(credit?.customerId, 3);
    expect(credit?.amountPaise, 50000);
    expect(credit?.type, VoiceLedgerEntryType.credit);

    final payment = VoiceLedgerParser.parse(
      transcript: 'रवि ने २५० रुपये दिए',
      customers: customers,
    );
    expect(payment?.amountPaise, 25000);
    expect(payment?.type, VoiceLedgerEntryType.payment);
  });

  test('parses Kannada commands and Kannada digits', () {
    final credit = VoiceLedgerParser.parse(
      transcript: 'ರವಿ ಖಾತೆಗೆ ೩೦೦ ಸೇರಿಸಿ',
      customers: customers,
    );
    expect(credit?.customerId, 2);
    expect(credit?.amountPaise, 30000);
    expect(credit?.type, VoiceLedgerEntryType.credit);

    final payment = VoiceLedgerParser.parse(
      transcript: 'ರವಿ ೧೦೦ ಕೊಟ್ಟರು',
      customers: customers,
    );
    expect(payment?.amountPaise, 10000);
    expect(payment?.type, VoiceLedgerEntryType.payment);
  });

  test('rejects unclear amounts, actions, and customer matches', () {
    expect(
      VoiceLedgerParser.parse(
        transcript: 'Ramesh paid 100 or 200',
        customers: customers,
      ),
      isNull,
    );
    expect(
      VoiceLedgerParser.parse(
        transcript: 'Ramesh 100',
        customers: customers,
      ),
      isNull,
    );
    expect(
      VoiceLedgerParser.parse(
        transcript: 'Unknown paid 100',
        customers: customers,
      ),
      isNull,
    );
    expect(
      VoiceLedgerParser.parse(
        transcript: 'Ramesh credit payment 100',
        customers: customers,
      ),
      isNull,
    );
  });

  test('rejects duplicate matching customer names', () {
    expect(
      VoiceLedgerParser.parse(
        transcript: 'Ravi paid 100',
        customers: [
          {'id': 1, 'name': 'Ravi'},
          {'id': 2, 'name': 'Ravi'},
        ],
      ),
      isNull,
    );
  });
}
