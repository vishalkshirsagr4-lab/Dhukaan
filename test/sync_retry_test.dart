import 'package:dhukaan/data/local_database.dart';
import 'package:dhukaan/data/sync_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sync retries use exponential delays capped at eight seconds', () {
    expect(syncRetryDelay(1), const Duration(seconds: 2));
    expect(syncRetryDelay(2), const Duration(seconds: 4));
    expect(syncRetryDelay(3), const Duration(seconds: 8));
    expect(syncRetryDelay(4), const Duration(seconds: 8));
    expect(() => syncRetryDelay(0), throwsArgumentError);
  });

  test('new sync operation IDs are unique UUID v4 values', () {
    final first = LocalDatabase.instance.newOperationId();
    final second = LocalDatabase.instance.newOperationId();
    final uuidV4 = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    );

    expect(uuidV4.hasMatch(first), isTrue);
    expect(uuidV4.hasMatch(second), isTrue);
    expect(first, isNot(second));
  });
}
