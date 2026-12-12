import 'package:flutter_test/flutter_test.dart';
import 'package:dhukaan/main.dart';

void main() {
  testWidgets('Dhukaan dashboard renders', (tester) async {
    await tester.pumpWidget(const DhukaanApp());
    expect(find.text('Dhukaan'), findsOneWidget);
  });
}
