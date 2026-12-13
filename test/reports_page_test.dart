import 'package:dhukaan/screens/reports_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('report load errors can be retried successfully', (tester) async {
    var shouldFail = true;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ReportsPage(
          dailySummaryLoader: (_) async {
            if (shouldFail) throw StateError('database unavailable');
            return {'sales': 1234, 'cash': 500, 'credit': 7345};
          },
          lowStockProductsLoader: () async => [],
          monthlySummaryLoader: (_) async =>
              {'sales': 1234, 'cash': 500, 'credit': 2345},
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.textContaining('Could not load report data.'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);

    shouldFail = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Could not load report data.'), findsNothing);
    expect(find.text('Total sales'), findsOneWidget);
    expect(find.text('Payments received'), findsOneWidget);
    expect(find.text('Credit given'), findsOneWidget);
    expect(find.text('Monthly credit'), findsOneWidget);
    expect(find.text('₹73.45'), findsOneWidget);
    expect(find.text('₹23.45'), findsOneWidget);
  });
}
