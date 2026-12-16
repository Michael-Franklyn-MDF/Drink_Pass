import 'package:drink_pass_bartender/launch_gate.dart';
import 'package:drink_pass_bartender/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('com.drinkpass.bartender/launch');
final _mark = find.byKey(const ValueKey('launch-mark'));
final _wordmark = find.byKey(const ValueKey('launch-wordmark'));
final _scanner = find.text('Hold the QR code inside the frame');

Future<LaunchArtwork> _loadArtwork(WidgetTester tester) async =>
    (await tester.runAsync(LaunchArtwork.load))!;

FadeTransition _fade(WidgetTester tester) => tester.widget(
  find.ancestor(of: _wordmark, matching: find.byType(FadeTransition)).first,
);

void main() {
  setUp(resetLaunchClaimForTesting);

  testWidgets(
    'centers the mark, reveals and holds the lockup, then replaces the route',
    (tester) async {
      await tester.pumpWidget(
        DrinkPassApp(
          backend: DemoBackend(),
          launchArtwork: await _loadArtwork(tester),
        ),
      );
      final screen = tester.getRect(find.byType(LaunchGate));
      expect(tester.getCenter(_mark), screen.center);
      expect(tester.getSize(_mark), const Size(88, 88));
      expect(_fade(tester).opacity.value, 0);
      expect(find.bySemanticsLabel('DrinkPass'), findsNothing);
      expect(_scanner, findsNothing);

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(_fade(tester).opacity.value, closeTo(0.5, 0.01));
      expect(tester.getCenter(_mark).dx, closeTo(screen.center.dx - 54, 1));

      await tester.pump(const Duration(milliseconds: 250));
      final lockup = tester
          .getRect(_mark)
          .expandToInclude(tester.getRect(_wordmark));
      expect(lockup.size, const Size(304, 88));
      expect(lockup.center, screen.center);
      expect(_fade(tester).opacity.value, 1);
      expect(find.bySemanticsLabel('DrinkPass'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 749));
      expect(_scanner, findsNothing);
      expect(_fade(tester).opacity.value, 1);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pumpAndSettle();
      expect(_mark, findsNothing);
      expect(_scanner, findsOneWidget);
      expect(Navigator.of(tester.element(_scanner)).canPop(), isFalse);
    },
  );

  testWidgets('reduced motion opens the scanner on the first Flutter frame', (
    tester,
  ) async {
    tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(
      tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );

    await tester.pumpWidget(
      DrinkPassApp(
        backend: DemoBackend(),
        launchArtwork: await _loadArtwork(tester),
      ),
    );
    expect(_mark, findsNothing);
    expect(_wordmark, findsNothing);
    expect(_scanner, findsOneWidget);
  });

  testWidgets(
    'remounting the app in the same isolate cannot replay the reveal',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      var claims = 0;
      messenger.setMockMethodCallHandler(_channel, (call) async {
        expect(call.method, 'claimReveal');
        claims++;
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));

      expect(await claimLaunchReveal(), isTrue);
      await tester.pumpWidget(
        DrinkPassApp(
          backend: DemoBackend(),
          launchArtwork: await _loadArtwork(tester),
        ),
      );
      expect(_mark, findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);

      final showReveal = await claimLaunchReveal();
      await tester.pumpWidget(
        DrinkPassApp(
          backend: DemoBackend(),
          launchArtwork: showReveal ? await _loadArtwork(tester) : null,
        ),
      );
      expect(claims, 1);
      expect(_mark, findsNothing);
      expect(_scanner, findsOneWidget);
    },
  );

  testWidgets('a new isolate honors the already consumed native claim', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    var nativeClaimed = false;
    messenger.setMockMethodCallHandler(_channel, (_) async {
      final first = !nativeClaimed;
      nativeClaimed = true;
      return first;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));

    expect(await claimLaunchReveal(), isTrue);
    resetLaunchClaimForTesting();
    expect(await claimLaunchReveal(), isFalse);
  });

  testWidgets('a lifecycle resume keeps the scanner open', (tester) async {
    await tester.pumpWidget(
      DrinkPassApp(
        backend: DemoBackend(),
        launchArtwork: await _loadArtwork(tester),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1250));
    await tester.pumpAndSettle();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(_mark, findsNothing);
    expect(_scanner, findsOneWidget);
  });
}
