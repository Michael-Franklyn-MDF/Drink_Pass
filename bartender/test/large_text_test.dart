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
    expect(find.text('Hold the QR code inside the frame'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('verify, toast and refusal at 200% text', (tester) async {
    await bigText(tester);
    // The sheet scrolls, because the frame and torch get their space first.
    await tester.ensureVisible(find.text('Use sample card'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use sample card'));
    await tester.pumpAndSettle();
    expect(find.text('STAFF · BLUE CARD'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Confirm comes after the guest's details, so it can't be pressed while
    // the guest is out of view.
    final confirm = find.widgetWithText(FilledButton, 'Confirm drink');
    await tester.scrollUntilVisible(confirm, 200);
    await tester.ensureVisible(confirm);
    await tester.pumpAndSettle();
    final name = find.text('Alex Kamau', skipOffstage: false);
    expect(tester.getRect(name).bottom, lessThan(tester.getRect(confirm).top));

    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(find.text('Drink recorded'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Use sample card'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use sample card'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(confirm, 200);
    await tester.ensureVisible(confirm);
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(find.text("Don't serve"), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
