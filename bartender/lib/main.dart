import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show lerpDouble;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'confirmation_store.dart';
import 'analytics.dart';
import 'app_button.dart';
import 'launch_gate.dart';
import 'theme.dart';

export 'confirmation_store.dart' show ServedDrink;

Future<void> main() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  final launchClaim = claimLaunchReveal();
  const endpoint = String.fromEnvironment('DRINK_PASS_ENDPOINT');
  const deviceKey = String.fromEnvironment('DRINK_PASS_DEVICE_KEY');
  final backend = endpoint.isEmpty
      ? DemoBackend()
      : LiveBackend(Uri.parse(endpoint), deviceKey);
  // Analytics are on only when the build includes a PostHog project token.
  const posthogToken = String.fromEnvironment('DRINK_PASS_POSTHOG_KEY');
  final analytics = posthogToken.isEmpty
      ? const NoAnalytics()
      : await PostHogAnalytics.start(
          projectToken: posthogToken,
          host: const String.fromEnvironment(
            'DRINK_PASS_POSTHOG_HOST',
            defaultValue: 'https://us.i.posthog.com',
          ),
          eventId: const String.fromEnvironment('DRINK_PASS_EVENT_ID'),
          deviceId: const String.fromEnvironment('DRINK_PASS_DEVICE_ID'),
          live: endpoint.isNotEmpty,
        );
  final showReveal =
      await launchClaim &&
      !binding.platformDispatcher.accessibilityFeatures.disableAnimations;

  runApp(
    DrinkPassApp(
      backend: backend,
      analytics: analytics,
      launchArtwork: showReveal ? await LaunchArtwork.load() : null,
    ),
  );
}

typedef ScannerBuilder =
    Widget Function(BuildContext context, ValueChanged<String> onScanned);

class GuestCard {
  const GuestCard(
    this.name,
    this.staffId,
    this.department,
    this.type,
    this.drinksLeft,
  );
  final String name;
  final String? staffId;
  final String department;
  final String type;
  final int? drinksLeft;

  bool get isManager => type.startsWith('Gold');
}

class CardFailure implements Exception {
  const CardFailure(this.reason, {this.retryable = false, this.nextDrinkAt});

  /// Fixed text that analytics and the scan queue use as a key.
  final String reason;
  final bool retryable;

  /// When a guest refused for the cooldown can be served again, in local
  /// time. Only servers from fix 10 on send it, so it may be missing.
  final DateTime? nextDrinkAt;

  /// What the bartender reads on the result screen.
  String get said => switch (reason) {
    'Please wait five minutes between drinks' =>
      'Last drink was less than 5 minutes ago.',
    'This pass has expired' => 'This card has expired.',
    'This pass is no longer valid' => 'This card has been cancelled.',
    'No drinks left' => 'No drinks left on this card.',
    'This drink was already confirmed' => 'This drink was already recorded.',
    'This device is not registered' =>
      "This phone isn't registered. Contact the technical operator.",
    'Card not recognized' => "This card isn't recognised.",
    'Recover the previous confirmation first.' =>
      'Last drink not confirmed. Check it before serving anyone else.',
    'No connection' || 'Connection interrupted. Try again.' => 'No connection.',
    'Service unavailable. Try again.' ||
    'Confirmation outcome is unavailable. Try again.' =>
      "The service didn't answer.",
    _ => reason,
  };
}

abstract interface class BartenderBackend {
  Future<GuestCard> lookup(String qr);
  Future<ServedDrink> redeem(String qr);
}

class LiveBackend implements BartenderBackend {
  LiveBackend(
    this.endpoint,
    this.deviceKey, {
    HttpClient? client,
    ConfirmationStore? store,
  }) : _client = client ?? HttpClient(),
       _store = store ?? ConfirmationStore();

  final Uri endpoint;
  final String deviceKey;
  final HttpClient _client;
  final ConfirmationStore _store;
  late final _scope = sha256
      .convert(utf8.encode('$endpoint\n$deviceKey'))
      .toString();
  final _random = Random.secure();
  bool _confirming = false;

  /// Whether the last request reached the service: null until the first one.
  final reachable = ValueNotifier<bool?>(null);

  String _requestId() {
    final bytes = List.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  Future<Map<String, dynamic>> _call(
    String action,
    Map<String, String> body,
  ) async {
    try {
      const timeout = Duration(seconds: 12);
      final request = await _client
          .postUrl(endpoint.resolve(action))
          .timeout(timeout);
      request.followRedirects = false;
      request.headers.contentType = ContentType.json;
      request.headers.set('X-Drink-Pass-Device-Key', deviceKey);
      request.write(jsonEncode(body));
      final response = await request.close().timeout(timeout);
      final text = await response
          .transform(utf8.decoder)
          .join()
          .timeout(timeout);
      if (response.statusCode >= 500 || response.statusCode == 429) {
        throw const CardFailure(
          'Service unavailable. Try again.',
          retryable: true,
        );
      }
      final data = jsonDecode(text);
      if (data is Map<String, dynamic> && data['status'] is String) {
        reachable.value = true;
        return data;
      }
    } on Exception {
      reachable.value = false;
      throw const CardFailure(
        'Connection interrupted. Try again.',
        retryable: true,
      );
    }
    throw const CardFailure('Service unavailable. Try again.', retryable: true);
  }

  CardFailure _refusal(Map<String, dynamic> data) {
    final status = data['status'];
    final next = data['nextDrinkAt'];
    return CardFailure(
      switch (status) {
        'card_expired' => 'This pass has expired',
        'card_voided' => 'This pass is no longer valid',
        'no_drinks_left' => 'No drinks left',
        'cooldown_active' => 'Please wait five minutes between drinks',
        'already_redeemed' => 'This drink was already confirmed',
        'unknown_device' => 'This device is not registered',
        _ => 'Card not recognized',
      },
      nextDrinkAt: status == 'cooldown_active' && next is String
          ? DateTime.tryParse(next)?.toLocal()
          : null,
    );
  }

  @override
  Future<GuestCard> lookup(String qr) async {
    final data = await _call('lookup', {'qr': qr});
    switch (data['status']) {
      case 'eligible':
        final name = data['name'];
        final staffId = data['staffId'];
        final department = data['department'];
        final drinksLeft = data['drinksLeft'];
        if (name is String &&
            (staffId == null || staffId is String) &&
            department is String &&
            (drinksLeft == null || drinksLeft is int)) {
          return GuestCard(
            name,
            staffId as String?,
            department,
            data['cardType'] == 'gold' ? 'Gold · Manager' : 'Blue · Staff',
            drinksLeft as int?,
          );
        }
      case 'card_expired' ||
          'card_voided' ||
          'no_drinks_left' ||
          'cooldown_active' ||
          'invalid_signature' ||
          'card_not_found' ||
          'invalid_request':
        throw _refusal(data);
      case 'unknown_device':
        throw const CardFailure(
          'This device is not registered',
          retryable: true,
        );
    }
    throw const CardFailure('Service unavailable. Try again.', retryable: true);
  }

  Future<ScanQueue> readQueue() async =>
      (await _storage(_store.read)).queue(_scope);

  Future<ScanQueue> queueScan(String qr, DateTime time) => _storage(
    () => _store.update((current) {
      final queue = current.queue(_scope);
      final pending = current.pending;
      if ((pending?.scope == _scope && pending?.qr == qr) ||
          queue.scans.any((scan) => scan.qr == qr)) {
        return (current, queue);
      }
      final updated = queue.withScans([...queue.scans, (qr: qr, time: time)]);
      return (current.withQueue(_scope, updated), updated);
    }),
  );

  Future<ScanQueue> dismissScan(QueuedScan scan) => _storage(
    () => _store.update((current) {
      final queue = current.queue(_scope);
      final updated = queue.withScans(
        queue.scans.where((entry) => entry != scan).toList(),
      );
      return (current.withQueue(_scope, updated), updated);
    }),
  );

  Future<ScanQueue> finishSync(DateTime time) => _storage(
    () => _store.update((current) {
      final updated = ScanQueue(
        scans: current.queue(_scope).scans,
        lastSync: time,
      );
      return (current.withQueue(_scope, updated), updated);
    }),
  );

  @override
  Future<ServedDrink> redeem(String qr) => _confirmation(() async {
    final pending = (
      scope: _scope,
      qr: qr,
      requestId: _requestId(),
      served: null,
    );
    await _storage(
      () => _store.update((current) {
        if (current.pending != null) {
          throw const CardFailure('Recover the previous confirmation first.');
        }
        final queue = current.queue(_scope);
        final updated = queue.withScans(
          queue.scans.where((scan) => scan.qr != qr).toList(),
        );
        return (current.withQueue(_scope, updated).withPending(pending), null);
      }),
    );
    return _submit(pending);
  });

  Future<bool> hasPendingConfirmation() async =>
      (await _storage(_store.read)).pending != null;

  Future<({ScanQueue queue, bool hasPending})> readSession() async {
    final state = await _storage(_store.read);
    return (queue: state.queue(_scope), hasPending: state.pending != null);
  }

  Future<ServedDrink> recoverConfirmation() => _confirmation(() async {
    final pending = (await _storage(_store.read)).pending;
    if (pending == null) {
      throw const CardFailure('There is no saved confirmation.');
    }
    return _submit(pending);
  });

  Future<void> acknowledgeConfirmation() => _confirmation(
    () => _storage(
      () => _store.update((current) {
        if (current.pending?.scope != _scope ||
            current.pending?.served == null) {
          throw const CardFailure('Recover the previous confirmation first.');
        }
        return (current.withPending(null), null);
      }),
    ),
  );

  Future<T> _confirmation<T>(Future<T> Function() action) async {
    if (_confirming) {
      throw const CardFailure('A confirmation is already in progress.');
    }
    _confirming = true;
    try {
      return await action();
    } finally {
      _confirming = false;
    }
  }

  Future<T> _storage<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on CardFailure {
      rethrow;
    } catch (_) {
      throw const CardFailure(
        'Local storage is unavailable. Contact the technical operator if this continues.',
        retryable: true,
      );
    }
  }

