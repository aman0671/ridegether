import 'package:flutter/widgets.dart';

/// Color tokens for the RideGether "Ember Route" theme (Direction B).
///
/// Source of truth: `docs/superpowers/specs/2026-09-22-ridegether-visual-theme-design.md`
/// section 3.1. Map/marker rendering colors (route polyline, rider markers,
/// freshness rings, SOS ring) are intentionally not represented here — the
/// approved spec keeps that rendering code byte-for-byte unchanged.
abstract final class RideGetherColors {
  static const Color bgBase = Color(0xFF020B12);
  static const Color bgRaised = Color(0xFF17110D);

  static const Color borderSubtle = Color(0xFF3A2A1E);
  static const Color borderFocus = Color(0xFFFF9142);

  static const Color textPrimary = Color(0xFFFFFFFF);
  static const Color textSecondary = Color(0xFFB8A99C);
  static const Color textDisabled = Color(0xFF6B5F56);

  static const Color accentGradientStart = Color(0xFFFF9142);
  static const Color accentGradientEnd = Color(0xFFE8542A);
  static const Color accentSolid = Color(0xFFFF9142);

  static const Color dangerGradientStart = Color(0xFFFF5A3C);
  static const Color dangerGradientEnd = Color(0xFFD6301E);
  static const Color dangerSolid = Color(0xFFFF6A4D);

  /// Primary CTA gradient (spec 3.4/3.6): buttons, glow header rule, active icons.
  static const LinearGradient accentGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [accentGradientStart, accentGradientEnd],
  );

  /// SOS banner/dialog gradient (spec 3.4): the one place glow pulses.
  static const LinearGradient dangerGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [dangerGradientStart, dangerGradientEnd],
  );
}
