import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/core/theme/ride_gether_colors.dart';
import 'package:ridegether_v2/core/theme/ride_gether_theme.dart';

/// WCAG relative luminance (https://www.w3.org/TR/WCAG21/#dfn-relative-luminance).
double _relativeLuminance(Color color) {
  double channel(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * channel(color.r) +
      0.7152 * channel(color.g) +
      0.0722 * channel(color.b);
}

/// WCAG contrast ratio (https://www.w3.org/TR/WCAG21/#dfn-contrast-ratio).
double _contrastRatio(Color a, Color b) {
  final la = _relativeLuminance(a) + 0.05;
  final lb = _relativeLuminance(b) + 0.05;
  return la > lb ? la / lb : lb / la;
}

void main() {
  group('rideGetherTheme', () {
    test('is dark and uses the Ember Route background/surface tokens', () {
      expect(rideGetherTheme.brightness, Brightness.dark);
      expect(rideGetherTheme.scaffoldBackgroundColor, RideGetherColors.bgBase);
      expect(rideGetherTheme.colorScheme.surface, RideGetherColors.bgBase);
      expect(
        rideGetherTheme.colorScheme.surfaceContainerHighest,
        RideGetherColors.bgRaised,
      );
      expect(
        rideGetherTheme.colorScheme.primary,
        RideGetherColors.accentSolid,
      );
      expect(rideGetherTheme.colorScheme.error, RideGetherColors.dangerSolid);
      expect(rideGetherTheme.cardTheme.color, RideGetherColors.bgRaised);
      expect(
        rideGetherTheme.dialogTheme.backgroundColor,
        RideGetherColors.bgRaised,
      );
      expect(
        rideGetherTheme.bottomSheetTheme.backgroundColor,
        RideGetherColors.bgRaised,
      );
    });

    test('meets spec section 7 minimum contrast (>= 4.5:1)', () {
      expect(
        _contrastRatio(RideGetherColors.textPrimary, RideGetherColors.bgBase),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(
          RideGetherColors.textPrimary,
          RideGetherColors.bgRaised,
        ),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(
          RideGetherColors.textSecondary,
          RideGetherColors.bgRaised,
        ),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(RideGetherColors.dangerSolid, RideGetherColors.bgBase),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(RideGetherColors.accentSolid, RideGetherColors.bgBase),
        greaterThanOrEqualTo(4.5),
      );
    });
  });
}
