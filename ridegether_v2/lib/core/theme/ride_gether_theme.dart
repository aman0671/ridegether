import 'package:flutter/material.dart';

import 'ride_gether_colors.dart';
import 'ride_gether_spacing.dart';

/// The single centralized [ThemeData] for RideGether (Direction B: "Ember
/// Route"). Dark-only — see design spec section 1 for why no light variant
/// is defined. Screens should consume colors/text styles via
/// `Theme.of(context)` rather than repeating hex values or raw [Colors].
final ThemeData rideGetherTheme = _buildTheme();

ThemeData _buildTheme() {
  const colorScheme = ColorScheme.dark(
    surface: RideGetherColors.bgBase,
    onSurface: RideGetherColors.textPrimary,
    surfaceContainerHighest: RideGetherColors.bgRaised,
    primary: RideGetherColors.accentSolid,
    onPrimary: RideGetherColors.textPrimary,
    secondary: RideGetherColors.textSecondary,
    onSecondary: RideGetherColors.bgBase,
    error: RideGetherColors.dangerSolid,
    onError: RideGetherColors.textPrimary,
    outline: RideGetherColors.borderSubtle,
  );

  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: RideGetherColors.bgBase,
    canvasColor: RideGetherColors.bgBase,
  );

  const buttonMinimumSize = Size(48, 48);
  const buttonTextStyle = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.2,
  );
  final buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(RideGetherRadii.button),
  );

  return base.copyWith(
    textTheme: _textTheme(base.textTheme),
    appBarTheme: const AppBarTheme(
      backgroundColor: RideGetherColors.bgBase,
      foregroundColor: RideGetherColors.textPrimary,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
    ),
    cardTheme: CardThemeData(
      color: RideGetherColors.bgRaised,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(RideGetherRadii.card),
        side: const BorderSide(color: RideGetherColors.borderSubtle),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: RideGetherColors.bgRaised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(RideGetherRadii.sheetTop),
      ),
      titleTextStyle: const TextStyle(
        color: RideGetherColors.textPrimary,
        fontSize: 20,
        fontWeight: FontWeight.w700,
      ),
      contentTextStyle: const TextStyle(
        color: RideGetherColors.textSecondary,
        fontSize: 14,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: RideGetherColors.bgRaised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(RideGetherRadii.sheetTop),
        ),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: RideGetherColors.bgRaised,
      selectedColor: RideGetherColors.accentSolid.withValues(alpha: 0.16),
      side: const BorderSide(color: RideGetherColors.borderSubtle),
      labelStyle: const TextStyle(color: RideGetherColors.textPrimary),
      secondaryLabelStyle: const TextStyle(
        color: RideGetherColors.accentSolid,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(RideGetherRadii.button),
      ),
    ),
    iconTheme: const IconThemeData(color: RideGetherColors.textPrimary),
    dividerTheme: const DividerThemeData(color: RideGetherColors.borderSubtle),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: RideGetherColors.bgRaised,
      hintStyle: const TextStyle(color: RideGetherColors.textSecondary),
      labelStyle: const TextStyle(color: RideGetherColors.textSecondary),
      errorStyle: const TextStyle(color: RideGetherColors.dangerSolid),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(RideGetherRadii.button),
        borderSide: const BorderSide(color: RideGetherColors.borderSubtle),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(RideGetherRadii.button),
        borderSide: const BorderSide(color: RideGetherColors.borderSubtle),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(RideGetherRadii.button),
        borderSide: const BorderSide(
          color: RideGetherColors.borderFocus,
          width: 1.6,
        ),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(RideGetherRadii.button),
        borderSide: const BorderSide(color: RideGetherColors.dangerSolid),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(RideGetherRadii.button),
        borderSide: const BorderSide(
          color: RideGetherColors.dangerSolid,
          width: 1.6,
        ),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: RideGetherColors.accentSolid,
        foregroundColor: RideGetherColors.textPrimary,
        disabledBackgroundColor: RideGetherColors.bgRaised,
        disabledForegroundColor: RideGetherColors.textDisabled,
        minimumSize: buttonMinimumSize,
        textStyle: buttonTextStyle,
        shape: buttonShape,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: RideGetherColors.textPrimary,
        side: const BorderSide(color: RideGetherColors.borderSubtle),
        minimumSize: buttonMinimumSize,
        textStyle: buttonTextStyle,
        shape: buttonShape,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: RideGetherColors.accentSolid,
        minimumSize: buttonMinimumSize,
        textStyle: buttonTextStyle,
      ),
    ),
  );
}

TextTheme _textTheme(TextTheme platform) {
  return platform.copyWith(
    displayLarge: const TextStyle(
      fontSize: 28,
      fontWeight: FontWeight.w800,
      color: RideGetherColors.textPrimary,
    ),
    titleLarge: const TextStyle(
      fontSize: 20,
      fontWeight: FontWeight.w700,
      color: RideGetherColors.textPrimary,
    ),
    titleMedium: const TextStyle(
      fontSize: 16,
      fontWeight: FontWeight.w600,
      color: RideGetherColors.textPrimary,
    ),
    bodyLarge: const TextStyle(
      fontSize: 15,
      fontWeight: FontWeight.w400,
      color: RideGetherColors.textPrimary,
    ),
    bodyMedium: const TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w500,
      color: RideGetherColors.textPrimary,
    ),
    bodySmall: const TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w400,
      color: RideGetherColors.textSecondary,
    ),
    labelLarge: const TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.2,
      color: RideGetherColors.textPrimary,
    ),
  );
}