  Future<ServedDrink> _submit(PendingConfirmation pending) async {
    if (pending.scope != _scope) {
      throw const CardFailure(
        'Restore the original device configuration with the technical operator to recover this confirmation.',
        retryable: true,
      );
    }
    if (pending.served case final result?) return result;
    final data = await _call('redeem', {
      'qr': pending.qr,
      'requestId': pending.requestId,
    });
    switch (data['status']) {
      case 'accepted':
        final name = data['name'];
        final staffId = data['staffId'];
        final stamp = data['servedAt'];
        final time = stamp is String ? DateTime.tryParse(stamp) : null;
        if (name is String &&
            (staffId == null || staffId is String) &&
            time != null) {
          final result = (
            guest: name,
            staffId: staffId as String?,
            time: time.toLocal(),
          );
          await _storage(
            () => _store.update(
              (current) => (
                current.withPending((
                  scope: pending.scope,
                  qr: pending.qr,
                  requestId: pending.requestId,
                  served: result,
                )),
                null,
              ),
            ),
          );
          return result;
        }
      case 'card_expired' ||
          'card_voided' ||
          'no_drinks_left' ||
          'cooldown_active' ||
          'already_redeemed' ||
          'invalid_signature' ||
          'card_not_found':
        await _storage(
          () => _store.update((current) => (current.withPending(null), null)),
        );
        throw _refusal(data);
      case 'unknown_device' || 'request_conflict':
        throw const CardFailure(
          'Contact the technical operator to recover this confirmation with the original device registration.',
          retryable: true,
        );
    }
    throw const CardFailure(
      'Confirmation outcome is unavailable. Try again.',
      retryable: true,
    );
  }
}

class DemoBackend implements BartenderBackend {
  static const staffCard = 'drink-pass-demo-staff';
  static const managerCard = 'drink-pass-demo-manager';
  final _lastServed = <String, DateTime>{};
  int _remaining = 5;
  bool online = true;

  @override
  Future<GuestCard> lookup(String qr) async {
    if (!online) throw const CardFailure('No connection', retryable: true);
    return switch (qr) {
      staffCard => GuestCard(
        'Alex Kamau',
        'STF-042',
        'Operations',
        'Blue · Staff',
        _remaining,
      ),
      managerCard => const GuestCard(
        'Sam Muli',
        'MGR-001',
        'Management',
        'Gold · Manager',
        null,
      ),
      _ => throw const CardFailure('Card not recognized'),
    };
  }

  @override
  Future<ServedDrink> redeem(String qr) async {
    final guest = await lookup(qr);
    final now = DateTime.now();
    final last = _lastServed[qr];
    if (last != null && now.difference(last) < const Duration(minutes: 5)) {
      throw CardFailure(
        'Please wait five minutes between drinks',
        nextDrinkAt: last.add(const Duration(minutes: 5)),
      );
    }
    if (guest.drinksLeft == 0) throw const CardFailure('No drinks left');
    if (qr == staffCard) _remaining -= 1;
    _lastServed[qr] = now;
    return (guest: guest.name, staffId: guest.staffId, time: now);
  }
}

class DrinkPassApp extends StatelessWidget {
  const DrinkPassApp({
    super.key,
    required this.backend,
    this.scannerBuilder,
    this.launchArtwork,
    this.analytics = const NoAnalytics(),
  });
  final BartenderBackend backend;
  final ScannerBuilder? scannerBuilder;
  final LaunchArtwork? launchArtwork;
  final Analytics analytics;

  Widget _scanner(BuildContext context) => _Bartender(
    backend: backend,
    scannerBuilder: scannerBuilder,
    analytics: analytics,
  );

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: AppTheme.light,
    home: switch (launchArtwork) {
      final artwork? => LaunchGate(artwork: artwork, destination: _scanner),
      null => Builder(builder: _scanner),
    },
  );
}

class _Bartender extends StatefulWidget {
  const _Bartender({
    required this.backend,
    this.scannerBuilder,
    required this.analytics,
  });
  final BartenderBackend backend;
  final ScannerBuilder? scannerBuilder;
  final Analytics analytics;

  @override
  State<_Bartender> createState() => _BartenderState();
}

class _BartenderState extends State<_Bartender> with WidgetsBindingObserver {
  bool _working = false;

  /// Counts runs, so a cancelled one can't change the screen when it ends.
  int _runId = 0;

  /// A card lookup is running. The camera stays on screen with the progress
  /// over it, and the lookup can be cancelled after [cancelAfter].
  bool _lookingUp = false;
  bool _canCancel = false;
  Timer? _cancelTimer;
  static const cancelAfter = Duration(seconds: 3);
  int _cameraAttempt = 0;

  /// Where the scan frame is on screen, so the camera reads codes only
  /// inside it and the torch sits just below it.
  final _frameRect = ValueNotifier<Rect?>(null);
  final _torchRect = ValueNotifier<Rect?>(null);
  bool _cameraFailed = false;
  String _workingLabel = '';
  String? _lastScanned;
  GuestCard? _card;
  ServedDrink? _served;
  CardFailure? _refusal;
  Future<void> Function()? _retry;
  String? _qr;
  bool _pendingConfirmation = false;
  bool _recovering = false;

  ScanQueue _queue = const ScanQueue();
  final _queueResults =
      <QueuedScan, ({GuestCard? card, CardFailure? refusal})>{};
  bool _showQueue = false;
  // The camera reads a card many times a second. A saved card that stays in
  // view is ignored until it has been out of view for [holdFor].
  ({String qr, DateTime seen})? _heldCard;
  static const holdFor = Duration(seconds: 3);
  bool _offline = false;
  bool _syncing = false;
  String? _syncError;
  bool _syncAgain = false;
  int _foregroundSession = 0;
  Timer? _syncTimer;

