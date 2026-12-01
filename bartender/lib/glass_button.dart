import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'launch_palette.dart';

/// The look of a [GlassButton].
enum GlassTone {
  /// Dark tinted glass for the main action on a screen.
  prominent,

  /// Clear frosted glass for secondary actions on light backgrounds.
  clear,

  /// Clear frosted glass for buttons over the camera or other dark content.
  onDark,
}

/// A frosted-glass pill button.
///
/// It wraps a [FilledButton] (prominent) or [TextButton] (clear and onDark)
/// so semantics, focus, ink and tests behave like the standard buttons.
class GlassButton extends StatelessWidget {
  const GlassButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.tone = GlassTone.clear,
    this.height = 52,
    this.expand = true,
  });

  final VoidCallback? onPressed;
  final Widget child;
  final GlassTone tone;
  final double height;

  /// Fill the available width. Set false for buttons that sit side by side.
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final radius = BorderRadius.circular(height / 2);
    final (
      Color foreground,
      List<Color> fill,
      Color rim,
      Color shadow,
    ) = switch (tone) {
      GlassTone.prominent => (
        Colors.white,
        [
          Color.lerp(
            brandCharcoal,
            Colors.white,
            0.18,
          )!.withValues(alpha: 0.92),
          brandCharcoal.withValues(alpha: 0.88),
        ],
        Colors.white.withValues(alpha: 0.22),
        Colors.black.withValues(alpha: 0.18),
      ),
      GlassTone.clear => (
        brandCharcoal,
        [
          Colors.white.withValues(alpha: 0.85),
          Colors.white.withValues(alpha: 0.45),
        ],
        Colors.white.withValues(alpha: 0.95),
        Colors.black.withValues(alpha: 0.08),
      ),
      GlassTone.onDark => (
        Colors.white,
        [
          Colors.white.withValues(alpha: 0.28),
          Colors.white.withValues(alpha: 0.10),
        ],
        Colors.white.withValues(alpha: 0.40),
        Colors.black.withValues(alpha: 0.20),
      ),
    };

    final style = ButtonStyle(
      backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
      foregroundColor: WidgetStatePropertyAll(foreground),
      overlayColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.pressed)
            ? foreground.withValues(alpha: 0.12)
            : states.contains(WidgetState.hovered) ||
                  states.contains(WidgetState.focused)
            ? foreground.withValues(alpha: 0.06)
            : null,
      ),
      elevation: const WidgetStatePropertyAll(0),
      shadowColor: const WidgetStatePropertyAll(Colors.transparent),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      minimumSize: WidgetStatePropertyAll(
        expand ? Size.fromHeight(height) : Size(0, height),
      ),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 20),
      ),
      alignment: Alignment.center,
      shape: const WidgetStatePropertyAll(StadiumBorder()),
      textStyle: WidgetStatePropertyAll(
        TextStyle(
          fontSize: height >= 52 ? 16 : 15,
          fontWeight: tone == GlassTone.prominent
              ? FontWeight.bold
              : FontWeight.w600,
        ),
      ),
    );

    // A short tap on every press; main actions get a firmer one.
    final pressed = switch (onPressed) {
      final action? => () {
        tone == GlassTone.prominent
            ? HapticFeedback.mediumImpact()
            : HapticFeedback.lightImpact();
        action();
      },
      null => null,
    };
    final button = tone == GlassTone.prominent
        ? FilledButton(onPressed: pressed, style: style, child: child)
        : TextButton(onPressed: pressed, style: style, child: child);

    return AnimatedOpacity(
      opacity: enabled ? 1 : 0.45,
      duration: const Duration(milliseconds: 150),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: shadow,
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: radius,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: fill,
                ),
                border: Border.all(color: rim),
              ),
              // A soft highlight across the top half, like light on glass.
              child: Stack(
                children: [
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.center,
                            colors: [
                              Colors.white.withValues(
                                alpha: tone == GlassTone.clear ? 0.5 : 0.16,
                              ),
                              Colors.white.withValues(alpha: 0),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  button,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
