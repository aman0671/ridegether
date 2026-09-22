import 'package:flutter/material.dart';

import '../theme/ride_gether_colors.dart';

/// The duotone icon-chip pattern from spec 3.5: a circular `bg.raised` chip
/// with a `border.subtle` ring. The active/selected state swaps the
/// outlined icon for its filled variant in `accent.solid`. Every instance
/// keeps its caller-supplied semantic label — this widget never introduces
/// a new icon-only affordance.
class BrandIconChip extends StatelessWidget {
  const BrandIconChip({
    super.key,
    required this.icon,
    required this.activeIcon,
    required this.semanticLabel,
    required this.onPressed,
    this.isActive = false,
  });

  final IconData icon;
  final IconData activeIcon;
  final String semanticLabel;
  final VoidCallback? onPressed;
  final bool isActive;

  static const double _size = 48;

  @override
  Widget build(BuildContext context) {
    final disabled = onPressed == null;
    final Color color = disabled
        ? RideGetherColors.textDisabled
        : (isActive ? RideGetherColors.accentSolid : RideGetherColors.textSecondary);
    return Semantics(
      button: true,
      enabled: !disabled,
      label: semanticLabel,
      child: SizedBox(
        width: _size,
        height: _size,
        child: Material(
          color: RideGetherColors.bgRaised,
          shape: const CircleBorder(
            side: BorderSide(color: RideGetherColors.borderSubtle),
          ),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: Center(
              child: Icon(
                isActive ? activeIcon : icon,
                color: color,
                size: 22,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
