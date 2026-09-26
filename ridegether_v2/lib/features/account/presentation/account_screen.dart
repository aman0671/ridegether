import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/api/api_failure.dart';
import '../../rides/application/ride_session_controller.dart';
import '../../rides/data/ride_api.dart';
import '../application/account_controller.dart';

const rideGetherPrivacyUrl = 'https://ridegether.netlify.app/privacy';
const rideGetherDeletionHelpUrl =
    'https://ridegether.netlify.app/delete-account';
const _loginRedirect = 'app.ridegether.mobile://login-callback';

typedef ExternalUrlLauncher = Future<bool> Function(Uri url, LaunchMode mode);

class AccountScreen extends StatefulWidget {
  const AccountScreen({
    super.key,
    required this.accountController,
    required this.rideApi,
    required this.sessionController,
    required this.onDeletionComplete,
    required this.onReturnHome,
    this.launchExternal,
  });

  final AccountController accountController;
  final RideApi rideApi;
  final RideSessionController sessionController;
  final Future<void> Function() onDeletionComplete;
  final VoidCallback onReturnHome;
  final ExternalUrlLauncher? launchExternal;

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _showEmailEntry = false;
  bool _showPasswordEntry = false;
  bool _deleting = false;
  bool _deletionPending = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    widget.accountController.addListener(_handleAccountStateChanged);
  }

  @override
  void didUpdateWidget(covariant AccountScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountController == widget.accountController) return;
    oldWidget.accountController.removeListener(_handleAccountStateChanged);
    widget.accountController.addListener(_handleAccountStateChanged);
  }

  void _handleAccountStateChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.accountController.removeListener(_handleAccountStateChanged);
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _openExternal(String value) async {
    final uri = Uri.parse(value);
    var opened = false;
    try {
      opened = await (widget.launchExternal ?? launchUrl)(
        uri,
        LaunchMode.externalApplication,
      );
    } on Object {
      opened = false;
    }
    if (!mounted || opened) return;

    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Unable to open link'),
        content: SelectableText(value),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: value));
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text('Copy link'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDeletion() async {
    final rideState = widget.sessionController.state;
    final hasRide =
        rideState.status == RideSessionStatus.activeRide ||
        rideState.status == RideSessionStatus.waitingRoom;
    final currentMember = rideState.members
        .where((member) => member.id == rideState.myMemberId)
        .firstOrNull;
    final isLeader = hasRide && currentMember?.isLeader == true;

    if (isLeader) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('End the ride before deleting your account'),
          content: const Text(
            'You are leading an active ride. End the ride from the ride screen, then return here to delete your account.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete account?'),
        content: Text(
          hasRide
              ? 'You will leave the ride, and your account data will be deleted.'
              : 'Your RideGether account and associated data will be permanently deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete account'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _deleteAccount();
  }

  Future<void> _deleteAccount() async {
    setState(() {
      _deleting = true;
      _deletionPending = false;
      _errorMessage = null;
    });
    try {
      final result = await widget.rideApi.deleteAccount();
      if (result == AccountDeletionResult.pending) {
        if (!mounted) return;
        setState(() {
          _deleting = false;
          _deletionPending = true;
        });
        return;
      }

      await widget.onDeletionComplete();
      await widget.accountController.signOutAfterDeletion();
      if (widget.accountController.state.errorCode == 'sign_out_failed') {
        throw const ApiFailure(
          'Account deletion completed, but local sign-out failed. Please restart the app before continuing.',
        );
      }
      if (mounted) widget.onReturnHome();
    } on ApiFailure catch (error) {
      if (!mounted) return;
      setState(() {
        _deleting = false;
        _errorMessage = error.message;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _deleting = false;
        _errorMessage = 'Could not confirm account deletion. Check your connection and retry.';
      });
    }
  }

  Future<void> _linkEmail() async {
    await widget.accountController.linkEmail(
      email: _emailController.text,
      redirectTo: _loginRedirect,
    );
  }

  Future<void> _signInWithPassword() async {
    await widget.accountController.signInWithPassword(
      email: _emailController.text,
      password: _passwordController.text,
    );
    if (!widget.accountController.state.isAnonymous) {
      TextInput.finishAutofillContext();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isAnonymous = widget.accountController.state.isAnonymous;
    return Scaffold(
      appBar: AppBar(title: const Text('Account')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          _buildIdentitySection(context),
          const SizedBox(height: 24),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.privacy_tip_outlined),
            title: const Text('Privacy Policy'),
            trailing: const Icon(Icons.open_in_new),
            onTap: () => _openExternal(rideGetherPrivacyUrl),
          ),
          if (!isAnonymous) ...[
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('Account deletion help'),
              trailing: const Icon(Icons.open_in_new),
              onTap: () => _openExternal(rideGetherDeletionHelpUrl),
            ),
            const Divider(),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('deleteAccountButton'),
              onPressed: _deleting ? null : _confirmDeletion,
              icon: const Icon(Icons.delete_forever_outlined),
              label: const Text('Delete account'),
            ),
            if (_deleting) ...[
              const SizedBox(height: 16),
              const Center(child: CircularProgressIndicator()),
              const Center(child: Text('Processing account deletion...')),
            ],
            if (_deletionPending && !_deleting) ...[
              const SizedBox(height: 16),
              const Text(
                'Deletion is still processing. Your account has not been confirmed deleted. Retry to check the cleanup status.',
                key: Key('deletionPendingMessage'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                key: const Key('retryDeletionButton'),
                onPressed: _deleteAccount,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry deletion'),
              ),
            ],
            if (_errorMessage case final message?) ...[
              const SizedBox(height: 16),
              Text(
                message,
                key: const Key('accountActionError'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              if (!_deleting)
                TextButton(
                  onPressed: _deleteAccount,
                  child: const Text('Retry deletion'),
                ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildIdentitySection(BuildContext context) {
    final state = widget.accountController.state;
    if (!state.isAnonymous) {
      return const ListTile(
        leading: Icon(Icons.verified_user_outlined),
        title: Text('Account linked'),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Secure your account',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: state.isBusy
              ? null
              : () => widget.accountController.linkGoogle(
                  redirectTo: _loginRedirect,
                ),
          icon: const Icon(Icons.account_circle_outlined),
          label: const Text('Continue with Google'),
        ),
        TextButton(
          onPressed: state.isBusy
              ? null
              : () => setState(() {
                  _showEmailEntry = true;
                  _showPasswordEntry = false;
                }),
          child: const Text('Use email'),
        ),
        TextButton(
          onPressed: state.isBusy
              ? null
              : () => setState(() {
                  _showEmailEntry = false;
                  _showPasswordEntry = true;
                }),
          child: const Text('Sign in with password'),
        ),
        if (_showEmailEntry) ...[
          TextField(
            key: const Key('accountEmailField'),
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            decoration: const InputDecoration(labelText: 'Email'),
          ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton.icon(
              onPressed: state.isBusy ? null : _linkEmail,
              icon: const Icon(Icons.send_outlined),
              label: const Text('Send link'),
            ),
          ),
        ],
        if (_showPasswordEntry)
          AutofillGroup(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const Key('accountPasswordEmailField'),
                  controller: _emailController,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [
                    AutofillHints.username,
                    AutofillHints.email,
                  ],
                  decoration: const InputDecoration(labelText: 'Email'),
                ),
                TextField(
                  key: const Key('accountPasswordField'),
                  controller: _passwordController,
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  autofillHints: const [AutofillHints.password],
                  decoration: const InputDecoration(labelText: 'Password'),
                  onSubmitted: state.isBusy
                      ? null
                      : (_) => _signInWithPassword(),
                ),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FilledButton(
                    key: const Key('accountPasswordSignInButton'),
                    onPressed: state.isBusy ? null : _signInWithPassword,
                    child: const Text('Sign in'),
                  ),
                ),
              ],
            ),
          ),
        if (state.errorCode != null)
          Text(
            _accountErrorText(state.errorCode!),
            key: const Key('accountLinkError'),
          ),
      ],
    );
  }

  String _accountErrorText(String code) => switch (code) {
    'invalid_email' => 'Enter a valid email address.',
    'identity_in_use_active_ride' =>
      'Finish your active ride before switching to an existing account.',
    'existing_account' => 'A sign-in link was sent to that email address.',
    'invalid_credentials' => 'Enter a valid email address and password.',
    'sign_in_failed' => 'Could not sign in. Check your details and try again.',
    _ => 'Could not link this account. Please try again.',
  };
}
