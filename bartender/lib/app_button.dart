import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// The look of an [AppButton].
enum AppButtonTone {
  /// Violet, for the one main action on a screen.
  primary,

  /// A quiet grey fill for other actions. Follows the screen's theme.
  secondary,

  /// The page's text colour as a fill, for the main action on a full-colour
  /// result screen: white on red and green, black on amber.
  inverse,

  /// Frosted glass, only for controls floating over the camera.
  glass,
}

/// The app's pill button.
///
/// It wraps a [FilledButton] (primary) or [TextButton] (the others) so
/// semantics, focus, ink and tests behave like the standard buttons.
class AppButton extends StatelessWidget {
  const AppButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.tone = AppButtonTone.secondary,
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = onPressed != null;
    final height = this.height < 44 ? 44.0 : this.height;
    final radius = BorderRadius.circular(height / 2);
    // Flutter can't read Reduce Transparency, so Increase Contrast turns the
    // glass solid instead.
    final solidGlass = MediaQuery.highContrastOf(context);
    final (background, foreground) = switch (tone) {
      AppButtonTone.primary => (Palette.pop, Palette.black),
      AppButtonTone.secondary => (
        theme.colorScheme.secondary,
        theme.colorScheme.onSecondary,
      ),
      AppButtonTone.inverse => (
        theme.colorScheme.onSurface,
        theme.colorScheme.surface,
      ),
      AppButtonTone.glass => (Colors.transparent, Palette.white),
    };
    final main = tone == AppButtonTone.primary || tone == AppButtonTone.inverse;

    // A short tap on every press; the main action gets a firmer one.
    final pressed = switch (onPressed) {
      final action? => () {
        main ? HapticFeedback.mediumImpact() : HapticFeedback.lightImpact();
        action();
      },
      null => null,
    };

    final style = ButtonStyle(
      backgroundColor: WidgetStatePropertyAll(background),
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
      // From the theme, so the label keeps the app's font.
      textStyle: WidgetStatePropertyAll(
        theme.textTheme.labelLarge!.copyWith(
          fontWeight: main ? FontWeight.w700 : FontWeight.w600,
        ),
      ),
    );

    final button = tone == AppButtonTone.primary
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
                      ? Palette.raised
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
