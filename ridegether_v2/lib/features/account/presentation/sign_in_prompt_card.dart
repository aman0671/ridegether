import 'package:flutter/material.dart';

import '../application/account_controller.dart';

class SignInPromptCard extends StatefulWidget {
  const SignInPromptCard({
    super.key,
    required this.accountController,
    required this.onDismiss,
  });

  final AccountController accountController;
  final VoidCallback onDismiss;

  @override
  State<SignInPromptCard> createState() => _SignInPromptCardState();
}

class _SignInPromptCardState extends State<SignInPromptCard> {
  static const _redirectTo = 'app.ridegether.mobile://login-callback';

  final _emailController = TextEditingController();
  bool _showEmailEntry = false;

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      key: const Key('signInPromptCard'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Secure your account',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: 'Dismiss account reminder',
                  onPressed: widget.onDismiss,
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Sign in to keep access if you reinstall RideGether or change phones.',
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                OutlinedButton.icon(
                  onPressed: widget.accountController.state.isBusy
                      ? null
                      : () => widget.accountController.linkGoogle(
                          redirectTo: _redirectTo,
                        ),
                  icon: const Icon(Icons.account_circle_outlined),
                  label: const Text('Continue with Google'),
                ),
                TextButton(
                  onPressed: widget.accountController.state.isBusy
                      ? null
                      : () => setState(() => _showEmailEntry = true),
                  child: const Text('Use email'),
                ),
              ],
            ),
            if (_showEmailEntry) ...[
              const SizedBox(height: 8),
              TextField(
                key: const Key('signInPromptEmailField'),
                controller: _emailController,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                decoration: const InputDecoration(labelText: 'Email'),
              ),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  onPressed: widget.accountController.state.isBusy
                      ? null
                      : () => widget.accountController.linkEmail(
                          email: _emailController.text,
                          redirectTo: _redirectTo,
                        ),
                  icon: const Icon(Icons.send_outlined),
                  label: const Text('Send link'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
