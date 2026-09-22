/// Spacing, radius, and motion tokens for the RideGether "Ember Route" theme.
///
/// Source of truth: `docs/superpowers/specs/2026-09-22-ridegether-visual-theme-design.md`
/// sections 3.3 and 5.
abstract final class RideGetherSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double xxxl = 32;

  /// Screen margin, phone portrait.
  static const double screenMarginPhone = 16;

  /// Screen margin, tablet / landscape.
  static const double screenMarginTablet = 24;

  /// Width breakpoint above which the two-column form layout applies.
  static const double tabletBreakpoint = 600;

  /// Dialog/sheet max width on tablet (mirrors the existing diagnostics-card
  /// pattern already in `live_navigation_screen.dart`).
  static const double dialogMaxWidthTablet = 440;
}

/// Corner radii for the RideGether "Ember Route" theme (spec 3.3).
abstract final class RideGetherRadii {
  static const double button = 14;
  static const double card = 12;
  static const double sheetTop = 20;
}

/// Motion durations and easing for the RideGether "Ember Route" theme (spec 5).
abstract final class RideGetherMotion {
  static const Duration micro = Duration(milliseconds: 150);
  static const Duration standard = Duration(milliseconds: 220);
  static const Duration transition = Duration(milliseconds: 320);

  /// Slow, low-amplitude pulse period for an active/unacknowledged SOS banner
  /// — the only animated glow anywhere in this theme.
  static const Duration sosPulse = Duration(milliseconds: 1600);
}
