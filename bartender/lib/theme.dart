import 'package:material_ui/material_ui.dart';

import 'launch_palette.dart';

/// Shared colours: black, white and one violet pop, like the white printed
/// card.
///
/// Each colour has one job. Green: serve. Red: don't serve. Amber: not
/// checked yet. Blue: staff card. Gold: manager card. Violet: the one action
/// to take on a screen, never a state.
abstract final class Palette {
  static const black = appBlack;
  // Pills, sheets and secondary buttons on black.
  static const raised = Color(0xff1c1c1e);
  static const raisedFill = Color(0xff2c2c2e);
  static const white = Color(0xffffffff);
  // Text on white, 17:1. The printed card's ink.
  static const ink = Color(0xff1c1c1e);
  // Secondary text: 5.3:1 on white, 7.3:1 on black.
  static const muted = Color(0xff6b6b70);
  static const mutedOnDark = Color(0xffa1a1a6);
  // Graphics such as chevrons, 3.3:1 on white.
  static const subtle = Color(0xff8e8e93);
  // Borders on white; the printed card's QR border.
  static const border = Color(0xffe5e5ea);
  // Secondary buttons on white.
  static const fill = Color(0xfff2f2f7);

  /// The one main action on a screen. Text on it is black (6:1).
  static const pop = Color(0xff8b7bff);

  static const success = Color(0xff075637);
  static const danger = Color(0xff8b1d24);
  // Not checked yet: offline saves, a drink not yet recorded. Black text on
  // it, 11:1.
  static const amber = Color(0xfff5b83d);
  // Tints still used by the result and Verify layouts.

  // Status dots, always on a dark pill.
  static const online = Color(0xff34c759);
  static const offline = Color(0xffff9500);
  static const syncing = Color(0xff0a84ff);

  // Physical card colours: blue for staff, gold for managers. The gold is the
  // printed card's.
  static const staff = Color(0xff1f5fbf);
  static const manager = Color(0xffd4a22a);
}

/// The only text sizes in the app. Colour and font come from the theme, so
/// these can be used on any screen.
abstract final class AppType {
  /// Result headlines.
  static const display = TextStyle(
    fontSize: 40,
    fontWeight: FontWeight.w700,
    height: 1.1,
  );

  /// The guest's name.
  static const name = TextStyle(
    fontSize: 36,
    fontWeight: FontWeight.w700,
    height: 1.1,
  );

  /// Screen titles and large numbers.
  static const title = TextStyle(
    fontSize: 28,
    fontWeight: FontWeight.w700,
    height: 1.15,
  );

  /// Staff ID, the toast's name and result reasons.
  static const subtitle = TextStyle(
    fontSize: 22,
    fontWeight: FontWeight.w600,
    height: 1.2,
  );

  /// Short bold lines: row names, banners, the instruction.
  static const label = TextStyle(
    fontSize: 17,
    fontWeight: FontWeight.w600,
    height: 1.3,
  );

  static const body = TextStyle(
    fontSize: 17,
    fontWeight: FontWeight.w400,
    height: 1.35,
  );

  /// Secondary text. Nothing in the app is smaller.
  static const secondary = TextStyle(
    fontSize: 15,
    fontWeight: FontWeight.w400,
    height: 1.35,
  );

  /// Buttons.
  static const button = TextStyle(
    fontSize: 17,
    fontWeight: FontWeight.w600,
    height: 1.2,
  );
}

/// The only corner radii in the app. Buttons are stadiums.
abstract final class Radii {
  static const sheet = 28.0;
  static const card = 20.0;
  static const banner = 14.0;
}

/// The app's light and dark themes. Screens set their colours from the
/// scheme, so Material widgets never fall back to seed-generated tints.
abstract final class AppTheme {
  // Getters, so each theme picks up the current platform.
  static ThemeData get light => _build(Brightness.light);
  static ThemeData get dark => _build(Brightness.dark);

  /// A full-colour result screen, where the fill is the answer. Text and the
  /// main button take black or white, whichever reads on it.
  static ThemeData field(Color fill) {
    final dark = ThemeData.estimateBrightnessForColor(fill) == Brightness.dark;
    final base = _build(dark ? Brightness.dark : Brightness.light);
    final ink = dark ? Palette.white : Palette.black;
    return base.copyWith(
      scaffoldBackgroundColor: fill,
      colorScheme: base.colorScheme.copyWith(
        surface: fill,
        onSurface: ink,
        onSurfaceVariant: ink,
        // A darker shade of the fill for second buttons.
        secondary: Colors.black.withValues(alpha: dark ? 0.25 : 0.1),
        onSecondary: ink,
      ),
      textTheme: base.textTheme.apply(bodyColor: ink, displayColor: ink),
      progressIndicatorTheme: base.progressIndicatorTheme.copyWith(color: ink),
    );
  }

  static ThemeData _build(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final foreground = dark ? Palette.white : Palette.ink;
    final surface = dark ? Palette.black : Palette.white;
    final raised = dark ? Palette.raised : Palette.white;
    final scheme = ColorScheme(
      brightness: brightness,
      primary: Palette.pop,
      onPrimary: Palette.black,
      secondary: dark ? Palette.raisedFill : Palette.fill,
      onSecondary: foreground,
      error: Palette.danger,
      onError: Palette.white,
      surface: surface,
      onSurface: foreground,
      onSurfaceVariant: dark ? Palette.mutedOnDark : Palette.muted,
      surfaceContainerLowest: raised,
      surfaceContainerLow: raised,
      surfaceContainer: raised,
      surfaceContainerHigh: raised,
      surfaceContainerHighest: raised,
      outline: dark ? Palette.raisedFill : Palette.border,
      outlineVariant: dark ? Palette.raisedFill : Palette.border,
    );
    final base = ThemeData(colorScheme: scheme).textTheme;
    TextStyle style(TextStyle? from, TextStyle type) =>
        from!.merge(type).copyWith(letterSpacing: 0, color: foreground);
    return ThemeData(
      colorScheme: scheme,
      scaffoldBackgroundColor: surface,
      textTheme: base.copyWith(
        displaySmall: style(base.displaySmall, AppType.display),
        headlineMedium: style(base.headlineMedium, AppType.name),
        headlineSmall: style(base.headlineSmall, AppType.title),
        titleLarge: style(base.titleLarge, AppType.subtitle),
        titleMedium: style(base.titleMedium, AppType.label),
        bodyLarge: style(base.bodyLarge, AppType.body),
        bodyMedium: style(base.bodyMedium, AppType.secondary),
        labelLarge: style(base.labelLarge, AppType.button),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: foreground,
        linearTrackColor: dark ? Palette.raisedFill : Palette.fill,
      ),
    );
  }
}
