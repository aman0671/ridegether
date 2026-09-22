import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/ride_gether_colors.dart';
import '../../../core/theme/ride_gether_spacing.dart';
import '../../../core/widgets/ambient_background.dart';
import '../../../core/widgets/brand_gradient_button.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: AmbientBackground(
        child: SafeArea(
          child: Center(
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: RideGetherSpacing.screenMargin(context),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 400),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // A single Text.rich so the plain string "RideGether" still
                    // matches find.text('RideGether') in existing smoke tests.
                    Text.rich(
                      TextSpan(
                        style: Theme.of(context).textTheme.displayLarge,
                        children: const [
                          TextSpan(text: 'Ride'),
                          TextSpan(
                            text: 'Gether',
                            style: TextStyle(
                              color: RideGetherColors.accentSolid,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: RideGetherSpacing.xxxl),
                    SizedBox(
                      width: double.infinity,
                      child: BrandGradientButton(
                        label: 'Create Ride',
                        onPressed: () => context.go('/create'),
                      ),
                    ),
                    const SizedBox(height: RideGetherSpacing.lg),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        onPressed: () => context.go('/join'),
                        child: const Text('Join Ride'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
