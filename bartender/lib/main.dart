import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'launch_gate.dart';
import 'launch_palette.dart';

Future<void> main() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  final launchClaim = claimLaunchReveal();
  const endpoint = String.fromEnvironment('DRINK_PASS_ENDPOINT');
  const deviceKey = String.fromEnvironment('DRINK_PASS_DEVICE_KEY');
  final backend = endpoint.isEmpty
      ? DemoBackend()
      : LiveBackend(Uri.parse(endpoint), deviceKey);
  final showReveal =
      await launchClaim &&
      !binding.platformDispatcher.accessibilityFeatures.disableAnimations;

  runApp(
    DrinkPassApp(
      backend: backend,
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
}

class CardFailure implements Exception {
  const CardFailure(this.reason, {this.retryable = false});
  final String reason;
  final bool retryable;
}

typedef ServedDrink = ({String guest, String? staffId, DateTime time});

abstract interface class BartenderBackend {
  Future<GuestCard> lookup(String qr);
  Future<ServedDrink> redeem(String qr);
}

class LiveBackend implements BartenderBackend {
  LiveBackend(this.endpoint, this.deviceKey, {HttpClient? client})
    : _client = client ?? HttpClient();

  final Uri endpoint;
  final String deviceKey;
  final HttpClient _client;
  final _pending = <String, String>{};
  final _random = Random.secure();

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
      if (data is Map<String, dynamic> && data['status'] is String) return data;
    } on Exception {
      throw const CardFailure(
        'Connection interrupted. Try again.',
        retryable: true,
      );
    }
    throw const CardFailure('Service unavailable. Try again.', retryable: true);
  }

  CardFailure _refusal(Object? status) => CardFailure(switch (status) {
    'card_expired' => 'This pass has expired',
    'card_voided' => 'This pass is no longer valid',
    'no_drinks_left' => 'No drinks left',
    'cooldown_active' => 'Please wait five minutes between drinks',
    'already_redeemed' => 'This drink was already confirmed',
    'unknown_device' => 'This device is not registered',
    _ => 'Card not recognized',
  });

  @override
  Future<GuestCard> lookup(String qr) async {
    final data = await _call('lookup', {'qr': qr});
    if (data['status'] != 'eligible') throw _refusal(data['status']);
    return GuestCard(
      data['name'] as String,
      data['staffId'] as String?,
      data['department'] as String,
      data['cardType'] == 'gold' ? 'Gold · Manager' : 'Blue · Staff',
      data['drinksLeft'] as int?,
    );
  }

  @override
  Future<ServedDrink> redeem(String qr) async {
    final requestId = _pending.putIfAbsent(qr, _requestId);
    final data = await _call('redeem', {'qr': qr, 'requestId': requestId});
    _pending.remove(qr);
    if (data['status'] != 'accepted') throw _refusal(data['status']);
    return (
      guest: data['name'] as String,
      staffId: data['staffId'] as String?,
      time: DateTime.parse(data['servedAt'] as String).toLocal(),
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
      throw const CardFailure('Please wait five minutes between drinks');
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
  });
  final BartenderBackend backend;
  final ScannerBuilder? scannerBuilder;
  final LaunchArtwork? launchArtwork;

  Widget _scanner(BuildContext context) =>
      _Bartender(backend: backend, scannerBuilder: scannerBuilder);

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: brandCharcoal),
      scaffoldBackgroundColor: launchBackground,
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: brandCharcoal,
          foregroundColor: Colors.white,
          minimumSize: const Size.fromHeight(52),
          alignment: Alignment.centerLeft,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
      ),
    ),
    home: switch (launchArtwork) {
      final artwork? => LaunchGate(artwork: artwork, destination: _scanner),
      null => Builder(builder: _scanner),
    },
  );
}

class _Bartender extends StatefulWidget {
  const _Bartender({required this.backend, this.scannerBuilder});
  final BartenderBackend backend;
  final ScannerBuilder? scannerBuilder;

  @override
  State<_Bartender> createState() => _BartenderState();
}

class _BartenderState extends State<_Bartender> {
  bool _scanning = false;
  bool _working = false;
  GuestCard? _card;
  ServedDrink? _served;
  CardFailure? _refusal;
  Future<void> Function()? _retry;
  String? _qr;

  Future<void> _run(Future<void> Function() action) async {
    if (_working) return;
    setState(() {
      _working = true;
      _scanning = false;
      _refusal = null;
      _retry = null;
    });
    try {
      await action();
    } on CardFailure catch (failure) {
      if (!mounted) return;
      setState(() {
        _refusal = failure;
        _retry = failure.retryable ? () => _run(action) : null;
      });
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _scan(String qr) => _run(() async {
    final found = await widget.backend.lookup(qr);
    if (!mounted) return;
    setState(() {
      _qr = qr;
      _card = found;
    });
  });

  Future<void> _confirm() => _run(() async {
    final result = await widget.backend.redeem(_qr!);
    if (mounted) setState(() => _served = result);
  });

  void _next() => setState(() {
    _qr = null;
    _card = null;
    _served = null;
    _refusal = null;
    _retry = null;
    _scanning = false;
  });

  @override
  Widget build(BuildContext context) {
    if (_scanning) {
      final camera = widget.scannerBuilder ?? _camera;
      return Scaffold(
        backgroundColor: const Color(0xff1c1c1e),
        body: Stack(
          fit: StackFit.expand,
          children: [
            camera(context, _scan),
            IgnorePointer(
              child: Center(
                child: SvgPicture.asset('assets/scanner-guide.svg'),
              ),
            ),
            SafeArea(
              child: Align(
                alignment: Alignment.topLeft,
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    backgroundColor: const Color(0xff1c1c1e),
                  ),
                  onPressed: _next,
                  icon: const Icon(Icons.arrow_back),
                  label: const Text('Back'),
                ),
              ),
            ),
          ],
        ),
      );
    }
    if (_working)
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_served != null || _refusal != null) return _result(context);
    if (_card case final card?) return _confirmScreen(card);

