import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../account/application/account_controller.dart';
import '../../account/application/sign_in_prompt_controller.dart';
import '../../account/presentation/sign_in_prompt_card.dart';
import '../../../core/theme/ride_gether_colors.dart';
import '../../../core/theme/ride_gether_spacing.dart';
import '../../../core/widgets/ambient_background.dart';
import '../../../core/widgets/brand_gradient_button.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    this.accountController,
    this.signInPromptController,
  });

  final AccountController? accountController;
  final SignInPromptController? signInPromptController;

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
                              onPressed: () => context.go('/account'),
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
                accountController: accountController,
                onDismiss: _dismissPrompt,
              ),
            );
          },
        );
      },
    );
  }
}
