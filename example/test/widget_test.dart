import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_force_gauge_example/main.dart';

void main() {
  testWidgets('shows explicit diagnostic controls', (tester) async {
    await tester.pumpWidget(const DiagnosticApp(autoCheckAvailability: false));
    await tester.pump();

    expect(find.text('Force Gauge Diagnostic'), findsOneWidget);
    expect(
      find.widgetWithText(FilledButton, 'Connect selected'),
      findsOneWidget,
    );

    await tester.drag(find.byType(ListView), const Offset(0, -500));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(OutlinedButton, 'Tare'), findsOneWidget);
    expect(find.byKey(const ValueKey('calibrationMassKg')), findsOneWidget);
    expect(
      find.widgetWithText(FilledButton, 'Calibrate & save'),
      findsOneWidget,
    );
    expect(find.widgetWithText(FilledButton, 'Start'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Stop'), findsOneWidget);

    final calibrationButton = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Calibrate & save'),
    );
    expect(calibrationButton.onPressed, isNull);

    await tester.enterText(
      find.byKey(const ValueKey('calibrationMassKg')),
      '4.53592',
    );
    expect(find.text('4.53592'), findsOneWidget);
  });
}
