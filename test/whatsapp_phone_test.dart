import 'package:dhukaan/data/whatsapp_phone.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('normalizes Indian mobile numbers for WhatsApp links', () {
    expect(WhatsAppPhone.normalizeIndian('98765 43210'), '919876543210');
    expect(WhatsAppPhone.normalizeIndian('+91 98765-43210'), '919876543210');
  });

  test('rejects invalid Indian mobile numbers', () {
    expect(WhatsAppPhone.normalizeIndian('12345'), isEmpty);
    expect(WhatsAppPhone.normalizeIndian('019876543210'), isEmpty);
  });
}
