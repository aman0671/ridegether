import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../account/application/account_controller.dart';
import '../../account/application/sign_in_prompt_controller.dart';
import '../../account/presentation/sign_in_prompt_card.dart';
import '../application/ride_session_controller.dart';
import '../../../core/theme/ride_gether_colors.dart';
import '../../../core/theme/ride_gether_spacing.dart';
import '../../../core/widgets/ambient_background.dart';
import '../../../core/widgets/brand_gradient_button.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    this.accountController,
    this.signInPromptController,
    this.sessionController,
  });

  final AccountController? accountController;
  final SignInPromptController? signInPromptController;
  final RideSessionController? sessionController;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final Future<bool> _initialPromptDecision;
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    final accountController = widget.accountController;
    final promptController = widget.signInPromptController;
    _initialPromptDecision =
        accountController == null || promptController == null
        ? Future<bool>.value(false)
        : promptController.shouldShow(
            isAnonymous: accountController.state.isAnonymous,
          );
    widget.sessionController?.addListener(_followRideFromVisibleHome);
  }

  @override
  void didUpdateWidget(covariant HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sessionController != widget.sessionController) {
      oldWidget.sessionController?.removeListener(_followRideFromVisibleHome);
      widget.sessionController?.addListener(_followRideFromVisibleHome);
    }
  }

  void _followRideFromVisibleHome() {
    if (!mounted || !_isCurrentHome()) {
      return;
    }
    final state = widget.sessionController?.state;
    final rideId = state?.ride?.id;
    if (rideId == null) return;
    final target = switch (state!.status) {
      RideSessionStatus.waitingRoom => '/ride/$rideId/waiting',
      RideSessionStatus.activeRide => '/ride/$rideId/live',
      _ => null,
    };
    if (target == null) return;
    context.go(target);
  }

  bool _isCurrentHome() {
    final configuration = GoRouter.of(context)
        .routerDelegate
        .currentConfiguration;
    return configuration.isNotEmpty &&
        configuration.last.matchedLocation == '/';
  }

  @override
  void dispose() {
    widget.sessionController?.removeListener(_followRideFromVisibleHome);
    super.dispose();
  }

  Future<void> _dismissPrompt() async {
    setState(() => _dismissed = true);
    await widget.signInPromptController?.dismiss();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: AmbientBackground(
        child: SafeArea(
          child: SingleChildScrollView(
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
                      if (widget.accountController != null)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            IconButton(
                              key: const Key('homeAccountButton'),
                              tooltip: 'Account',
                              onPressed: () => context.push('/account'),
                              icon: const Icon(Icons.person_outline),
                            ),
                          ],
                        ),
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
                      _buildPrompt(context),
                      const SizedBox(height: RideGetherSpacing.xxxl),
                      SizedBox(
                        width: double.infinity,
                        child: BrandGradientButton(
                          label: 'Create Ride',
                          onPressed: () => context.push('/create'),
                        ),
                      ),
                      const SizedBox(height: RideGetherSpacing.lg),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton(
                          onPressed: () => context.push('/join'),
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
      ),
    );
  }

  Widget _buildPrompt(BuildContext context) {
    final accountController = widget.accountController;
    if (accountController == null) return const SizedBox.shrink();

    return AnimatedBuilder(
      animation: accountController,
      builder: (context, child) {
        if (!accountController.state.isAnonymous || _dismissed) {
          return const SizedBox.shrink();
        }
        return FutureBuilder<bool>(
          future: _initialPromptDecision,
          builder: (context, snapshot) {
            if (snapshot.data != true) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(
                top: RideGetherSpacing.xl,
                bottom: RideGetherSpacing.xl,
              ),
              child: SignInPromptCard(
                onSignUp: () => context.push('/account'),
                onSignIn: () => context.push('/account?mode=signin'),
                onDismiss: _dismissPrompt,
              ),
            );
          },
        );
      },
    );
  }
}
