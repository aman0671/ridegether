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
const _externalLinksChannel = MethodChannel(
  'app.ridegether.mobile/external_links',
);

typedef ExternalUrlLauncher = Future<bool> Function(Uri url, LaunchMode mode);

enum _AccountAuthMode { signUp, signIn }

class AccountScreen extends StatefulWidget {
  const AccountScreen({
    super.key,
    required this.accountController,
    required this.rideApi,
    required this.sessionController,
    required this.onDeletionComplete,
    required this.onReturnHome,
    this.initialSignIn = false,
    this.initialRecovery = false,
    this.launchExternal,
  });

  final AccountController accountController;
  final RideApi rideApi;
  final RideSessionController sessionController;
  final Future<void> Function() onDeletionComplete;
  final VoidCallback onReturnHome;
  final bool initialSignIn;
  final bool initialRecovery;
  final ExternalUrlLauncher? launchExternal;

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();

  late _AccountAuthMode _authMode;
  bool _signupConfirmationSent = false;
  bool _passwordResetSent = false;
  bool _passwordUpdated = false;
  bool _deleting = false;
  bool _deletionPending = false;
  bool? _pendingEndLedRides;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _authMode = widget.initialSignIn
        ? _AccountAuthMode.signIn
        : _AccountAuthMode.signUp;
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  void _backOrHome() {
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
      return;
    }
    widget.onReturnHome();
  }

  Future<void> _openExternal(String value) async {
    final uri = Uri.parse(value);
    var opened = false;
    try {
      if (widget.launchExternal != null) {
        opened = await widget.launchExternal!(
          uri,
          LaunchMode.externalApplication,
        );
      } else {
        opened =
            await _externalLinksChannel.invokeMethod<bool>(
              'openExternal',
              <String, Object?>{'url': value},
            ) ??
            false;
      }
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

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          isLeader ? 'End ride and delete account?' : 'Delete account?',
        ),
        content: Text(
          isLeader
              ? 'This will end the ride for everyone and permanently delete your RideGether account and associated data.'
              : hasRide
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
            child: Text(
              isLeader ? 'End ride and delete account' : 'Delete account',
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _deleteAccount(endLedRides: isLeader);
  }

  Future<void> _deleteAccount({required bool endLedRides}) async {
    setState(() {
      _deleting = true;
      _deletionPending = false;
      _errorMessage = null;
    });
    try {
      final result = await widget.rideApi.deleteAccount(
        endLedRides: endLedRides,
      );
      if (result == AccountDeletionResult.pending) {
        if (!mounted) return;
        setState(() {
          _deleting = false;
          _deletionPending = true;
          _pendingEndLedRides = endLedRides;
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

  Future<void> _continueWithGoogle() async {
    await widget.accountController.continueWithGoogle(
      redirectTo: _loginRedirect,
    );
  }

  Future<void> _submitEmailAuth() async {
    setState(() => _passwordResetSent = false);

    if (_authMode == _AccountAuthMode.signUp) {
      await widget.accountController.signUpWithEmail(
        email: _emailController.text,
        password: _passwordController.text,
        confirmPassword: _confirmPasswordController.text,
        redirectTo: _loginRedirect,
      );

      if (!mounted) return;

      if (widget.accountController.state.errorCode == null &&
          widget.accountController.state.isAnonymous) {
        setState(() {
          _signupConfirmationSent = true;
          _authMode = _AccountAuthMode.signIn;
          _passwordController.clear();
          _confirmPasswordController.clear();
        });
      }

      return;
    }

    await widget.accountController.signInWithEmailPassword(
      email: _emailController.text,
      password: _passwordController.text,
    );
  }

  Future<void> _forgotPassword() async {
    await widget.accountController.sendPasswordReset(
      email: _emailController.text,
      redirectTo: _loginRedirect,
    );

    if (!mounted) return;
    if (widget.accountController.state.errorCode == null) {
      setState(() => _passwordResetSent = true);
    }
  }

  Future<void> _updatePassword() async {
    setState(() => _passwordUpdated = false);

    await widget.accountController.updatePassword(
      password: _passwordController.text,
      confirmPassword: _confirmPasswordController.text,
    );

    if (!mounted) return;
    if (widget.accountController.state.errorCode == null) {
      _passwordController.clear();
      _confirmPasswordController.clear();
      setState(() => _passwordUpdated = true);
    }
  }

  Future<void> _signOut() async {
    await widget.accountController.signOut();

    if (!mounted) return;
    if (widget.accountController.state.errorCode == null &&
        widget.accountController.state.isAnonymous) {
      widget.onReturnHome();
    }
  }

  void _setAuthMode(_AccountAuthMode mode) {
    setState(() {
      _authMode = mode;
      _signupConfirmationSent = false;
      _passwordResetSent = false;
      _passwordController.clear();
      _confirmPasswordController.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          key: const Key('accountBackButton'),
          tooltip: 'Back',
          onPressed: _backOrHome,
          icon: const Icon(Icons.arrow_back),
        ),
        title: const Text('Account'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          ListenableBuilder(
            listenable: widget.accountController,
            builder: (context, _) => _buildIdentitySection(context),
          ),
          const SizedBox(height: 24),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.privacy_tip_outlined),
            title: const Text('Privacy Policy'),
            trailing: const Icon(Icons.open_in_new),
            onTap: () => _openExternal(rideGetherPrivacyUrl),
          ),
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
              onPressed: () =>
                  _deleteAccount(endLedRides: _pendingEndLedRides ?? false),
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
            if (!_deleting && _pendingEndLedRides != null)
              TextButton(
                onPressed: () =>
                    _deleteAccount(endLedRides: _pendingEndLedRides!),
                child: const Text('Retry deletion'),
              ),
          ],
        ],
      ),
    );
  }

  String _profileDisplayName(String? displayName, String? email) {
    final name = displayName?.trim();
    if (name != null && name.isNotEmpty) return name;

    final address = email?.trim();
    if (address != null && address.isNotEmpty) {
      final localPart = address.split('@').first.trim();
      if (localPart.isNotEmpty) return localPart;
    }

    return 'RideGether rider';
  }

  String _profileInitials(String displayName) {
    final words = displayName
        .trim()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toList();

    if (words.isEmpty) return 'R';
    if (words.length == 1) {
      final word = words.first;
      return word.substring(0, word.length >= 2 ? 2 : 1).toUpperCase();
    }

    return '${words.first[0]}${words.last[0]}'.toUpperCase();
  }

  String _providerLabel(String? provider) {
    switch (provider?.trim().toLowerCase()) {
      case 'google':
        return 'Google account';
      case 'email':
        return 'Email account';
      default:
        return 'Signed in';
    }
  }

  Widget _buildIdentitySection(BuildContext context) {
    final state = widget.accountController.state;

    if (widget.initialRecovery) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Reset password', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 6),
          const Text('Enter a new password for your RideGether account.'),
          const SizedBox(height: 20),
          TextField(
            key: const Key('recoveryPasswordField'),
            controller: _passwordController,
            obscureText: true,
            autofillHints: const [AutofillHints.newPassword],
            enabled: !state.isBusy,
            decoration: const InputDecoration(
              labelText: 'New password',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('recoveryConfirmPasswordField'),
            controller: _confirmPasswordController,
            obscureText: true,
            autofillHints: const [AutofillHints.newPassword],
            enabled: !state.isBusy,
            decoration: const InputDecoration(
              labelText: 'Confirm new password',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('updatePasswordButton'),
            onPressed: state.isBusy ? null : _updatePassword,
            child: const Text('Update password'),
          ),
          if (state.isBusy) ...[
            const SizedBox(height: 12),
            const Center(child: CircularProgressIndicator()),
          ],
          if (_passwordUpdated) ...[
            const SizedBox(height: 12),
            const Text(
              'Password updated successfully.',
              key: Key('passwordUpdatedMessage'),
            ),
            const SizedBox(height: 12),
            FilledButton(
              key: const Key('passwordRecoveryContinueButton'),
              onPressed: widget.onReturnHome,
              child: const Text('Continue'),
            ),
          ],
          if (state.errorCode != null) ...[
            const SizedBox(height: 12),
            Text(
              _accountErrorText(state.errorCode!),
              key: const Key('accountLinkError'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      );
    }

    if (!state.isAnonymous) {
      final displayName = _profileDisplayName(state.displayName, state.email);
      final initials = _profileInitials(displayName);
      final email = state.email?.trim();
      final avatarUrl = state.avatarUrl?.trim();
      final providerLabel = _providerLabel(state.authProvider);
      final colorScheme = Theme.of(context).colorScheme;
      final textTheme = Theme.of(context).textTheme;

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Card(
            key: const Key('accountProfileCard'),
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    key: const Key('accountProfileAvatar'),
                    radius: 30,
                    foregroundImage: avatarUrl == null || avatarUrl.isEmpty
                        ? null
                        : NetworkImage(avatarUrl),
                    child: Text(
                      initials,
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          displayName,
                          key: const Key('accountProfileName'),
                          style: textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (email != null && email.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            email,
                            key: const Key('accountProfileEmail'),
                            style: textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: colorScheme.secondaryContainer,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.verified_user_outlined,
                                  size: 15,
                                  color: colorScheme.onSecondaryContainer,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  providerLabel,
                                  key: const Key('accountProfileProvider'),
                                  style: textTheme.labelMedium?.copyWith(
                                    color: colorScheme.onSecondaryContainer,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const Key('signOutButton'),
            onPressed: state.isBusy ? null : _signOut,
            icon: const Icon(Icons.logout),
            label: const Text('Sign out'),
          ),
          if (state.isBusy) ...[
            const SizedBox(height: 12),
            const Center(child: CircularProgressIndicator()),
          ],
          if (state.errorCode != null) ...[
            const SizedBox(height: 12),
            Text(
              _accountErrorText(state.errorCode!),
              key: const Key('accountLinkError'),
              style: TextStyle(color: colorScheme.error),
            ),
          ],
        ],
      );
    }
    final signingUp = _authMode == _AccountAuthMode.signUp;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Your account', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 6),
        const Text(
          'Create an account or sign in to keep access when you reinstall RideGether or change phones.',
        ),
        const SizedBox(height: 20),

        SegmentedButton<_AccountAuthMode>(
          key: const Key('accountAuthMode'),
          segments: const [
            ButtonSegment(
              value: _AccountAuthMode.signUp,
              label: Text('Sign up'),
              icon: Icon(Icons.person_add_outlined),
            ),
            ButtonSegment(
              value: _AccountAuthMode.signIn,
              label: Text('Sign in'),
              icon: Icon(Icons.login_outlined),
            ),
          ],
          selected: {_authMode},
          onSelectionChanged: state.isBusy
              ? null
              : (selection) => _setAuthMode(selection.first),
        ),

        const SizedBox(height: 20),

        OutlinedButton.icon(
          key: const Key('continueWithGoogleButton'),
          onPressed: state.isBusy ? null : _continueWithGoogle,
          icon: const Icon(Icons.account_circle_outlined),
          label: const Text('Continue with Google'),
        ),

        const SizedBox(height: 16),

        Row(
          children: [
            const Expanded(child: Divider()),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text('or', style: Theme.of(context).textTheme.bodySmall),
            ),
            const Expanded(child: Divider()),
          ],
        ),

        const SizedBox(height: 16),

        TextField(
          key: const Key('accountEmailField'),
          controller: _emailController,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          enabled: !state.isBusy,
          decoration: const InputDecoration(
            labelText: 'Email',
            border: OutlineInputBorder(),
          ),
        ),

        const SizedBox(height: 12),

        TextField(
          key: const Key('accountPasswordField'),
          controller: _passwordController,
          obscureText: true,
          autofillHints: signingUp
              ? const [AutofillHints.newPassword]
              : const [AutofillHints.password],
          enabled: !state.isBusy,
          decoration: const InputDecoration(
            labelText: 'Password',
            border: OutlineInputBorder(),
          ),
        ),

        if (signingUp) ...[
          const SizedBox(height: 12),
          TextField(
            key: const Key('accountConfirmPasswordField'),
            controller: _confirmPasswordController,
            obscureText: true,
            autofillHints: const [AutofillHints.newPassword],
            enabled: !state.isBusy,
            decoration: const InputDecoration(
              labelText: 'Confirm password',
              border: OutlineInputBorder(),
            ),
          ),
        ],

        if (!signingUp)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(
              key: const Key('forgotPasswordButton'),
              onPressed: state.isBusy ? null : _forgotPassword,
              child: const Text('Forgot password?'),
            ),
          )
        else
          const SizedBox(height: 16),

        FilledButton(
          key: const Key('emailAuthSubmitButton'),
          onPressed: state.isBusy ? null : _submitEmailAuth,
          child: Text(signingUp ? 'Create account' : 'Sign in'),
        ),

        if (state.isBusy) ...[
          const SizedBox(height: 12),
          const Center(child: CircularProgressIndicator()),
        ],

        if (_signupConfirmationSent) ...[
          const SizedBox(height: 12),
          const Text(
            'Account created. Check your email to verify your address, then sign in.',
            key: Key('signupConfirmationMessage'),
          ),
        ],

        if (_passwordResetSent) ...[
          const SizedBox(height: 12),
          const Text(
            "If an account exists for this email, we'll send a password reset link. Check your inbox.",
            key: Key('passwordResetSentMessage'),
          ),
        ],

        if (state.errorCode != null) ...[
          const SizedBox(height: 12),
          Text(
            _accountErrorText(state.errorCode!),
            key: const Key('accountLinkError'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
      ],
    );
  }

  String _accountErrorText(String code) => switch (code) {
    'invalid_email' => 'Enter a valid email address.',
    'password_required' => 'Enter your password.',
    'password_mismatch' => 'Passwords do not match.',
    'weak_password' => 'Choose a stronger password.',
    'same_password' =>
      'New password must be different from your current password.',
    'existing_account' =>
      'An account already exists with this email. Use Sign in instead.',
    'invalid_credentials' => 'Incorrect email or password.',
    'email_not_confirmed' => 'Verify your email address before signing in.',
    'provider_disabled' => 'This sign-in method is not available right now.',
    'identity_in_use_active_ride' =>
      'Finish your active ride before changing accounts.',
    'password_reset_failed' =>
      'Could not send the password reset email. Please try again.',
    'password_update_failed' =>
      'Could not update your password. Please try again.',
    'sign_out_failed' => 'Could not sign out. Please try again.',
    'google_auth_failed' => 'Could not continue with Google. Please try again.',
    'signup_failed' => 'Could not create your account. Please try again.',
    'signin_failed' => 'Could not sign in. Please try again.',
    _ => 'Could not complete this account action. Please try again.',
  };
}
