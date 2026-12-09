import 'dart:ui';

import 'launch_palette.dart';

/// Shared colours for the bartender app. Neutrals match the Admin web app
/// (src/index.css, `.admin-shell`).
abstract final class Palette {
  static const ink = brandCharcoal;
  static const muted = Color(0xff6e6052);
  static const subtle = Color(0xffa39482);
  static const border = Color(0xffe6d9c2);
  static const surface = Color(0xffffffff);
  static const background = launchBackground;

  static const success = Color(0xff075637);
  static const successBg = Color(0xffddf4e7);
  static const danger = Color(0xff8b1d24);
  static const dangerBg = Color(0xffffe6e7);
  static const warning = Color(0xff7a4100);
  static const warningBg = Color(0xfffff1dc);

  static const online = Color(0xff34c759);
  static const offline = Color(0xffff9500);
  static const syncing = Color(0xff007aff);

  // Physical card colours: blue for staff, gold for managers.
  static const staff = Color(0xff1f5fbf);
  static const staffBg = Color(0xffeaf2ff);
  static const staffInk = Color(0xff173d72);
  static const manager = Color(0xffc8961e);
  static const managerBg = Color(0xfffff4d6);
  static const managerInk = Color(0xff6b4a00);
}
