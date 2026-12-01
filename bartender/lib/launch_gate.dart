import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'launch_palette.dart';

const _launchChannel = MethodChannel('com.drinkpass.bartender/launch');
bool _launchClaimed = false;

Future<bool> claimLaunchReveal() async {
  if (_launchClaimed) return false;
  _launchClaimed = true;

  // A recreated native host can start a new Dart isolate in the same process.
  try {
    return await _launchChannel.invokeMethod<bool>('claimReveal') ?? false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}

@visibleForTesting
void resetLaunchClaimForTesting() {
  _launchClaimed = false;
}

class LaunchArtwork {
  const LaunchArtwork({required this.mark, required this.wordmark});

  final ui.Image mark;
  final ui.Image wordmark;

  static Future<LaunchArtwork> load() async {
    final images = await Future.wait([
      _decode('assets/branding/launch-mark.png'),
      _decode('assets/branding/launch-wordmark.png'),
    ], cleanUp: (image) => image.dispose());
    return LaunchArtwork(mark: images[0], wordmark: images[1]);
  }

  static Future<ui.Image> _decode(String path) async {
    final data = await rootBundle.load(path);
    return decodeImageFromList(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  }

  void dispose() {
    mark.dispose();
    wordmark.dispose();
  }
}

class LaunchGate extends StatefulWidget {
  const LaunchGate({
    super.key,
    required this.artwork,
    required this.destination,
  });

  final LaunchArtwork artwork;
  final WidgetBuilder destination;

  @override
  State<LaunchGate> createState() => _LaunchGateState();
}

class _LaunchGateState extends State<LaunchGate>
    with SingleTickerProviderStateMixin {
  static const _reveal = Duration(milliseconds: 500);
  static const _hold = Duration(milliseconds: 750);
  static const _gap = 18.0;
  static const _wordmarkWidth = 198.0;
  static const _lockupWidth = launchMarkSize + _gap + _wordmarkWidth;

  late final _timeline = AnimationController(
    vsync: this,
    duration: _reveal + _hold,
  )..addStatusListener(_onAnimationStatus);
  late final _revealProgress = CurvedAnimation(
    parent: _timeline,
    curve: Interval(
      0,
      _reveal.inMilliseconds / (_reveal + _hold).inMilliseconds,
      curve: Curves.easeInOut,
    ),
  );
  late final _slide = Tween(
    begin: const Offset((_gap + _wordmarkWidth) / (2 * _lockupWidth), 0),
    end: Offset.zero,
  ).animate(_revealProgress);
  bool? _skipReveal;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_skipReveal == null) {
      _skipReveal = reduceMotion;
      if (reduceMotion) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _timeline.forward();
      });
    } else if (reduceMotion && !_skipReveal!) {
      // Honor a setting change while the animation is already on screen.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openScanner();
      });
    }
  }

  void _onAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) _openScanner();
  }

  void _openScanner() {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final destination = widget.destination;
    Navigator.of(context).pushReplacement(
      PageRouteBuilder<void>(
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (context, _, _) => destination(context),
      ),
    );
  }

  @override
  void dispose() {
    _revealProgress.dispose();
    _timeline.dispose();
    widget.artwork.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_skipReveal == true) return widget.destination(context);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: splashBackground,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: ColoredBox(
        color: splashBackground,
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: SlideTransition(
              position: _slide,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RawImage(
                    key: const ValueKey('launch-mark'),
                    image: widget.artwork.mark,
                    width: launchMarkSize,
                    height: launchMarkSize,
                    filterQuality: FilterQuality.medium,
                  ),
                  const SizedBox(width: _gap),
                  FadeTransition(
                    opacity: _revealProgress,
                    child: Semantics(
                      label: 'DrinkPass',
                      image: true,
                      child: RawImage(
                        key: const ValueKey('launch-wordmark'),
                        image: widget.artwork.wordmark,
                        width: _wordmarkWidth,
                        height: 48,
                        filterQuality: FilterQuality.medium,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
