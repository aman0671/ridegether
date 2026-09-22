import 'package:flutter/material.dart';

import '../theme/ride_gether_colors.dart';
import '../theme/ride_gether_spacing.dart';

/// The one primary-CTA button style from spec 3.6: gradient fill plus a soft
/// glow. Use for exactly one action per screen (Create Ride, Join, Start
/// Ride, Use this route, Send message).
class BrandGradientButton extends StatelessWidget {
  const BrandGradientButton({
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
    final disabled = onPressed == null;
    final radius = BorderRadius.circular(RideGetherRadii.button);
    return Semantics(
      button: true,
      enabled: !disabled,
      label: label,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
        decoration: BoxDecoration(
          borderRadius: radius,
          gradient: disabled ? null : RideGetherColors.accentGradient,
          color: disabled ? RideGetherColors.bgRaised : null,
          boxShadow: disabled
              ? null
              : [
                  BoxShadow(
                    color: RideGetherColors.accentGradientEnd.withValues(
                      alpha: 0.45,
                    ),
                    blurRadius: 16,
                    spreadRadius: 0.5,
                  ),
                ],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: radius,
          child: InkWell(
            borderRadius: radius,
            onTap: onPressed,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: RideGetherSpacing.xl,
                vertical: RideGetherSpacing.md,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (icon != null) ...[
                    Icon(
                      icon,
                      color: disabled
                          ? RideGetherColors.textDisabled
                          : RideGetherColors.textPrimary,
                      size: 20,
                    ),
                    const SizedBox(width: RideGetherSpacing.sm),
                  ],
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.2,
                      color: disabled
                          ? RideGetherColors.textDisabled
                          : RideGetherColors.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
