import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'launch_palette.dart';

/// The look of an [AppButton], following Apple's button styles.
enum AppButtonTone {
  /// Solid charcoal for the one main action on a screen.
  filled,

  /// Light grey fill for secondary actions on plain backgrounds.
  gray,

  /// Frosted glass, only for controls floating over the camera.
  glass,
}

/// The app's pill button.
///
/// It wraps a [FilledButton] (filled) or [TextButton] (gray and glass) so
/// semantics, focus, ink and tests behave like the standard buttons.
class AppButton extends StatelessWidget {
  const AppButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.tone = AppButtonTone.gray,
    this.height = 52,
    this.expand = true,
  });

  final VoidCallback? onPressed;
  final Widget child;
  final AppButtonTone tone;

  /// Never below Apple's 44 pt minimum tap target.
  final double height;

  /// Fill the available width. Set false for buttons that sit side by side.
  final bool expand;

  // Admin's sand fill for secondary buttons (`--sand`).
  static const _grayFill = Color(0xffefe5d2);

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final height = this.height < 44 ? 44.0 : this.height;
    final radius = BorderRadius.circular(height / 2);
    // Flutter can't read Reduce Transparency, so Increase Contrast turns the
    // glass solid instead.
    final solidGlass = MediaQuery.highContrastOf(context);
    final foreground = switch (tone) {
      AppButtonTone.filled || AppButtonTone.glass => Colors.white,
      AppButtonTone.gray => brandCharcoal,
    };

    // A short tap on every press; the main action gets a firmer one.
    final pressed = switch (onPressed) {
      final action? => () {
        tone == AppButtonTone.filled
            ? HapticFeedback.mediumImpact()
            : HapticFeedback.lightImpact();
        action();
      },
      null => null,
    };

    final style = ButtonStyle(
      backgroundColor: WidgetStatePropertyAll(switch (tone) {
        AppButtonTone.filled => brandCharcoal,
        AppButtonTone.gray => _grayFill,
        AppButtonTone.glass => Colors.transparent,
      }),
      foregroundColor: WidgetStatePropertyAll(foreground),
      overlayColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.pressed)
            ? foreground.withValues(alpha: 0.14)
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
        EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      ),
      alignment: Alignment.center,
      shape: const WidgetStatePropertyAll(StadiumBorder()),
      textStyle: WidgetStatePropertyAll(
        TextStyle(
          fontSize: 17,
          fontWeight: tone == AppButtonTone.filled
              ? FontWeight.w700
              : FontWeight.w600,
        ),
      ),
    );

    final button = tone == AppButtonTone.filled
        ? FilledButton(onPressed: pressed, style: style, child: child)
        : TextButton(onPressed: pressed, style: style, child: child);

    final Widget body = tone != AppButtonTone.glass
        ? button
        : ClipRRect(
            borderRadius: radius,
            child: BackdropFilter(
              enabled: !solidGlass,
              filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: radius,
                  // Dark glass keeps white text readable over a bright
                  // camera feed.
                  color: solidGlass
                      ? brandCharcoal
                      : Colors.black.withValues(alpha: 0.35),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.3),
                  ),
                ),
                child: button,
              ),
            ),
          );

    return AnimatedOpacity(
      opacity: enabled ? 1 : 0.45,
      duration: const Duration(milliseconds: 150),
      child: body,
    );
  }
}
