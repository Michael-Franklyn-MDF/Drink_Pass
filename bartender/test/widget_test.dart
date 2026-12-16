import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drink_pass_bartender/confirmation_store.dart';
import 'package:drink_pass_bartender/analytics.dart';
import 'package:drink_pass_bartender/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('a slow lookup keeps the camera and can be cancelled', (
    tester,
  ) async {
    final backend = _SlowBackend();
    late ValueChanged<String> scan;
    await tester.pumpWidget(
      DrinkPassApp(
        backend: backend,
        scannerBuilder: (_, scanned) {
          scan = scanned;
          return const SizedBox.expand();
        },
      ),
    );
    await tester.pumpAndSettle();
    scan('first');
    await tester.pump();

    // The progress shows over the camera instead of replacing it.
    expect(find.text('Checking card…'), findsOneWidget);
    expect(find.text('Hold the QR code inside the frame'), findsOneWidget);
    expect(find.text('Cancel').hitTestable(), findsNothing);

    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Cancel').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(find.text('Checking card…'), findsNothing);

    // The late answer is dropped.
    backend.lookupDone.complete(_guest);
    await tester.pumpAndSettle();
    expect(find.text('Confirm drink'), findsNothing);
    expect(find.text('Hold the QR code inside the frame'), findsOneWidget);
  });

  testWidgets('recording a drink says not to serve yet and has no cancel', (
    tester,
  ) async {
    final backend = _SlowBackend()..lookupDone.complete(_guest);
    await tester.pumpWidget(
      DrinkPassApp(
        backend: backend,
        scannerBuilder: (_, scanned) => TextButton(
          onPressed: () => scanned('first'),
          child: const Text('Read card'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    _readCard(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm drink'));
    await tester.pump(const Duration(seconds: 5));

    expect(find.text("Recording drink — don't serve yet"), findsOneWidget);
    expect(find.text('Cancel'), findsNothing);
    backend.redeemDone.complete((
      guest: 'Alex Kamau',
      staffId: 'STF-042',
      time: DateTime.now(),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Drink recorded'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('with nothing to act on the scanner shows only the camera', (
    tester,
  ) async {
    await tester.pumpWidget(
      DrinkPassApp(
        backend: _QueueBackend(_MemoryStore(null)),
        scannerBuilder: (_, _) => const SizedBox.expand(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Hold the QR code inside the frame'), findsOneWidget);
    expect(find.byKey(const ValueKey('scan-frame')), findsOneWidget);
    expect(find.byKey(const ValueKey('scanner-sheet')), findsNothing);
    expect(find.text('Drink Pass'), findsNothing);
    expect(find.text('Bartender'), findsNothing);
  });

  _frameLayoutTest(1);
  _frameLayoutTest(2);

  testWidgets(
    'scanning opens confirmation and a successful drink shows a toast',
    (tester) async {
      final haptics = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'HapticFeedback.vibrate') {
            haptics.add(call.arguments as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.pumpWidget(DrinkPassApp(backend: DemoBackend()));
      expect(find.text('Demo · drinks are simulated'), findsOneWidget);
      await tester.tap(find.text('Use sample card'));
      await tester.pumpAndSettle();

      expect(find.text('Alex Kamau'), findsOneWidget);
      expect(find.text('5'), findsOneWidget);
      expect(find.text('drinks left'), findsOneWidget);
      expect(find.text('Drink recorded'), findsNothing);

      expect(
        find.text('Match the name and card colour to the card in hand.'),
        findsOneWidget,
      );
      expect(find.text('STAFF · BLUE CARD'), findsOneWidget);
      expect(find.text('Staff ID STF-042'), findsOneWidget);
      expect(find.text('Operations'), findsOneWidget);
      // The name is the largest text on the screen.
      final nameSize = tester.getSize(find.text('Alex Kamau')).height;
      for (final text in tester.widgetList<Text>(find.byType(Text))) {
        if (text.data == 'Alex Kamau') continue;
        expect(
          tester.getSize(find.byWidget(text)).height,
          lessThanOrEqualTo(nameSize),
          reason: text.data,
        );
      }
      expect(find.byType(ChoiceChip), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Confirm drink'));
      await tester.pumpAndSettle();

      // The app is back on the scanner with the toast on top.
      expect(find.text('Hold the QR code inside the frame'), findsOneWidget);
      expect(find.text('Drink recorded'), findsOneWidget);
      expect(find.text('Alex Kamau'), findsOneWidget);
      expect(find.text('Staff ID STF-042 · 4 drinks left'), findsOneWidget);
      expect(find.text('Scan next'), findsNothing);
      // Light tap for Use sample card, firmer for Confirm drink, then
      // Apple's success pattern.
      expect(haptics, [
        'HapticFeedbackType.lightImpact',
        'HapticFeedbackType.mediumImpact',
        'HapticFeedbackType.successNotification',
      ]);

      await tester.pump(const Duration(seconds: 3));
      expect(find.text('Drink recorded'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('Drink recorded'), findsNothing);
      // The status strip keeps the last drink after the toast goes.
      expect(find.textContaining('Last served: Alex Kamau · '), findsOneWidget);
    },
  );

  testWidgets('tapping the success toast dismisses it early', (tester) async {
    await tester.pumpWidget(DrinkPassApp(backend: DemoBackend()));
    await tester.tap(find.text('Use sample card'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm drink'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Drink recorded'));
    await tester.pumpAndSettle();
    expect(find.text('Drink recorded'), findsNothing);
    expect(find.text('Hold the QR code inside the frame'), findsOneWidget);
  });

  testWidgets('on a Dynamic Island iPhone the toast grows from the island', (
    tester,
  ) async {
    tester.view.padding = const FakeViewPadding(top: 59 * 3);
    tester.view.viewPadding = const FakeViewPadding(top: 59 * 3);
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(DrinkPassApp(backend: DemoBackend()));
    await tester.tap(find.text('Use sample card'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm drink'));
    // Confirming is async, so wait for the toast's first frame.
    for (
      var i = 0;
      i < 100 && find.text('Drink recorded').evaluate().isEmpty;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 10));
    }

    // It starts as an island-sized pill at the island's place.
    final toast = find.ancestor(
      of: find.text('Drink recorded'),
      matching: find.byType(ClipRRect),
    );
    final start = tester.getTopLeft(toast.first);
    expect(start.dy, lessThan(20));

    await tester.pumpAndSettle();
    expect(find.text('Drink recorded'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Drink recorded')).dy, greaterThan(59));

    await tester.tap(find.text('Drink recorded'));
    await tester.pumpAndSettle();
    expect(find.text('Drink recorded'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('a refused drink still uses the full screen', (tester) async {
    final haptics = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          haptics.add(call.arguments as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(DrinkPassApp(backend: DemoBackend()));
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('Use sample card'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Confirm drink'));
      await tester.pumpAndSettle();
    }
    // The decision is the headline; the guest refused at Confirm is named.
    expect(find.text("Don't serve"), findsOneWidget);
    expect(
      find.text('Last drink was less than 5 minutes ago.'),
      findsOneWidget,
    );
    // The first drink's toast may still show the name too.
    final page = find.byType(ListView);
    expect(
      find.descendant(of: page, matching: find.text('Alex Kamau')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: page, matching: find.text('Staff ID STF-042')),
      findsOneWidget,
    );
    // Press taps, then Apple's error pattern for "do not serve".
    expect(haptics.skip(3), [
      'HapticFeedbackType.lightImpact',
      'HapticFeedbackType.mediumImpact',
      'HapticFeedbackType.errorNotification',
    ]);
    expect(find.text('Scan next'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Scan next'), findsOneWidget);
  });

  testWidgets('a cooldown refusal says when the guest can come back', (
    tester,
  ) async {
    await tester.pumpWidget(DrinkPassApp(backend: DemoBackend()));
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('Use sample card'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Confirm drink'));
      await tester.pumpAndSettle();
    }
    expect(find.text("Don't serve"), findsOneWidget);
    expect(find.textContaining(RegExp(r'^Next drink from \d')), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('a server that sends no time keeps the plain cooldown refusal', (
    tester,
  ) async {
    await tester.pumpWidget(DrinkPassApp(backend: _UntimedCooldown()));
    await tester.tap(find.text('Use sample card'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm drink'));
    await tester.pumpAndSettle();
    expect(find.text("Don't serve"), findsOneWidget);
    expect(
      find.text('Last drink was less than 5 minutes ago.'),
      findsOneWidget,
    );
    expect(find.textContaining('Next drink from'), findsNothing);
  });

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
    _readCard(tester);
    await tester.pumpAndSettle();

    final confirm = find.widgetWithText(FilledButton, 'Confirm drink');
    expect(confirm.hitTestable(), findsOneWidget);
    expect(tester.getSize(confirm).height, greaterThanOrEqualTo(56));
    final allowance = find.text('drink left');
    await tester.scrollUntilVisible(allowance, 120);
    expect(allowance, findsOneWidget);
    expect(confirm.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a card with no drinks left gets the red screen', (tester) async {
    await tester.pumpWidget(
      DrinkPassApp(
        backend: _StaffCardBackend(drinksLeft: 0),
        scannerBuilder: (_, scanned) => TextButton(
          onPressed: () => scanned('staff'),
          child: const Text('Read card'),
        ),
      ),
    );
    _readCard(tester);
    await tester.pumpAndSettle();

    expect(find.text("Don't serve"), findsOneWidget);
    expect(find.text('No drinks left on this card.'), findsOneWidget);
    expect(find.text('Alex Kamau'), findsOneWidget);
    expect(find.text('Confirm drink'), findsNothing);
    await tester.tap(find.text('Scan next'));
    await tester.pumpAndSettle();
    expect(find.text('Hold the QR code inside the frame'), findsOneWidget);
  });

  testWidgets(
    'the camera reopens after a guest and ignores the same card briefly',
    (tester) async {
      final backend = _CountingBackend();
      var nextQr = 'first';
      await tester.pumpWidget(
        DrinkPassApp(
          backend: backend,
          scannerBuilder: (_, scanned) => TextButton(
            onPressed: () => scanned(nextQr),
            child: const Text('Read card'),
          ),
        ),
      );
      expect(find.text('Read card'), findsOneWidget);
      _readCard(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.text('Read card'), findsOneWidget);
      _readCard(tester);
      await tester.pumpAndSettle();
      expect(backend.lookups, ['first']);
      expect(find.text('Hold the QR code inside the frame'), findsOneWidget);

      nextQr = 'second';
      _readCard(tester);
      await tester.pumpAndSettle();
      expect(backend.lookups, ['first', 'second']);
      expect(find.text('Confirm drink'), findsOneWidget);
    },
  );

  testWidgets('an unavailable connection can be retried', (tester) async {
    final backend = DemoBackend()..online = false;
    await tester.pumpWidget(DrinkPassApp(backend: backend));
    await tester.tap(find.text('Use sample card'));
    await tester.pumpAndSettle();

    expect(find.text('Not checked yet'), findsOneWidget);
    expect(find.text('Drink recorded'), findsNothing);
    expect(find.text("Don't serve"), findsNothing);
    expect(
      find.text("No connection. Don't serve until the card is checked."),
      findsOneWidget,
    );
    // There is always a way out, not only Try again.
    expect(find.text('Scan next'), findsOneWidget);

    backend.online = true;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Confirm drink'), findsOneWidget);
  });

  testWidgets('a guest who is not checked yet can be skipped', (tester) async {
    final backend = DemoBackend()..online = false;
    await tester.pumpWidget(DrinkPassApp(backend: backend));
    await tester.tap(find.text('Use sample card'));
    await tester.pumpAndSettle();
    expect(find.text('Not checked yet'), findsOneWidget);

    await tester.tap(find.text('Scan next'));
    await tester.pumpAndSettle();
    expect(find.text('Hold the QR code inside the frame'), findsOneWidget);
    expect(find.text('Not checked yet'), findsNothing);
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
    await tester.tap(find.text('Read manager card'));
    await tester.pumpAndSettle();

    expect(find.text('MANAGER · GOLD CARD'), findsOneWidget);
    expect(find.textContaining('drinks left'), findsNothing);
    expect(find.text('No limit'), findsOneWidget);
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
    await tester.tap(find.text('Read unknown card'));
    await tester.pumpAndSettle();

    expect(find.text("Don't serve"), findsOneWidget);
    expect(find.text("This card isn't recognised."), findsOneWidget);
    expect(find.text('Scan next'), findsOneWidget);
    expect(find.text('Drink recorded'), findsNothing);
  });
  testWidgets('offline scans sync in order and require explicit confirmation', (
    tester,
  ) async {
    final backend = _QueueBackend(_MemoryStore(null));
    var nextQr = 'first';
    await tester.pumpWidget(
      DrinkPassApp(
        backend: backend,
        scannerBuilder: (_, scanned) => TextButton(
          onPressed: () => scanned(nextQr),
          child: const Text('Read card'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> scan(String qr) async {
      nextQr = qr;
      _readCard(tester);
      await tester.pumpAndSettle();
    }

    await scan('first');
    expect(find.text('Not checked yet'), findsOneWidget);
    await scan('expired');
    await scan('first');
    expect(backend.lookups, ['first']);
    expect(find.text('2 guests not checked yet'), findsOneWidget);
    expect(find.text('Offline · 2 not checked'), findsOneWidget);

    // The saved-scan toast covers the status strip until it goes.
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Offline · 2 not checked'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Check now'));
    await tester.pumpAndSettle();
    expect(backend.lookups, ['first', 'first']);
    expect(find.text('Not checked yet'), findsNWidgets(2));
    expect(backend.confirmations, isEmpty);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    backend.online = true;
    await tester.pump(const Duration(minutes: 5));
    expect(backend.lookups, hasLength(2));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(backend.lookups, ['first', 'first', 'first', 'expired']);
    // Rows are numbered in scan order, with the guest's name once checked.
    expect(find.text('#1'), findsOneWidget);
    expect(find.text('#2'), findsOneWidget);
    expect(find.text('Alex Kamau'), findsOneWidget);
    expect(find.text('This card has expired.'), findsOneWidget);
    // Only the guest who can be served gets a Verify button.
    expect(find.text('Verify'), findsOneWidget);
    expect(find.byType(Card), findsNothing);
    expect(find.textContaining('Last checked'), findsOneWidget);
    expect(find.text('Online · 2 waiting'), findsOneWidget);
    expect(backend.confirmations, isEmpty);

    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(backend.lookups.skip(4), ['first', 'expired']);
    expect(backend.confirmations, isEmpty);
    await tester.tap(find.text('Remove').last);
    await tester.pumpAndSettle();
    expect(find.text('Waiting guests (1)'), findsOneWidget);
    await tester.tap(find.text('Verify'));
    await tester.pumpAndSettle();
    expect(backend.confirmations, isEmpty);
    await tester.tap(find.text('Confirm drink'));
    await tester.pumpAndSettle();
    expect(backend.confirmations, ['first']);
    expect(find.text('Drink recorded'), findsOneWidget);
    // This fake never saves the confirmation, so clearing it fails and the
    // full result screen stays up for the bartender to acknowledge.
    expect(find.text('Back to list'), findsOneWidget);
  });

  testWidgets('waiting guests refused for the cooldown say when to come back', (
    tester,
  ) async {
    final backend = _QueueBackend(_MemoryStore(null));
    var nextQr = 'cooling';
    await tester.pumpWidget(
      DrinkPassApp(
        backend: backend,
        scannerBuilder: (_, scanned) => TextButton(
          onPressed: () => scanned(nextQr),
          child: const Text('Read card'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    _readCard(tester);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    nextQr = 'cooling-untimed';
    _readCard(tester);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    backend.online = true;
    await tester.tap(find.text('Offline · 2 not checked'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Check now'));
    await tester.pumpAndSettle();

    expect(backend.lookups, containsAll(['cooling', 'cooling-untimed']));
    expect(
      find.text('Last drink was less than 5 minutes ago.'),
      findsNWidgets(2),
    );
    // Only the server answer that carried the time shows it.
    expect(find.text('Next drink from 9:14 PM'), findsOneWidget);
    expect(find.text('Verify'), findsNothing);
  });

  testWidgets('a saved card held in view or scanned again does not flicker', (
    tester,
  ) async {
    final haptics = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          haptics.add(call.arguments as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final backend = _QueueBackend(_MemoryStore(null));
    var nextQr = 'first';
    await tester.pumpWidget(
      DrinkPassApp(
        backend: backend,
        scannerBuilder: (_, scanned) => TextButton(
          onPressed: () => scanned(nextQr),
          child: const Text('Read card'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> read(String qr) async {
      nextQr = qr;
      _readCard(tester);
      await tester.pump();
      // The scanner stays up: no spinner replaces it for a saved card.
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Read card'), findsOneWidget);
      await tester.pumpAndSettle();
    }

    Future<void> scanNew(String qr) async {
      nextQr = qr;
      _readCard(tester);
      await tester.pumpAndSettle();
    }

    await scanNew('first');
    // The card stays in front of the camera after it is saved.
    for (var i = 0; i < 5; i++) {
      await read('first');
    }
    expect(backend.lookups, ['first']);
    expect(find.text('Not checked yet'), findsOneWidget);
    expect(haptics, ['HapticFeedbackType.warningNotification']);

    // Another card, then the first card again on purpose.
    await scanNew('second');
    await read('first');
    expect(find.text('Already saved'), findsOneWidget);
    expect(haptics.last, 'HapticFeedbackType.heavyImpact');
    expect(haptics, hasLength(3));
    // Held in view, it stays quiet.
    for (var i = 0; i < 5; i++) {
      await read('first');
    }
    expect(haptics.last, 'HapticFeedbackType.heavyImpact');
    expect(haptics, hasLength(3));
    // Once offline, new cards are saved without a lookup.
    expect(backend.lookups, ['first']);
    expect(find.text('2 guests not checked yet'), findsOneWidget);
  });

  testWidgets('a saved scan shows amber until the queue is empty', (
    tester,
  ) async {
    final backend = _QueueBackend(_MemoryStore(null));
    await tester.pumpWidget(
      DrinkPassApp(
        backend: backend,
        scannerBuilder: (_, scanned) => TextButton(
          onPressed: () => scanned('first'),
          child: const Text('Read card'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    _readCard(tester);
    await tester.pumpAndSettle();

    // An amber toast, then a banner that stays while the guest waits.
    expect(find.text('Saved'), findsOneWidget);
    expect(find.text('Not checked yet'), findsOneWidget);
    expect(find.text("Don't serve until it's checked."), findsOneWidget);
    expect(find.text('1 guest not checked yet'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Not checked yet'), findsNothing);
    expect(find.text('1 guest not checked yet'), findsOneWidget);

    // With the only waiting scan removed, nothing says "not checked" on
    // the scanner.
    await tester.tap(find.text('1 guest not checked yet'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Back to scanner'));
    await tester.pumpAndSettle();
    expect(find.text('Hold the QR code inside the frame'), findsOneWidget);
    expect(find.textContaining('not checked yet'), findsNothing);
    expect(find.textContaining('Not checked yet'), findsNothing);
  });

  testWidgets('a saved scan syncs within 30 seconds of the network returning', (
    tester,
  ) async {
    final backend = _QueueBackend(_MemoryStore(null));
    await tester.pumpWidget(
      DrinkPassApp(
        backend: backend,
        scannerBuilder: (_, scanned) => TextButton(
          onPressed: () => scanned('first'),
          child: const Text('Read card'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    _readCard(tester);
    await tester.pumpAndSettle();
    expect(find.text('Offline · 1 not checked'), findsOneWidget);

    expect(backend.lookups, ['first']);

    backend.online = true;
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(backend.lookups, ['first', 'first']);
    expect(find.text('Online · 1 waiting'), findsOneWidget);
    expect(backend.confirmations, isEmpty);
  });

  testWidgets('an empty queue makes no requests on the retry timer', (
    tester,
  ) async {
    final backend = _QueueBackend(_MemoryStore(null))..online = true;
    await tester.pumpWidget(DrinkPassApp(backend: backend));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(minutes: 5));
    await tester.pumpAndSettle();
    expect(backend.lookups, isEmpty);
  });

  testWidgets('launch syncs a previously saved scan', (tester) async {
    final store = _MemoryStore(null);
    final beforeRestart = _QueueBackend(store);
    await beforeRestart.queueScan('first', DateTime.now());
    final afterRestart = _QueueBackend(store)..online = true;
    await tester.pumpWidget(DrinkPassApp(backend: afterRestart));
    await tester.pumpAndSettle();
    expect(afterRestart.lookups, ['first']);
    expect(afterRestart.confirmations, isEmpty);
    // Checked but not yet served: still waiting, no longer unchecked.
    expect(find.text('1 waiting guest'), findsOneWidget);
    expect(find.text('Online · 1 waiting'), findsOneWidget);
  });

  testWidgets('a waiting guest with no drinks left cannot be verified', (
    tester,
  ) async {
    final store = _MemoryStore(null);
    await _QueueBackend(store).queueScan('first', DateTime.now());
    final backend = _QueueBackend(store, drinksLeft: 0)..online = true;
    await tester.pumpWidget(DrinkPassApp(backend: backend));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1 waiting guest'));
    await tester.pumpAndSettle();

    expect(find.text('Waiting guests (1)'), findsOneWidget);
    expect(find.text('#1'), findsOneWidget);
    expect(find.text('Alex Kamau'), findsOneWidget);
    expect(find.text('No drinks left on this card.'), findsOneWidget);
    expect(find.text('Verify'), findsNothing);
    expect(find.text('Remove'), findsOneWidget);
    // Everything is checked, so Check now is no longer the main action.
    expect(find.widgetWithText(FilledButton, 'Check now'), findsNothing);
  });

  testWidgets(
    'a saved result can be recovered while the scanner remains available',
    (tester) async {
      final endpoint = Uri.parse('https://example.invalid/functions/v1/');
      const key = 'test-device-key';
      final store = _MemoryStore((
        scope: sha256.convert(utf8.encode('$endpoint\n$key')).toString(),
        qr: 'test-qr',
        requestId: 'test-request',
        served: (
          guest: 'Test Guest',
          staffId: 'TEST-ID',
          time: DateTime.utc(2026, 11, 28, 12),
        ),
      ));
      await tester.pumpWidget(
        DrinkPassApp(
          backend: LiveBackend(endpoint, key, store: store),
          scannerBuilder: (_, scanned) => TextButton(
            onPressed: () => scanned('next-card'),
            child: const Text('Read next card'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Hold the QR code inside the frame'), findsOneWidget);
      // In the sheet's amber block and in the status strip.
      expect(find.text('Last drink not confirmed'), findsNWidgets(2));
      // Nothing is waiting yet, so the queue button stays hidden.
      expect(find.textContaining('not checked yet'), findsNothing);
      await tester.tap(find.text('Read next card'));
      await tester.pumpAndSettle();
      expect(find.text('1 guest not checked yet'), findsOneWidget);
      expect(find.text('Confirm drink'), findsNothing);
      await tester.tap(find.text('Check last drink'));
      await tester.pumpAndSettle();
      expect(find.text('Test Guest'), findsOneWidget);
      expect(
        find.text(
          'Check whether this drink was already handed over before serving.',
        ),
        findsOneWidget,
      );
      expect(find.text('Hold the QR code inside the frame'), findsNothing);
      await tester.tap(find.text('Done — scan next'));
      await tester.pumpAndSettle();
      expect(store.state.pending, isNull);
      expect(find.text('1 guest not checked yet'), findsOneWidget);
      expect(find.text('Hold the QR code inside the frame'), findsOneWidget);
    },
  );

  testWidgets('a scan and confirmation send events without guest data', (
    tester,
  ) async {
    final analytics = _RecordingAnalytics();
    await tester.pumpWidget(
      DrinkPassApp(backend: DemoBackend(), analytics: analytics),
    );
    await tester.tap(find.text('Use sample card'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm drink'));
    await tester.pumpAndSettle();
    // A second drink straight away is refused by the cooldown.
    await tester.tap(find.text('Use sample card'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm drink'));
    await tester.pumpAndSettle();

    expect(analytics.names, [
      'card_checked',
      'drink_confirmed',
      'card_checked',
      'drink_confirm_failed',
    ]);
    final checked = analytics.events.first.properties;
    expect(checked['result'], 'ok');
    expect(checked['guest_type'], 'staff');
    expect(checked['drinks_left'], 5);
    expect(checked['duration_ms'], isA<int>());
    final confirmed = analytics.events[1].properties;
    expect(confirmed['verify_ms'], isA<int>());
    expect(confirmed['from_queue'], false);
    expect(
      analytics.events.last.properties['reason'],
      'Please wait five minutes between drinks',
    );
    // Nothing that identifies a guest or their card.
    final sent = analytics.events.expand((e) => e.properties.values).join(' ');
    for (final private in ['Alex Kamau', 'STF-042', DemoBackend.staffCard]) {
      expect(sent, isNot(contains(private)));
    }
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('offline scans and syncs are tracked', (tester) async {
    final analytics = _RecordingAnalytics();
    final backend = _QueueBackend(_MemoryStore(null));
    var nextQr = 'first';
    await tester.pumpWidget(
      DrinkPassApp(
        backend: backend,
        analytics: analytics,
        scannerBuilder: (_, scanned) => TextButton(
          onPressed: () => scanned(nextQr),
          child: const Text('Read card'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    _readCard(tester);
    await tester.pumpAndSettle();
    nextQr = 'second';
    _readCard(tester);
    await tester.pumpAndSettle();

    expect(analytics.names, [
      'card_checked',
      'scan_saved_for_sync',
      'scan_saved_for_sync',
    ]);
    expect(analytics.events[0].properties['result'], 'offline');
    expect(analytics.events[1].properties, {
      'reason': 'offline',
      'queue_size': 1,
    });
    expect(analytics.events[2].properties['queue_size'], 2);

    backend.online = true;
    // The saved-scan toast covers the status strip until it goes.
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Offline'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Check now'));
    await tester.pumpAndSettle();
    final synced = analytics.events.last;
    expect(synced.name, 'queue_synced');
    expect(synced.properties['result'], 'ok');
    expect(synced.properties['scans'], 2);
  });
}

void _frameLayoutTest(double textScale) => testWidgets(
  'the frame and torch stay clear of a full sheet at ${textScale * 100}% text',
  (tester) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(750, 1334);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final store = _MemoryStore((
      scope: sha256
          .convert(utf8.encode('https://example.invalid/functions/v1/\nkey'))
          .toString(),
      qr: 'q',
      requestId: 'r',
      served: null,
    ));
    late ValueChanged<String> scan;
    await tester.pumpWidget(
      DrinkPassApp(
        backend: _QueueBackend(store)..online = true,
        scannerBuilder: (_, scanned) {
          scan = scanned;
          return const SizedBox.expand();
        },
      ),
    );
    await tester.pumpAndSettle();
    scan('first');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    scan('second');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('2 guests not checked yet'), findsOneWidget);
    expect(find.text('Check last drink', skipOffstage: false), findsOneWidget);

    final status = tester.getRect(
      find.text('Last drink not confirmed · 2 not checked'),
    );
    final frame = tester.getRect(find.byKey(const ValueKey('scan-frame')));
    final torch = tester.getRect(find.byKey(const ValueKey('torch-slot')));
    final sheet = tester.getRect(find.byKey(const ValueKey('scanner-sheet')));
    // Full size at normal text. With very large text on a small phone the
    // frame gives a little room to the sheet, but stays square and whole.
    expect(frame.width, closeTo(frame.height, 0.01));
    if (textScale == 1) {
      expect(frame.size, const Size(224, 224));
    } else {
      // The test font draws every letter a full em wide, so text here
      // wraps more than on a phone and this is the worst case.
      expect(frame.width, greaterThanOrEqualTo(160));
    }
    expect(frame.top, greaterThan(status.bottom));
    expect(torch.top, greaterThanOrEqualTo(frame.bottom - 0.01));
    expect(sheet.top, greaterThanOrEqualTo(torch.bottom - 0.01));
    expect(sheet.bottom, lessThanOrEqualTo(667));
    expect(tester.takeException(), isNull);
  },
);

const _guest = GuestCard(
  'Alex Kamau',
  'STF-042',
  'Operations',
  'Blue · Staff',
  5,
);

/// Answers only when the test says so.
class _SlowBackend implements BartenderBackend {
  final lookupDone = Completer<GuestCard>();
  final redeemDone = Completer<ServedDrink>();

  @override
  Future<GuestCard> lookup(String qr) => lookupDone.future;

  @override
  Future<ServedDrink> redeem(String qr) => redeemDone.future;
}

class _QueueBackend extends LiveBackend {
  _QueueBackend(ConfirmationStore store, {this.drinksLeft = 5})
    : super(
        Uri.parse('https://example.invalid/functions/v1/'),
        'key',
        store: store,
      );

  final int drinksLeft;
  final lookups = <String>[];
  final confirmations = <String>[];
  bool online = false;

  @override
  Future<GuestCard> lookup(String qr) async {
    lookups.add(qr);
    reachable.value = online;
    if (!online)
      throw const CardFailure('Connection interrupted', retryable: true);
    if (qr == 'expired') throw const CardFailure('This pass has expired');
    if (qr == 'cooling') {
      throw CardFailure(
        'Please wait five minutes between drinks',
        nextDrinkAt: DateTime(2026, 12, 16, 21, 14),
      );
    }
    if (qr == 'cooling-untimed') {
      throw const CardFailure('Please wait five minutes between drinks');
    }
    return GuestCard(
      'Alex Kamau',
      null,
      'Operations',
      'Blue · Staff',
      drinksLeft,
    );
  }

  @override
  Future<ServedDrink> redeem(String qr) async {
    confirmations.add(qr);
    return (guest: 'Alex Kamau', staffId: null, time: DateTime.now());
  }
}

class _CountingBackend implements BartenderBackend {
  final lookups = <String>[];

  @override
  Future<GuestCard> lookup(String qr) async {
    lookups.add(qr);
    return GuestCard('Alex Kamau', 'STF-042', 'Operations', 'Blue · Staff', 5);
  }

  @override
  Future<ServedDrink> redeem(String qr) async =>
      throw StateError('This test does not confirm a drink.');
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

class _MemoryStore extends ConfirmationStore {
  _MemoryStore(PendingConfirmation? pending)
    : state = BartenderStorage(pending: pending);

  BartenderStorage state;

  @override
  Future<BartenderStorage> read() async => state;

  @override
  Future<T> update<T>(
    (BartenderStorage, T) Function(BartenderStorage) change,
  ) async {
    final (updated, result) = change(state);
    state = updated;
    return result;
  }
}

class _RecordingAnalytics implements Analytics {
  final events = <({String name, Map<String, Object> properties})>[];
  List<String> get names => [for (final e in events) e.name];

  @override
  void track(String event, [Map<String, Object> properties = const {}]) =>
      events.add((name: event, properties: properties));
}

/// Reads a card with the fake scanner. It calls the button directly, because
/// a toast can cover where the button sits in a test window.
void _readCard(WidgetTester tester) => tester
    .widget<TextButton>(find.widgetWithText(TextButton, 'Read card'))
    .onPressed!();

/// Today's Live server: refuses for the cooldown without saying when.
class _UntimedCooldown extends DemoBackend {
  @override
  Future<ServedDrink> redeem(String qr) async =>
      throw const CardFailure('Please wait five minutes between drinks');
}
