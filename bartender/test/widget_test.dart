import 'package:drink_pass_bartender/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'scanning opens confirmation and a successful drink stays visible',
    (tester) async {
      await tester.pumpWidget(DrinkPassApp(backend: DemoBackend()));
      await tester.tap(find.text('Use sample card'));
      await tester.pumpAndSettle();

      expect(find.text('Alex Kamau'), findsOneWidget);
      expect(find.text('5 drinks left'), findsOneWidget);
      expect(find.text('Drink recorded'), findsNothing);

      expect(find.text('Verify guest'), findsOneWidget);
      expect(find.text('Staff ID'), findsOneWidget);
      expect(find.text('STF-042'), findsOneWidget);
      expect(find.text('Department'), findsOneWidget);
      expect(find.text('Operations'), findsOneWidget);
      expect(find.byType(ChoiceChip), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Confirm drink'));
      await tester.pumpAndSettle();

      expect(find.text('Drink recorded'), findsOneWidget);
      expect(find.text('Alex Kamau'), findsOneWidget);
      expect(find.text('Staff ID STF-042'), findsOneWidget);
      expect(find.textContaining('Scanned '), findsOneWidget);

      await tester.tap(find.text('Scan next'));
      await tester.pumpAndSettle();
      expect(find.text('Scan a card'), findsOneWidget);
    },
  );

  testWidgets('confirmation stays reachable on a compact phone', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 480);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      DrinkPassApp(
        backend: _StaffCardBackend(drinksLeft: 1),
        scannerBuilder: (_, scanned) => TextButton(
          onPressed: () => scanned('staff'),
          child: const Text('Read card'),
        ),
      ),
    );
    await tester.tap(find.text('Enable camera'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Read card'));
    await tester.pumpAndSettle();

    final confirm = find.widgetWithText(FilledButton, 'Confirm drink');
    expect(confirm.hitTestable(), findsOneWidget);
    expect(tester.getSize(confirm).height, greaterThanOrEqualTo(56));
    final allowance = find.text('1 drink left');
    await tester.scrollUntilVisible(allowance, 120);
    expect(allowance, findsOneWidget);
    expect(confirm.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a card with no drinks left cannot be confirmed', (tester) async {
    await tester.pumpWidget(
      DrinkPassApp(
        backend: _StaffCardBackend(drinksLeft: 0),
        scannerBuilder: (_, scanned) => TextButton(
          onPressed: () => scanned('staff'),
          child: const Text('Read card'),
        ),
      ),
    );
    await tester.tap(find.text('Enable camera'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Read card'));
    await tester.pumpAndSettle();

    expect(find.text('No drinks left'), findsOneWidget);
    final confirm = find.widgetWithText(FilledButton, 'Confirm drink');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.tap(find.text('Scan another card'));
    await tester.pumpAndSettle();
    expect(find.text('Scan a card'), findsOneWidget);
  });

  testWidgets('an unavailable connection can be retried', (tester) async {
    final backend = DemoBackend()..online = false;
    await tester.pumpWidget(DrinkPassApp(backend: backend));
    await tester.tap(find.text('Use sample card'));
    await tester.pumpAndSettle();

    expect(find.text('No connection'), findsOneWidget);
    expect(find.text('Drink recorded'), findsNothing);

    backend.online = true;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Confirm drink'), findsOneWidget);
  });

  testWidgets('a manager card shows its type without an allowance', (
    tester,
  ) async {
    await tester.pumpWidget(
      DrinkPassApp(
        backend: DemoBackend(),
        scannerBuilder: (_, scanned) => TextButton(
          onPressed: () => scanned(DemoBackend.managerCard),
          child: const Text('Read manager card'),
        ),
      ),
    );
    await tester.tap(find.text('Enable camera'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Read manager card'));
    await tester.pumpAndSettle();

    expect(find.text('Gold · Manager'), findsOneWidget);
    expect(find.textContaining('drinks left'), findsNothing);
  });

  testWidgets('an invalid card produces a refusal with no serve action', (
    tester,
  ) async {
    await tester.pumpWidget(
      DrinkPassApp(
        backend: DemoBackend(),
        scannerBuilder: (_, scanned) => TextButton(
          onPressed: () => scanned('unknown'),
          child: const Text('Read unknown card'),
        ),
      ),
    );
    await tester.tap(find.text('Enable camera'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Read unknown card'));
    await tester.pumpAndSettle();

    expect(find.text('Card not recognized'), findsOneWidget);
    expect(find.text('Do not serve a drink.'), findsOneWidget);
    expect(find.text('Scan next'), findsOneWidget);
    expect(find.text('Drink recorded'), findsNothing);
  });
}

class _StaffCardBackend implements BartenderBackend {
  const _StaffCardBackend({required this.drinksLeft});
  final int drinksLeft;

  @override
  Future<GuestCard> lookup(String qr) async => GuestCard(
    'Alex Kamau',
    'STF-042',
    'Operations',
    'Blue · Staff',
    drinksLeft,
  );

  @override
  Future<ServedDrink> redeem(String qr) async =>
      throw StateError('This test does not confirm a drink.');
}
