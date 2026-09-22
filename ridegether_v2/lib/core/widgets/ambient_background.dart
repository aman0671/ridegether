import 'package:flutter/material.dart';

import '../theme/ride_gether_colors.dart';

/// The one reusable ambient background treatment from spec 3.7: a soft,
/// low-opacity radial glow suggesting the logo's horizon without depicting
/// it literally. Used only on form/pre-ride screens (Home, Create Ride,
/// Join Ride, Waiting Room) — never on Live Navigation, dialogs, sheets, or
/// Route Choice's map view.
class AmbientBackground extends StatelessWidget {
  const AmbientBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(color: RideGetherColors.bgBase),
      child: Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            child: Align(
              alignment: const Alignment(0, 1.4),
              child: Container(
                width: 900,
                height: 900,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      RideGetherColors.accentGradientStart.withValues(
                        alpha: 0.06,
                      ),
                      RideGetherColors.accentGradientStart.withValues(
                        alpha: 0,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          child,
        ],
      ),
    );
  }
}