  // A recorded drink, or a scan saved without a check, shows as a toast over
  // the next screen.
  _ToastMessage? _toast;
  int _toastId = 0;
  Timer? _toastTimer;
  static const toastFor = Duration(seconds: 4);
  static const savedToastFor = Duration(seconds: 3);
  // The app only learns the network is back by trying a request, so retry
  // saved scans often. With nothing saved, a tick makes no request.
  static const syncEvery = Duration(seconds: 30);
  ({String guest, DateTime time})? _lastDrink;

  // Time the bartender spends on the Verify screen.
  final _verifyTimer = Stopwatch();

  void _track(String event, [Map<String, Object> properties = const {}]) =>
      widget.analytics.track(event, properties);

  LiveBackend? get _live => switch (widget.backend) {
    final LiveBackend live => live,
    _ => null,
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_live case final live?) {
      live.reachable.addListener(_rebuild);
      _run(() async {
        await _refreshQueueAndConfirmation(live);
        unawaited(_syncQueue());
      });
      _startSyncTimer();
    }
  }

  @override
  void dispose() {
    _live?.reachable.removeListener(_rebuild);
    WidgetsBinding.instance.removeObserver(this);
    _syncTimer?.cancel();
    _toastTimer?.cancel();
    _cancelTimer?.cancel();
    _frameRect.dispose();
    _torchRect.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The permission prompt takes the app out of the foreground. The scanner
    // does not restart by itself once it has failed, so retry it here.
    if (state == AppLifecycleState.resumed && _cameraFailed) _retryCamera();
    if (_live == null) return;
    if (state == AppLifecycleState.resumed) {
      _startSyncTimer();
      if (_syncing) {
        _syncAgain = true;
      } else {
        _syncQueue();
      }
    } else {
      _foregroundSession++;
      _syncTimer?.cancel();
    }
  }

  void _retryCamera() => setState(() {
    _cameraFailed = false;
    _cameraAttempt++;
  });

  void _rebuild() {
    if (mounted) setState(() {});
  }

  bool get _foreground {
    final state = WidgetsBinding.instance.lifecycleState;
    return mounted && (state == null || state == AppLifecycleState.resumed);
  }

  void _startSyncTimer() {
    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(syncEvery, (_) => _syncQueue());
  }

  Future<void> _syncQueue() async {
    final live = _live;
    if (live == null || !_foreground || _syncing || _queue.scans.isEmpty) {
      return;
    }
    final session = _foregroundSession;
    final scans = _queue.scans;
    final timer = Stopwatch()..start();
    setState(() {
      _syncing = true;
      _syncError = null;
    });
    try {
      for (final scan in scans) {
        if (!_foreground || session != _foregroundSession) return;
        if (!_queue.scans.contains(scan)) continue;
        GuestCard? card;
        CardFailure? refusal;
        try {
          card = await live.lookup(scan.qr);
        } on CardFailure catch (failure) {
          if (failure.retryable) {
            if (mounted) setState(() => _offline = true);
            rethrow;
          }
          refusal = failure;
        }
        if (!mounted) return;
        setState(() {
          _offline = false;
          if (_queue.scans.contains(scan)) {
            _queueResults[scan] = (card: card, refusal: refusal);
          }
        });
      }
      if (!_foreground || session != _foregroundSession) return;
      final updated = await live.finishSync(DateTime.now());
      _track('queue_synced', {
        'result': 'ok',
        'scans': scans.length,
        'duration_ms': timer.elapsedMilliseconds,
      });
      if (mounted) {
        setState(
          () => _queue = ScanQueue(
            scans: _queue.scans,
            lastSync: updated.lastSync,
          ),
        );
      }
    } on CardFailure catch (failure) {
      _track('queue_synced', {
        'result': 'failed',
        'reason': failure.reason,
        'scans': scans.length,
        'duration_ms': timer.elapsedMilliseconds,
      });
      if (mounted) setState(() => _syncError = failure.reason);
    } finally {
      if (mounted) {
        setState(() => _syncing = false);
        final retryOnResume = _syncAgain;
        _syncAgain = false;
        if (retryOnResume) unawaited(_syncQueue());
      }
    }
  }

  Future<void> _run(
    Future<void> Function() action, {
    String label = 'Please wait…',
    bool lookup = false,
  }) async {
    if (_working) return;
    final run = ++_runId;
    setState(() {
      _working = true;
      _workingLabel = label;
      _lookingUp = lookup;
      _canCancel = false;
      _refusal = null;
      _retry = null;
    });
    _cancelTimer?.cancel();
    if (lookup) {
      _cancelTimer = Timer(cancelAfter, () {
        if (mounted && run == _runId) setState(() => _canCancel = true);
      });
    }
    try {
      await action();
    } on CardFailure catch (failure) {
      if (!mounted || run != _runId) return;
      // Apple's error haptic for "do not serve".
      if (!failure.retryable) HapticFeedback.errorNotification();
      setState(() {
        _refusal = failure;
        _retry = failure.retryable
            ? () => _run(action, label: label, lookup: lookup)
            : null;
      });
    } finally {
      if (run == _runId) {
        _cancelTimer?.cancel();
        if (mounted) {
          setState(() {
            _working = false;
            _lookingUp = false;
          });
        }
      }
    }
  }

  /// Drops a slow lookup. Whatever it returns later is ignored, and the
  /// camera is ready for the next card.
  void _cancelLookup() {
    if (!_lookingUp) return;
    _track('card_check_cancelled', {});
    _cancelTimer?.cancel();
    setState(() {
      _runId++;
      _working = false;
      _lookingUp = false;
    });
  }

  Future<void> _scan(String qr) async {
    final time = DateTime.now();
    // A card already waiting to sync needs no storage or network work, so
    // answer it here without the spinner. The spinner replaces the scanner,
    // which restarts the camera and made a held card flicker.
    if (_live != null && _queue.scans.any((scan) => scan.qr == qr)) {
      final held = _heldCard;
      _heldCard = (qr: qr, seen: time);
      if (held != null &&
          held.qr == qr &&
          time.difference(held.seen) < holdFor) {
        return;
      }
      _track('scan_already_saved', {'queue_size': _queue.scans.length});
      setState(() {
        _lastScanned = qr;
        _refusal = null;
        _retry = null;
      });
      _showSaved(already: true);
      return;
    }
    _lastScanned = qr;
    return _run(lookup: true, () async {
      final run = _runId;
      final live = _live;
      if (live != null &&
          (_offline ||
              _pendingConfirmation ||
              _queue.scans.any((scan) => scan.qr == qr))) {
        await _saveScan(
          live,
          qr,
          time,
          reason: _offline
              ? 'offline'
              : _pendingConfirmation
              ? 'confirmation_pending'
              : 'already_queued',
        );
        return;
      }
      final timer = Stopwatch()..start();
      var noDrinksLeft = false;
      try {
        final found = await widget.backend.lookup(qr);
        // Cancelled while waiting: drop the answer.
        if (run != _runId) return;
        _track('card_checked', {
          'result': 'ok',
          'duration_ms': timer.elapsedMilliseconds,
          'guest_type': found.isManager ? 'manager' : 'staff',
          if (found.drinksLeft case final left?) 'drinks_left': left,
        });
        if (mounted)
          setState(() {
            _qr = qr;
            _card = found;
            _verifyTimer
              ..reset()
              ..start();
          });
        // No Verify screen with a dead Confirm button: a card with no drinks
        // left is a refusal like any other.
        if (found.drinksLeft == 0) noDrinksLeft = true;
      } on CardFailure catch (failure) {
        if (run != _runId) return;
        _track('card_checked', {
          'result': failure.retryable ? 'offline' : 'refused',
          'reason': failure.reason,
          'duration_ms': timer.elapsedMilliseconds,
        });
        if (!failure.retryable || live == null) rethrow;
        if (mounted) setState(() => _offline = true);
        await _saveScan(live, qr, time, reason: 'offline');
      }
      if (noDrinksLeft) throw const CardFailure('No drinks left');
    }, label: 'Checking card…');
  }

  Future<void> _saveScan(
    LiveBackend live,
    String qr,
    DateTime time, {
    required String reason,
  }) async {
    final queue = await live.queueScan(qr, time);
    _track('scan_saved_for_sync', {
      'reason': reason,
      'queue_size': queue.scans.length,
    });
    if (!mounted) return;
    setState(() {
      _queue = queue;
      _heldCard = (qr: qr, seen: DateTime.now());
      _showQueue = false;
    });
    if (queue.scans.any((scan) => scan.qr == qr)) _showSaved(already: false);
  }

  Future<void> _confirm() => _run(() async {
    final live = _live;
    final left = _card?.drinksLeft;
    final timer = Stopwatch()..start();
    try {
      final ServedDrink result;
      try {
        result = await widget.backend.redeem(_qr!);
      } on CardFailure catch (failure) {
        _track('drink_confirm_failed', {
          'reason': failure.reason,
          'retryable': failure.retryable,
          'duration_ms': timer.elapsedMilliseconds,
        });
        rethrow;
      }
      _track('drink_confirmed', {
        'duration_ms': timer.elapsedMilliseconds,
        'verify_ms': _verifyTimer.elapsedMilliseconds,
        'from_queue': _showQueue,
      });
      if (!mounted) return;
      setState(() => _served = result);
      // The drink is recorded, so clear the saved confirmation and go
      // straight back to scanning. If that fails, the full result screen
      // stays up and the bartender acknowledges it by hand.
      if (live != null) {
        try {
          await live.acknowledgeConfirmation();
        } on CardFailure {
          return;
        }
        if (!mounted) return;
      }
      _showToast(result, left == null ? null : max(0, left - 1));
      _next();
    } finally {
      if (live != null) await _refreshQueueAndConfirmation(live);
    }
  }, label: "Recording drink — don't serve yet");

  Future<void> _refreshQueueAndConfirmation(LiveBackend live) async {
    final session = await live.readSession();
    if (mounted) {
      setState(() {
        _pendingConfirmation = session.hasPending;
        _queue = session.queue;
        _queueResults.removeWhere((scan, _) => !_queue.scans.contains(scan));
      });
    }
  }

  Future<void> _recover(LiveBackend backend) => _run(() async {
    _recovering = true;
    try {
      final ServedDrink result;
      try {
        result = await backend.recoverConfirmation();
      } on CardFailure catch (failure) {
        _track('confirmation_recovered', {
          'result': 'failed',
          'reason': failure.reason,
        });
        rethrow;
      }
      _track('confirmation_recovered', {'result': 'ok'});
      if (mounted) setState(() => _served = result);
    } finally {
      await _refreshQueueAndConfirmation(backend);
    }
  }, label: 'Checking saved confirmation…');

  void _acknowledge() {
    final backend = _live;
    if (_served != null && backend != null) {
      _run(() async {
        await backend.acknowledgeConfirmation();
        if (!mounted) return;
        _pendingConfirmation = false;
        if (_served case final served?) {
          _lastDrink = (guest: served.guest, time: served.time);
        }
        _next();
      });
    } else {
      _next();
    }
  }

  void _showToast(ServedDrink served, int? drinksLeft) {
    HapticFeedback.successNotification();
    _toastTimer?.cancel();
    _toastTimer = Timer(toastFor, _hideToast);
    setState(() {
      _lastDrink = (guest: served.guest, time: served.time);
      _toast = _DrinkRecorded(served, drinksLeft);
      _toastId++;
    });
  }

  /// Amber: the scan is waiting, so the guest must not be served yet.
  void _showSaved({required bool already}) {
    // A card scanned again on purpose gets a firmer tap than a new save.
    already
        ? HapticFeedback.heavyImpact()
        : HapticFeedback.warningNotification();
    _toastTimer?.cancel();
    _toastTimer = Timer(savedToastFor, _hideToast);
    setState(() {
      _toast = _ScanSaved(already: already);
      _toastId++;
    });
  }

  void _hideToast() {
    _toastTimer?.cancel();
    if (mounted) setState(() => _toast = null);
  }

  void _next() => setState(() {
    _qr = null;
    _card = null;
    _served = null;
    _refusal = null;
    _retry = null;
    _recovering = false;
  });

  void _showGuest(QueuedScan scan, GuestCard card) {
    if (card.drinksLeft == 0) HapticFeedback.errorNotification();
    setState(() {
      _qr = scan.qr;
      _card = card;
      if (card.drinksLeft == 0) _refusal = const CardFailure('No drinks left');
      _verifyTimer
        ..reset()
        ..start();
    });
  }

  Future<void> _dismiss(LiveBackend live, QueuedScan scan) => _run(() async {
    final queue = await live.dismissScan(scan);
    _track('queued_scan_dismissed', {'queue_size': queue.scans.length});
    if (mounted)
      setState(() {
        _queue = queue;
        _queueResults.remove(scan);
      });
  });

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final topInset = MediaQuery.viewPaddingOf(context).top;
    // On an iPhone with a Dynamic Island the toast grows out of the island.
    // Flutter can't ask for the island, so this goes by the top inset:
    // island phones have 51 pt or more in portrait, notched ones less.
    final island =
        !reduceMotion &&
        Theme.of(context).platform == TargetPlatform.iOS &&
        topInset >= 51;
    const toastGap = 8.0;
    // Dark status bar icons on the light screens; the camera screen sets
    // light ones for itself.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Stack(
        children: [
          _screen(context),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, toastGap, 16, 0),
                child: AnimatedSwitcher(
                  duration: Duration(milliseconds: island ? 520 : 280),
                  reverseDuration: Duration(milliseconds: island ? 360 : 280),
                  switchInCurve: island
                      ? Curves.easeOutCubic
                      : Curves.easeOutBack,
                  switchOutCurve: Curves.easeIn,
                  // With Reduce Motion on, the toast fades instead of moving.
                  transitionBuilder: (child, animation) => reduceMotion
                      ? FadeTransition(opacity: animation, child: child)
                      : island
                      ? _IslandMorph(
                          animation: animation,
                          // From the toast's top edge up to the island's.
                          rise: topInset + toastGap - _IslandMorph.islandTop,
                          child: child,
                        )
                      : SlideTransition(
                          position: Tween(
                            begin: const Offset(0, -1.3),
                            end: Offset.zero,
                          ).animate(animation),
                          child: FadeTransition(
                            opacity: animation,
                            child: child,
                          ),
                        ),
                  child: switch (_toast) {
                    final toast? => _Toast(
                      key: ValueKey(_toastId),
                      message: toast,
                      onDismiss: _hideToast,
                    ),
                    null => const SizedBox.shrink(),
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _screen(BuildContext context) {
    if (_working && _lookingUp) return _scannerScreen(context);
    if (_working) {
      // Dark like the scanner it replaces, so the scan loop doesn't flash
      // white.
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Theme(
          data: AppTheme.dark,
          child: Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 16,
                children: [
                  const CircularProgressIndicator(),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      _workingLabel,
                      textAlign: TextAlign.center,
                      style: AppType.label.copyWith(color: Palette.white),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    if (_served != null || _refusal != null) return _result(context);
    if (_card case final card?) return _confirmScreen(card);
    if (_showQueue) return _queueScreen(context, _live!);
    return _scannerScreen(context);
  }

  // The camera is the home screen, so the bartender returns to it after
  // every guest without an extra tap.
  Widget _scannerScreen(BuildContext context) {
    final live = _live;
    // The sheet shows only when there is something to act on.
    final showSheet =
        (live != null && (_pendingConfirmation || _queue.scans.isNotEmpty)) ||
        widget.backend is DemoBackend;
    // Light status bar icons over the dark camera screen.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Theme(
        data: AppTheme.dark,
        child: Scaffold(
          body: Stack(
            fit: StackFit.expand,
            children: [
              _ScannerView(
                builder: widget.scannerBuilder ?? _camera,
                onScanned: _scan,
                ignoreQr: _lastScanned,
              ),
              // Keeps the white header readable over a bright camera feed.
              const IgnorePointer(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0xb3000000), Color(0x00000000)],
                      ),
                    ),
                    child: SizedBox(height: 220, width: double.infinity),
                  ),
                ),
              ),
              // Status at the top, the sheet at the bottom, and the frame
              // and torch in the space between, so the sheet never covers
              // them.
              // The camera needs most of a small screen, so text over it
              // grows to 150% at most. Every other screen follows the
              // phone's full text size.
              MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.5,
                child: CustomMultiChildLayout(
                  delegate: _ScannerLayout(),
                  children: [
                    LayoutId(
                      id: _ScannerSlot.top,
                      child: SafeArea(
                        bottom: false,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
                          // The toast covers this area, so it fades out while
                          // one shows rather than peeking out underneath it.
                          child: AnimatedOpacity(
                            opacity: _toast == null ? 1 : 0,
                            duration: const Duration(milliseconds: 200),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [_statusStrip(opensQueue: true)],
                            ),
                          ),
                        ),
                      ),
                    ),
                    LayoutId(
                      id: _ScannerSlot.frame,
                      child: IgnorePointer(
                        child: Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _ReportRect(
                                  onRect: (rect) {
                                    if (_frameRect.value != rect) {
                                      _frameRect.value = rect;
                                    }
                                  },
                                  child: SvgPicture.asset(
                                    'assets/scanner-guide.svg',
                                    key: const ValueKey('scan-frame'),
                                    width: _ScannerLayout.frameSize,
                                    height: _ScannerLayout.frameSize,
                                  ),
                                ),
                                const SizedBox(height: 14),
                                ConstrainedBox(
                                  // Wraps rather than widening the column,
                                  // which would shrink the frame.
                                  constraints: const BoxConstraints(
                                    maxWidth: 300,
                                  ),
                                  child: Text(
                                    'Hold the QR code inside the frame',
                                    textAlign: TextAlign.center,
                                    style: AppType.label.copyWith(
                                      color: Colors.white,
                                      shadows: [
                                        Shadow(
                                          color: Color(0xcc000000),
                                          blurRadius: 8,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: _ScannerLayout.torchGap),
                                // The camera draws the torch button here.
                                _ReportRect(
                                  onRect: (rect) {
                                    if (_torchRect.value != rect)
                                      _torchRect.value = rect;
                                  },
                                  child: const SizedBox(
                                    key: ValueKey('torch-slot'),
                                    height: _ScannerLayout.torchHeight,
                                    width: 140,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (showSheet)
                      LayoutId(
                        id: _ScannerSlot.sheet,
                        // A floating card, inset from the edges, so the camera
                        // shows around it.
                        child: SafeArea(
                          top: false,
                          minimum: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                          child: DecoratedBox(
                            key: const ValueKey('scanner-sheet'),
                            decoration: BoxDecoration(
                              color: Palette.raised,
                              borderRadius: BorderRadius.circular(Radii.sheet),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x40000000),
                                  blurRadius: 24,
                                  offset: Offset(0, 8),
                                ),
                              ],
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(Radii.sheet),
                              // Scrolls when there is more than fits above it.
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.all(20),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    // Anything waiting on the bartender comes
                                    // first.
                                    if (live != null &&
                                        _pendingConfirmation) ...[
                                      _recoveryAction(live),
                                      const SizedBox(height: 12),
                                    ],
                                    if (live != null &&
                                        _queue.scans.isNotEmpty) ...[
                                      _waitingBanner(),
                                      const SizedBox(height: 12),
                                    ],
                                    if (widget.backend is DemoBackend)
                                      AppButton(
                                        onPressed: () =>
                                            _scan(DemoBackend.staffCard),
                                        child: const Text('Use sample card'),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              // A lookup shows over the camera instead of replacing it, so
              // the camera doesn't restart for every card.
              if (_lookingUp)
                Positioned.fill(
                  child: ColoredBox(
                    color: const Color(0xb3000000),
                    child: SafeArea(
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 16,
                            children: [
                              const CircularProgressIndicator(),
                              Semantics(
                                liveRegion: true,
                                child: Text(
                                  _workingLabel,
                                  textAlign: TextAlign.center,
                                  style: AppType.label.copyWith(
                                    color: Palette.white,
                                  ),
                                ),
                              ),
                              // A slow network can take 30 s or more, so
                              // the bartender can give up and scan again.
                              Visibility(
                                visible: _canCancel,
                                maintainSize: true,
                                maintainAnimation: true,
                                maintainState: true,
                                child: AppButton(
                                  expand: false,
                                  onPressed: _cancelLookup,
                                  child: const Text('Cancel'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusStrip({bool opensQueue = false}) {
    final live = _live;
    final waiting = _queue.scans.length;
    final ({String label, Color dot}) status;
    if (live == null) {
      status = (label: 'Demo · drinks are simulated', dot: Palette.subtle);
    } else {
      final unchecked = _uncheckedCount;
      final suffix = waiting == 0
          ? ''
          : unchecked == 0
          ? ' · $waiting waiting'
          : ' · $unchecked not checked';
      status = _pendingConfirmation
          ? (label: 'Last drink not confirmed$suffix', dot: Palette.amber)
          : _syncing
          ? (label: 'Syncing…$suffix', dot: Palette.syncing)
          : _offline || live.reachable.value == false
          ? (label: 'Offline$suffix', dot: Palette.offline)
          : live.reachable.value == true
          ? (label: 'Online$suffix', dot: Palette.online)
          : (label: 'Connection not checked yet$suffix', dot: Palette.subtle);
    }
    final localizations = MaterialLocalizations.of(context);
    return _StatusStrip(
      label: status.label,
      dot: status.dot,
      // Stays after the toast goes, so a missed toast can be checked.
      detail: switch (_lastDrink) {
        final last? =>
          'Last served: ${last.guest} · '
              '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(last.time))}',
        null => null,
      },
      onTap: live != null && opensQueue
          ? () => setState(() => _showQueue = true)
          : null,
    );
  }

  // Full width and 52 tall, like the other buttons on the scanner card.
  /// A drink whose confirmation never came back blocks every other drink,
  /// so it is the loudest thing wherever it shows.
  Widget _recoveryAction(LiveBackend live) => Theme(
    data: AppTheme.field(Palette.amber),
    child: Builder(
      builder: (context) {
        final text = Theme.of(context).textTheme;
        return DecoratedBox(
          decoration: BoxDecoration(
            color: Palette.amber,
            borderRadius: BorderRadius.circular(Radii.card),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  spacing: 10,
                  children: [
                    const Icon(Icons.sync_problem, color: Palette.black),
                    Expanded(
                      child: Text(
                        'Last drink not confirmed',
                        style: text.titleLarge,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Check it before serving anyone else.',
                  style: text.bodyLarge,
                ),
                const SizedBox(height: 12),
                AppButton(
                  tone: AppButtonTone.inverse,
                  onPressed: () => _recover(live),
                  child: const Text('Check last drink'),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );

  /// Scans saved while offline. Opens the queue.
  Widget _waitingBanner() {
    final waiting = _queue.scans.length;
    final unchecked = _uncheckedCount;
    final label = unchecked == 0
        ? (waiting == 1 ? '1 waiting guest' : '$waiting waiting guests')
        : unchecked == 1
        ? '1 guest not checked yet'
        : '$unchecked guests not checked yet';
    return Semantics(
      button: true,
      child: Material(
        color: Palette.amber,
        borderRadius: BorderRadius.circular(Radii.banner),
        child: InkWell(
          onTap: () => setState(() => _showQueue = true),
          borderRadius: BorderRadius.circular(Radii.banner),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
              child: Row(
                spacing: 10,
                children: [
                  const Icon(Icons.schedule, color: Palette.black),
                  Expanded(
                    child: Text(
                      label,
                      style: AppType.label.copyWith(
                        color: Palette.black,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const Icon(Icons.chevron_right, color: Palette.black),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _queueScreen(BuildContext context, LiveBackend live) {
    final localization = MaterialLocalizations.of(context);
    final now = DateTime.now();
    // A one-night event needs only the time, and how long the guest has
    // been waiting.
    String when(DateTime time) {
      final clock = localization.formatTimeOfDay(TimeOfDay.fromDateTime(time));
      final minutes = now.difference(time).inMinutes;
      return minutes < 1 ? '$clock · just now' : '$clock · $minutes min ago';
    }

    final lastSync = _queue.lastSync;
    final unchecked = _uncheckedCount;
    return _Page(
      status: _statusStrip(),
      heading: 'Waiting guests (${_queue.scans.length})',
      body: [
        Text(
          lastSync == null
              ? 'Not checked with the service yet'
              : 'Last checked ${when(lastSync)}',
          style: const TextStyle(color: Palette.muted),
        ),
        const SizedBox(height: 16),
        if (_syncing) ...[
          const LinearProgressIndicator(),
          const SizedBox(height: 12),
        ],
        if (_syncError case final error?) ...[
          Semantics(
            liveRegion: true,
            child: Text(
              CardFailure(error).said,
              style: const TextStyle(color: Palette.danger),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (_pendingConfirmation) ...[
          _recoveryAction(live),
          const SizedBox(height: 12),
        ],
        for (final (index, scan) in _queue.scans.indexed) ...[
          _QueueRow(
            number: index + 1,
            when: when(scan.time),
            result: _queueResults[scan],
            onVerify: _pendingConfirmation
                ? null
                : (card) => _showGuest(scan, card),
            onRemove: () => _dismiss(live, scan),
          ),
          const SizedBox(height: 12),
        ],
      ],
      actions: [
        AppButton(
          // The main action only while some guests are still unchecked.
          tone: unchecked > 0 ? AppButtonTone.primary : AppButtonTone.secondary,
          onPressed: _syncing || _queue.scans.isEmpty ? null : _syncQueue,
          child: const Text('Check now'),
        ),
        const SizedBox(height: 10),
        AppButton(
          onPressed: () => setState(() => _showQueue = false),
          child: const Text('Back to scanner'),
        ),
      ],
    );
  }

  /// Saved scans the service has not looked at yet.
  int get _uncheckedCount =>
      _queue.scans.where((scan) => _queueResults[scan] == null).length;

  Widget _camera(BuildContext context, ValueChanged<String> onScanned) {
    return _CameraView(
      key: ValueKey(_cameraAttempt),
      torch: _torchRect,
      builder: (context, controller) => ValueListenableBuilder(
        valueListenable: _frameRect,
        builder: (context, frame, _) => MobileScanner(
          controller: controller,
          // The camera fills the screen, so the frame's screen position is
          // its position in the camera view.
          scanWindow: frame,
          onDetect: (capture) {
            for (final barcode in capture.barcodes) {
              final raw = barcode.rawValue;
              if (barcode.format == BarcodeFormat.qrCode &&
                  raw != null &&
                  raw.isNotEmpty) {
                onScanned(raw);
                return;
              }
            }
          },
          errorBuilder: (context, error) {
            if (!_cameraFailed) {
              _track('camera_failed', {'error': error.errorCode.name});
            }
            _cameraFailed = true;
            return Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 12,
                  children: [
                    const Text(
                      'Camera unavailable. Check camera permission and try again.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white),
                    ),
                    AppButton(
                      tone: AppButtonTone.glass,
                      height: 44,
                      expand: false,
                      onPressed: _retryCamera,
                      child: const Text('Try again'),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _confirmScreen(GuestCard card) {
    final drinksLeft = card.drinksLeft;
    // The band is the colour of the printed card, so the bartender can match
    // it at arm's length. Text colours follow the colour rules.
    final (band, bandInk, bandLabel) = card.isManager
        ? (Palette.manager, Palette.black, 'MANAGER · GOLD CARD')
        : (Palette.staff, Palette.white, 'STAFF · BLUE CARD');

    return Theme(
      data: AppTheme.dark,
      child: _Page(
        status: _statusStrip(),
        body: [
          Text(
            'Match the name and card colour to the card in hand.',
            style: AppType.secondary.copyWith(color: Palette.mutedOnDark),
          ),
          const SizedBox(height: 16),
          ClipRRect(
            borderRadius: BorderRadius.circular(Radii.card),
            child: ColoredBox(
              color: Palette.raised,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    label: card.type,
                    excludeSemantics: true,
                    child: ColoredBox(
                      color: band,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 56),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 12,
                          ),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              bandLabel,
                              style: AppType.secondary.copyWith(
                                color: bandInk,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.8,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 18, 18, 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          card.name,
                          style: AppType.name.copyWith(color: Palette.white),
                        ),
                        if (card.staffId case final id?) ...[
                          const SizedBox(height: 10),
                          Text(
                            'Staff ID $id',
                            style: AppType.subtitle.copyWith(
                              color: Palette.white,
                            ),
                          ),
                        ],
                        const SizedBox(height: 6),
                        Text(
                          card.department,
                          style: AppType.body.copyWith(
                            color: Palette.mutedOnDark,
                          ),
                        ),
                        const SizedBox(height: 18),
                        const Divider(height: 1, color: Palette.raisedFill),
                        const SizedBox(height: 14),
                        _DrinksLeft(drinksLeft),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        actions: [
          AppButton(
            tone: AppButtonTone.primary,
            height: 56,
            onPressed: _pendingConfirmation ? null : _confirm,
            child: const Text('Confirm drink'),
          ),
          const SizedBox(height: 10),
          AppButton(
            onPressed: _next,
            child: Text(_showQueue ? 'Back to list' : 'Cancel'),
          ),
        ],
      ),
    );
  }

  Widget _result(BuildContext context) {
    final refusal = _refusal;
    final served = refusal == null ? _served : null;
    final live = _live;
    final recover =
        refusal != null &&
        _served == null &&
        _pendingConfirmation &&
        live != null;
    final unsure = refusal != null && (refusal.retryable || recover);
    final localizations = MaterialLocalizations.of(context);
    // The whole screen is the answer, readable from across the bar.
    // Green: serve. Amber: not checked yet. Red: don't serve.
    final (fill, icon) = served != null
        ? (Palette.success, Icons.check)
        : unsure
        ? (Palette.amber, Icons.wifi_off)
        : (Palette.danger, Icons.close);
    final headline = served != null
        ? 'Drink recorded'
        : recover
        ? 'Drink not recorded yet'
        : unsure
        ? 'Not checked yet'
        : "Don't serve";
    // Only a firm cooldown refusal from a server that sends the time.
    final next = unsure ? null : refusal?.nextDrinkAt;
    final reason = switch (refusal) {
      null => null,
      _ when recover =>
        "The connection dropped. Don't serve until this is checked.",
      final refusal when unsure =>
        "${refusal.said} Don't serve until the card is checked.",
      final refusal => refusal.said,
    };
    // The refusal may come at Confirm, when the guest is already known.
    final guest = switch ((served, _card)) {
      (final served?, _) => (name: served.guest, id: served.staffId),
      (null, final card?) => (name: card.name, id: card.staffId),
      _ => null,
    };
    final scanAgain = _showQueue ? 'Back to list' : 'Scan next';
    return Theme(
      data: AppTheme.field(fill),
      child: Builder(
        builder: (context) {
          final text = Theme.of(context).textTheme;
          return _Page(
            status: _statusStrip(),
            body: [
              Semantics(
                liveRegion: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 8),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: text.displaySmall!.color,
                        shape: BoxShape.circle,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Icon(icon, color: fill, size: 56),
                      ),
                    ),
                    const SizedBox(height: 24),
                    Text(headline, style: text.displaySmall),
                    if (reason != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        reason,
                        style: text.titleLarge!.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                    if (next != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        'Next drink from '
                        '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(next))}',
                        style: text.titleLarge!.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                    if (guest != null) ...[
                      const SizedBox(height: 28),
                      Text(guest.name, style: text.headlineSmall),
                      if (guest.id case final id?)
                        Text('Staff ID $id', style: text.bodyLarge),
                    ],
                    if (served != null) ...[
                      Text(
                        'Scanned ${_recovering ? '${localizations.formatShortDate(served.time)} · ' : ''}'
                        '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(served.time))}',
                        style: text.bodyLarge,
                      ),
                      if (_recovering) ...[
                        const SizedBox(height: 16),
                        Text(
                          'Check whether this drink was already handed over before serving.',
                          style: text.titleLarge,
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ],
            actions: [
              AppButton(
                tone: AppButtonTone.inverse,
                height: 56,
                onPressed: recover
                    ? () => _recover(live)
                    : _retry ?? _acknowledge,
                child: Text(
                  recover
                      ? 'Check last drink'
                      : _retry != null
                      ? 'Try again'
                      : served != null && _recovering
                      ? (_showQueue
                            ? 'Done — back to list'
                            : 'Done — scan next')
                      : scanAgain,
                ),
              ),
              // Not checked yet always has a way out.
              if (unsure) ...[
                const SizedBox(height: 10),
                AppButton(
                  onPressed: () {
                    if (recover) _showQueue = false;
                    _next();
                  },
                  child: Text(recover ? 'Scan next' : scanAgain),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// Owns the camera so the bartender can switch on the phone's light.
///
/// The scanner only follows app pauses and resumes by itself when it owns
/// the controller, so this widget does that here instead.
class _CameraView extends StatefulWidget {
  const _CameraView({super.key, required this.torch, required this.builder});

  /// Where the scanner leaves room for the torch button.
  final ValueListenable<Rect?> torch;
  final Widget Function(BuildContext, MobileScannerController) builder;

  @override
  State<_CameraView> createState() => _CameraViewState();
}

class _CameraViewState extends State<_CameraView> with WidgetsBindingObserver {
  final _controller = MobileScannerController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_controller.value.hasCameraPermission) return;
    switch (state) {
      case AppLifecycleState.resumed:
        unawaited(_controller.start());
      case AppLifecycleState.inactive:
        unawaited(_controller.stop());
      case _:
        break;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      widget.builder(context, _controller),
      // Sits in the slot the scanner leaves just below the frame.
      ValueListenableBuilder<Rect?>(
        valueListenable: widget.torch,
        builder: (context, slot, torch) => slot == null
            ? const SizedBox.shrink()
            : Positioned(
                top: slot.top,
                left: 0,
                right: 0,
                height: slot.height,
                child: Center(child: torch),
              ),
        child: ValueListenableBuilder(
          valueListenable: _controller,
          builder: (context, state, _) {
            if (!state.isRunning ||
                state.torchState == TorchState.unavailable) {
              return const SizedBox.shrink();
            }
            final on = state.torchState == TorchState.on;
            return AppButton(
              tone: AppButtonTone.glass,
              height: _ScannerLayout.torchHeight,
              expand: false,
              onPressed: () => unawaited(_controller.toggleTorch()),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  Icon(on ? Icons.flashlight_off : Icons.flashlight_on),
                  Text(on ? 'Light off' : 'Light'),
                ],
              ),
            );
          },
        ),
      ),
    ],
  );
}

enum _ScannerSlot { top, frame, sheet }

/// Gives the frame and torch the space they need first. The sheet gets what
/// is left below them, but never less than [sheetFloor], and scrolls if its
/// content is taller. On a very small screen the frame shrinks instead.
class _ScannerLayout extends MultiChildLayoutDelegate {
  _ScannerLayout();

  static const frameSize = 224.0;
  static const torchGap = 12.0;
  static const torchHeight = 48.0;
  // The frame, the line under it, the torch and some air.
  static const _frameSpace = frameSize + 14 + 40 + torchGap + torchHeight + 24;
  static const sheetFloor = 180.0;

  @override
  void performLayout(Size size) {
    final width = BoxConstraints.tightFor(width: size.width);
    final top = layoutChild(
      _ScannerSlot.top,
      width.copyWith(maxHeight: size.height),
    );
    positionChild(_ScannerSlot.top, Offset.zero);
    var sheet = Size.zero;
    if (hasChild(_ScannerSlot.sheet)) {
      sheet = layoutChild(
        _ScannerSlot.sheet,
        width.copyWith(
          maxHeight: max(sheetFloor, size.height - top.height - _frameSpace),
        ),
      );
      positionChild(_ScannerSlot.sheet, Offset(0, size.height - sheet.height));
    }
    layoutChild(
      _ScannerSlot.frame,
      BoxConstraints.tight(
        Size(size.width, max(0.0, size.height - top.height - sheet.height)),
      ),
    );
    positionChild(_ScannerSlot.frame, Offset(0, top.height));
  }

  @override
  bool shouldRelayout(_ScannerLayout oldDelegate) => false;
}

/// Reports where its child was painted, in screen coordinates.
class _ReportRect extends SingleChildRenderObjectWidget {
  const _ReportRect({required this.onRect, super.child});

  final ValueChanged<Rect> onRect;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderReportRect(onRect);

  @override
  void updateRenderObject(BuildContext context, _RenderReportRect render) =>
      render.onRect = onRect;
}

class _RenderReportRect extends RenderProxyBox {
  _RenderReportRect(this.onRect);

  ValueChanged<Rect> onRect;

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (attached && hasSize) onRect(localToGlobal(Offset.zero) & size);
    });
  }
}

/// Grows a toast out of the Dynamic Island, the way iOS live activities
/// expand: a black pill the size of the island stretches and drops into
/// the toast's place, then its colour and content fade in.
class _IslandMorph extends StatelessWidget {
  const _IslandMorph({
    required this.animation,
    required this.rise,
    required this.child,
  });

  // The island on iPhone 14 Pro and later, in points.
  static const islandTop = 11.0;
  static const islandSize = Size(126, 37);

  final Animation<double> animation;

  /// How far above its resting place the toast starts.
  final double rise;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: animation,
    child: child,
    builder: (context, child) {
      final t = animation.value;
      if (t >= 1) return child!;
      // The black covering lifts in the second half, so the content
      // appears once the shape has mostly grown.
      final cover =
          1 - Curves.easeIn.transform(((t - 0.35) / 0.55).clamp(0, 1));
      return Transform.translate(
        offset: Offset(0, -rise * (1 - t)),
        child: ClipRRect(
          clipper: _IslandClipper(t),
          child: Stack(
            children: [
              child!,
              Positioned.fill(
                child: IgnorePointer(
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: cover),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _IslandClipper extends CustomClipper<RRect> {
  _IslandClipper(this.t);

  final double t;

  @override
  RRect getClip(Size size) {
    const island = _IslandMorph.islandSize;
    final width = lerpDouble(island.width, size.width, t)!;
    final height = lerpDouble(island.height, size.height, t)!;
    return RRect.fromRectAndRadius(
      Rect.fromLTWH((size.width - width) / 2, 0, width, height),
      Radius.circular(lerpDouble(island.height / 2, 20, t)!),
    );
  }

  @override
  bool shouldReclip(_IslandClipper old) => old.t != t;
}

/// What the toast at the top of the screen says.
sealed class _ToastMessage {
  const _ToastMessage();
}

/// Green: the drink is recorded, so serve it.
final class _DrinkRecorded extends _ToastMessage {
  const _DrinkRecorded(this.served, this.drinksLeft);
  final ServedDrink served;
  final int? drinksLeft;
}

/// Amber: the scan was saved without a check, so don't serve yet.
final class _ScanSaved extends _ToastMessage {
  const _ScanSaved({required this.already});
  final bool already;
}

class _Toast extends StatelessWidget {
  const _Toast({super.key, required this.message, required this.onDismiss});

  final _ToastMessage message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final (fill, ink, icon, label, headline, details) = switch (message) {
      _DrinkRecorded(:final served, :final drinksLeft) => (
        Palette.success,
        Colors.white,
        Icons.check,
        'Drink recorded',
        served.guest,
        [
          if (served.staffId case final id?) 'Staff ID $id',
          switch (drinksLeft) {
            null => 'No drink limit',
            0 => 'No drinks left',
            1 => '1 drink left',
            final left => '$left drinks left',
          },
        ].join(' · '),
      ),
      _ScanSaved(:final already) => (
        Palette.amber,
        Palette.black,
        Icons.schedule,
        already ? 'Already saved' : 'Saved',
        'Not checked yet',
        "Don't serve until it's checked.",
      ),
    };
    return Semantics(
      liveRegion: true,
      button: true,
      hint: 'Dismiss',
      child: Material(
        color: fill,
        elevation: 10,
        shadowColor: Colors.black54,
        borderRadius: BorderRadius.circular(Radii.card),
        child: InkWell(
          onTap: onDismiss,
          borderRadius: BorderRadius.circular(Radii.card),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 18, 14),
            child: Row(
              spacing: 14,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(color: ink, shape: BoxShape.circle),
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Icon(icon, color: fill, size: 28),
                  ),
                ),
                Expanded(
                  child: DefaultTextStyle.merge(
                    style: TextStyle(color: ink, height: 1.25),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          style: AppType.secondary.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          headline,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.subtitle.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          details,
                          style: AppType.secondary.copyWith(
                            color: ink.withValues(alpha: 0.85),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One saved scan: who it is, when it was scanned, and what can be done.
class _QueueRow extends StatelessWidget {
  const _QueueRow({
    required this.number,
    required this.when,
    required this.result,
    required this.onVerify,
    required this.onRemove,
  });

  final int number;
  final String when;
  final ({GuestCard? card, CardFailure? refusal})? result;
  final ValueChanged<GuestCard>? onVerify;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final card = result?.card;
    // A refusal, or a card with nothing left, can only be removed.
    final refusal = switch (result) {
      (refusal: final CardFailure failure, card: _) => failure.said,
      (card: final GuestCard card, refusal: null) when card.drinksLeft == 0 =>
        const CardFailure('No drinks left').said,
      _ => null,
    };
    final ready = card != null && refusal == null;
    final verify = onVerify;
    final next = result?.refusal?.nextDrinkAt;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Palette.white,
        border: Border.all(color: Palette.border),
        borderRadius: BorderRadius.circular(Radii.card),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                Text(
                  '#$number',
                  style: AppType.label.copyWith(color: Palette.muted),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Text(
                        card?.name ??
                            (refusal != null
                                ? "Don't serve"
                                : 'Not checked yet'),
                        style: AppType.label.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(when, style: const TextStyle(color: Palette.muted)),
                      if (refusal != null)
                        Text(
                          refusal,
                          style: const TextStyle(
                            color: Palette.danger,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      if (next != null)
                        Text(
                          'Next drink from '
                          '${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(next))}',
                          style: const TextStyle(
                            color: Palette.danger,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (ready)
                  AppButton(
                    tone: AppButtonTone.inverse,
                    height: 44,
                    expand: false,
                    onPressed: verify == null ? null : () => verify(card),
                    child: const Text('Verify'),
                  ),
                TextButton(
                  onPressed: onRemove,
                  style: TextButton.styleFrom(
                    foregroundColor: Palette.ink,
                    minimumSize: const Size(64, 44),
                    textStyle: Theme.of(context).textTheme.labelLarge,
                  ),
                  child: const Text('Remove'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Drinks left as a plain number: no tint, because it is not a decision.
class _DrinksLeft extends StatelessWidget {
  const _DrinksLeft(this.left);

  final int? left;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.baseline,
    textBaseline: TextBaseline.alphabetic,
    spacing: 8,
    children: [
      Text(
        left == null ? 'No limit' : '$left',
        style: AppType.title.copyWith(color: Palette.white),
      ),
      if (left != null)
        Flexible(
          child: Text(
            left == 1 ? 'drink left' : 'drinks left',
            style: AppType.body.copyWith(color: Palette.mutedOnDark),
          ),
        ),
    ],
  );
}

class _Page extends StatelessWidget {
  const _Page({
    required this.status,
    this.heading,
    required this.body,
    required this.actions,
  });
  final Widget status;
  final String? heading;
  final List<Widget> body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    // At very large text sizes everything scrolls as one page, with the
    // actions after the details. Pinned buttons would leave Confirm on screen
    // while the guest it confirms is scrolled out of view.
    final largeText = MediaQuery.textScalerOf(context).scale(10) > 15;
    final top = [status, const SizedBox(height: 20)];
    final bottom = [const SizedBox(height: 12), ...actions];
    final darkPage = Theme.of(context).brightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: darkPage ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!largeText) ...top,
                Expanded(
                  child: ListView(
                    children: [
                      if (largeText) ...top,
                      if (heading case final heading?) ...[
                        Text(heading, style: AppType.title),
                        const SizedBox(height: 12),
                      ],
                      ...body,
                      if (largeText) ...bottom,
                    ],
                  ),
                ),
                if (!largeText) ...bottom,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Hosts the camera and ignores the card that was just handled for a few
/// seconds, so a card still under the camera after "Scan next" is not
/// immediately looked up again.
class _ScannerView extends StatefulWidget {
  const _ScannerView({
    required this.builder,
    required this.onScanned,
    this.ignoreQr,
  });

  final ScannerBuilder builder;
  final ValueChanged<String> onScanned;
  final String? ignoreQr;

  static const ignoreFor = Duration(seconds: 3);

  @override
  State<_ScannerView> createState() => _ScannerViewState();
}

class _ScannerViewState extends State<_ScannerView> {
  final _opened = Stopwatch()..start();

  void _scanned(String qr) {
    if (qr == widget.ignoreQr && _opened.elapsed < _ScannerView.ignoreFor) {
      return;
    }
    widget.onScanned(qr);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _scanned);
}

class _StatusStrip extends StatelessWidget {
  const _StatusStrip({
    required this.label,
    required this.dot,
    this.detail,
    this.onTap,
  });

  final String label;
  final Color dot;
  final String? detail;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    button: onTap != null,
    child: Material(
      color: Palette.raised,
      borderRadius: BorderRadius.circular(Radii.card),
      child: InkWell(
        onTap: switch (onTap) {
          final tap? => () {
            HapticFeedback.lightImpact();
            tap();
          },
          null => null,
        },
        borderRadius: BorderRadius.circular(Radii.card),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
                  child: const SizedBox.square(dimension: 10),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: const TextStyle(
                          color: Palette.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (detail case final detail?)
                        Text(
                          detail,
                          style: AppType.secondary.copyWith(
                            color: Palette.mutedOnDark,
                          ),
                        ),
                    ],
                  ),
                ),
                if (onTap != null)
                  const Icon(Icons.chevron_right, color: Palette.mutedOnDark),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
