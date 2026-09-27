import 'package:flutter/material.dart';

/// MyRide brand palette.
///
/// Gold (#ECAE1B) and navy (#0B1D3D) are sampled straight from the
/// MyRide vehicle mark (assets/icons/car_big.png).
class AppColors {
  // ── Brand gold ────────────────────────────────────────────
  static const primary = Color(0xFFECAE1B);
  static const primaryDark = Color(0xFFD09309);
  static const primaryLight = Color(0xFFFDF3DC);
  static const accent = Color(0xFFF6C954);

  // ── Brand navy ────────────────────────────────────────────
  static const navy = Color(0xFF0B1D3D);
  static const navyLight = Color(0xFF16305C);

  // ── Status ────────────────────────────────────────────────
  static const green = Color(0xFF18A058);
  static const red = Color(0xFFE5484D);

  // ── Text ──────────────────────────────────────────────────
  /// Headings and primary text.
  static const dark = navy;
  static const ink = navyLight;
  static const muted = Color(0xFF6B7785);

  /// Placeholder / hint text inside inputs.
  static const hint = Color(0xFF9AA3AE);

  /// Text and icons drawn on top of [primary].
  static const onPrimary = navy;

  // ── Surfaces ──────────────────────────────────────────────
  static const line = Color(0xFFE3E7EC);
  static const grey = Color(0xFFF7F9FB);
  static const surface = Color(0xFFFFFFFF);
  static const surfaceAlt = Color(0xFFF7FAFC);
  static const white = Colors.white;

  static const premiumGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFF3C043), Color(0xFFD09309)],
  );

  static const darkGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF0B1D3D), Color(0xFF16305C)],
  );
}