    return _Page(
      heading: 'Scan a card',
      body: [
        const Text('Place the QR code inside the frame.'),
        if (widget.backend is DemoBackend)
          const Text('Demo mode. Drinks are simulated.'),
        const SizedBox(height: 32),
        AspectRatio(
          aspectRatio: 345 / 383,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: const Color(0xff1c1c1e),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Center(child: SvgPicture.asset('assets/scanner-guide.svg')),
          ),
        ),
      ],
      actions: [
        FilledButton(
          onPressed: () => setState(() => _scanning = true),
          child: const Text('Enable camera'),
        ),
        if (widget.backend is DemoBackend)
          TextButton(
            onPressed: () => _scan(DemoBackend.staffCard),
            child: const Text('Use sample card'),
          ),
      ],
    );
  }

  Widget _camera(BuildContext context, ValueChanged<String> onScanned) {
    return LayoutBuilder(
      builder: (context, size) => MobileScanner(
        scanWindow: Rect.fromCenter(
          center: Offset(size.maxWidth / 2, size.maxHeight / 2),
          width: 213,
          height: 224,
        ),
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
        errorBuilder: (context, error) => const Center(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              'Camera unavailable. Check camera permission and try again.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white),
            ),
          ),
        ),
      ),
    );
  }

  Widget _confirmScreen(GuestCard card) {
    final drinksLeft = card.drinksLeft;
    final exhausted = drinksLeft == 0;

    return _Page(
      heading: 'Verify guest',
      body: [
        const Text(
          'Check these details before serving.',
          style: TextStyle(fontSize: 16, color: Color(0xff555860)),
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: const Color(0xfff4f5f7),
            border: Border.all(color: const Color(0xffe2e4e9)),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: const Color(0xffdfe2e7)),
                  borderRadius: BorderRadius.circular(30),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  child: Text(
                    card.type,
                    style: const TextStyle(
                      color: Color(0xff343942),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                card.name,
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  height: 1.15,
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 28,
                runSpacing: 12,
                children: [
                  if (card.staffId case final id?)
                    _GuestDetail(label: 'Staff ID', value: id),
                  _GuestDetail(label: 'Department', value: card.department),
                ],
              ),
            ],
          ),
        ),
        if (drinksLeft != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: exhausted
                  ? const Color(0xfffdebed)
                  : const Color(0xffeaf2ff),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              switch (drinksLeft) {
                0 => 'No drinks left',
                1 => '1 drink left',
                _ => '$drinksLeft drinks left',
              },
              style: TextStyle(
                color: exhausted
                    ? const Color(0xff8b1d24)
                    : const Color(0xff173d72),
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ],
      actions: [
        FilledButton(
          style: FilledButton.styleFrom(
            alignment: Alignment.center,
            minimumSize: const Size.fromHeight(56),
          ),
          onPressed: exhausted ? null : _confirm,
          child: Text(
            'Confirm drink',
            style: TextStyle(
              fontFamily: Theme.of(context).textTheme.labelLarge?.fontFamily,
            ),
          ),
        ),
        const SizedBox(height: 4),
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: _next,
          child: const Text('Scan another card'),
        ),
      ],
    );
  }

  Widget _result(BuildContext context) {
    final served = _served;
    final success = served != null;
    final foreground = success
        ? const Color(0xff075637)
        : const Color(0xff8b1d24);
    return _Page(
      heading: 'Scan result',
      body: [
        Semantics(
          liveRegion: true,
          child: Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: success
                  ? const Color(0xffddf4e7)
                  : const Color(0xffffe6e7),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  success ? Icons.check : Icons.close,
                  color: foreground,
                  size: 32,
                ),
                const SizedBox(height: 20),
                Text(
                  success ? 'Drink recorded' : _refusal!.reason,
                  style: TextStyle(
                    color: foreground,
                    fontWeight: FontWeight.bold,
                    fontSize: 27,
                  ),
                ),
                const SizedBox(height: 12),
                if (served != null) ...[
                  Text(served.guest),
                  if (served.staffId case final id?) Text('Staff ID $id'),
                  Text(
                    'Scanned ${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(served.time.toLocal()))}',
                  ),
                ] else if (_retry != null)
                  const Text(
                    'Check your connection and try again before serving.',
                  )
                else
                  const Text('Do not serve a drink.'),
              ],
            ),
          ),
        ),
      ],
      actions: [
        FilledButton(
          onPressed: _retry ?? _next,
          child: Text(_retry == null ? 'Scan next' : 'Try again'),
        ),
      ],
    );
  }
}

class _GuestDetail extends StatelessWidget {
  const _GuestDetail({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: const TextStyle(color: Color(0xff555860), fontSize: 13),
      ),
      const SizedBox(height: 3),
      Text(
        value,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ],
  );
}

class _Page extends StatelessWidget {
  const _Page({
    required this.heading,
    required this.body,
    required this.actions,
  });
  final String heading;
  final List<Widget> body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              spacing: 12,
              children: [
                Flexible(
                  child: Text(
                    'Drink Pass',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
                  ),
                ),
                Flexible(
                  child: Text(
                    'Bartender',
                    textAlign: TextAlign.end,
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 26),
            Expanded(
              child: ListView(
                children: [
                  Text(
                    heading,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 34,
                    ),
                  ),
                  const SizedBox(height: 12),
                  ...body,
                ],
              ),
            ),
            const SizedBox(height: 12),
            ...actions,
          ],
        ),
      ),
    ),
  );
}
