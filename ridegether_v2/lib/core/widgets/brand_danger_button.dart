import 'package:flutter/material.dart';

import '../theme/ride_gether_colors.dart';
import '../theme/ride_gether_spacing.dart';

/// The danger/destructive button kind from spec 3.6: flat `danger.solid`
/// fill, no gradient and no glow — so repeated destructive actions never
/// compete with the one true "active alert" glow reserved for an incoming
/// SOS banner. Use for triggering/resolving SOS and End ride/Leave ride
/// confirmations.
class BrandDangerButton extends StatelessWidget {
  const BrandDangerButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final style = FilledButton.styleFrom(
      backgroundColor: RideGetherColors.dangerSolid,
      foregroundColor: Colors.white,
      disabledBackgroundColor: RideGetherColors.bgRaised,
      disabledForegroundColor: RideGetherColors.textDisabled,
      minimumSize: const Size(48, 48),
      textStyle: const TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.2,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(RideGetherRadii.button),
      ),
    );
    if (icon == null) {
      return FilledButton(
        onPressed: onPressed,
        style: style,
        child: Text(label),
      );
    }
    return FilledButton.icon(
      onPressed: onPressed,
      style: style,
      icon: Icon(icon),
      label: Text(label),
    );
  }
}
