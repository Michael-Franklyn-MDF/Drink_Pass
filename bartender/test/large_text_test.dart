import 'package:drink_pass_bartender/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Apple asks apps to work with text enlarged to at least 200 percent.
/// Each screen is drawn on an iPhone SE-sized display at that size and
/// must not overflow.
void main() {
  Future<void> bigText(WidgetTester tester) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(750, 1334);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      DrinkPassApp(
        backend: DemoBackend(),
        scannerBuilder: (_, scanned) => const SizedBox.expand(),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('scanner at 200% text', (tester) async {
    await bigText(tester);
    expect(find.text('Scan a card'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('verify, toast and refusal at 200% text', (tester) async {
    await bigText(tester);
    await tester.tap(find.text('Use sample card'));
    await tester.pumpAndSettle();
    expect(find.text('Verify guest'), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(
      find.widgetWithText(FilledButton, 'Confirm drink').hitTestable(),
      findsOneWidget,
    );

    await tester.tap(find.widgetWithText(FilledButton, 'Confirm drink'));
    await tester.pumpAndSettle();
    expect(find.text('Drink recorded'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Use sample card'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm drink'));
    await tester.pumpAndSettle();
    expect(find.text('Do not serve a drink.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
