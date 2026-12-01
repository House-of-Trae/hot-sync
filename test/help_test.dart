import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hot_sync/screens/help.dart';

/// 0.6.0: the how-to guides render, and opening one by id expands it (the Panic button card's link).
void main() {
  testWidgets('guides list renders and the panic guide opens expanded', (t) async {
    await t.pumpWidget(const MaterialApp(home: HelpScreen(open: 'panic')));
    expect(find.text('How-to guides'), findsOneWidget);
    expect(find.text('Panic button (Ripple)'), findsOneWidget);
    expect(find.textContaining('Install Ripple from F-Droid'), findsOneWidget);    // expanded
    expect(find.textContaining('Open the Backup tab'), findsNothing);              // others closed
  });
  test('every guide has steps and a unique id', () {
    expect(guides.map((g) => g.id).toSet().length, guides.length);
    expect(guides.every((g) => g.steps.isNotEmpty), isTrue);
  });
}
