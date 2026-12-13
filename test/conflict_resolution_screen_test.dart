import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dhukaan/screens/conflict_resolution_screen.dart';

void main() {
  testWidgets('invokes the selected resolution callback', (tester) async {
    var keptServer = false;
    await tester.pumpWidget(MaterialApp(
      home: ConflictResolutionScreen(
        localData: const {'balance': 1500},
        serverData: const {'balance': 1200},
        onKeepDevice: () async {},
        onKeepServer: () async {
          keptServer = true;
        },
      ),
    ));

    await tester.tap(find.text('Keep Server'));
    await tester.pumpAndSettle();

    expect(keptServer, isTrue);
  });
}
