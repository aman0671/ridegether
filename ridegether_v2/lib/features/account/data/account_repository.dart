import 'package:supabase_flutter/supabase_flutter.dart';

import '../domain/account_state.dart';

class AccountLinkException implements Exception {
  const AccountLinkException(this.code);

  final String code;

  @override
  String toString() => 'AccountLinkException($code)';
}

abstract interface class AccountRepository {
  AccountState get current;
  Stream<AccountState> get changes;

  Future<void> continueWithGoogle({required String redirectTo});
  Future<void> signUpWithEmail({
    required String email,
    required String password,
    required String redirectTo,
  });
  Future<void> signInWithEmailPassword({
    required String email,
    required String password,
  });
  Future<void> sendPasswordReset({
    required String email,
    required String redirectTo,
  });
  Future<void> updatePassword({required String password});

  Future<void> linkGoogle({required String redirectTo});
  Future<void> linkEmail({required String email, required String redirectTo});
  Future<void> sendExistingAccountLink({
    required String email,
    required String redirectTo,
  });
  Future<void> signOutLocal();
}

class SupabaseAccountRepository implements AccountRepository {
  SupabaseAccountRepository(this._client);

  final SupabaseClient _client;

  @override
  AccountState get current => _stateFromUser(_client.auth.currentUser);

  @override
  Stream<AccountState> get changes => _client.auth.onAuthStateChange.map(
    (event) => _stateFromUser(event.session?.user),
  );

  AccountState _stateFromUser(User? user) {
    if (user == null) return const AccountState.initial();

    final metadata = user.userMetadata ?? const <String, dynamic>{};
    final displayName =
        _nonEmptyString(metadata['full_name']) ??
        _nonEmptyString(metadata['name']);
    final avatarUrl =
        _nonEmptyString(metadata['avatar_url']) ??
        _nonEmptyString(metadata['picture']);
    final provider = _nonEmptyString(user.appMetadata['provider']);

    return AccountState(
      currentUserId: user.id,
      isAnonymous: user.isAnonymous,
      displayName: displayName,
      email: _nonEmptyString(user.email),
      avatarUrl: avatarUrl,
      authProvider: provider,
    );
  }

  String? _nonEmptyString(Object? value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  @override
  Future<void> continueWithGoogle({required String redirectTo}) async {
    try {
      final started = await _client.auth.signInWithOAuth(
        OAuthProvider.google,
        redirectTo: redirectTo,
      );
      if (!started) {
        throw const AccountLinkException('google_auth_failed');
      }
    } on AuthException catch (error) {
      throw _mapAuthError(error);
    } on AccountLinkException {
      rethrow;
    } on Object {
      throw const AccountLinkException('google_auth_failed');
    }
  }

  @override
  Future<void> signUpWithEmail({
    required String email,
    required String password,
    required String redirectTo,
  }) async {
    try {
      final response = await _client.auth.signUp(
        email: email,
        password: password,
        emailRedirectTo: redirectTo,
      );
      if (response.user == null) {
        throw const AccountLinkException('signup_failed');
      }
    } on AuthException catch (error) {
      throw _mapAuthError(error);
    } on AccountLinkException {
      rethrow;
    } on Object {
      throw const AccountLinkException('signup_failed');
    }
  }

  @override
  Future<void> signInWithEmailPassword({
    required String email,
    required String password,
  }) async {
    try {
      final response = await _client.auth.signInWithPassword(
        email: email,
        password: password,
      );
      if (response.user == null) {
        throw const AccountLinkException('invalid_credentials');
      }
    } on AuthException catch (error) {
      throw _mapAuthError(error);
    } on AccountLinkException {
      rethrow;
    } on Object {
      throw const AccountLinkException('signin_failed');
    }
  }

  @override
  Future<void> sendPasswordReset({
    required String email,
    required String redirectTo,
  }) async {
    try {
      await _client.auth.resetPasswordForEmail(email, redirectTo: redirectTo);
    } on AuthException catch (error) {
      throw _mapAuthError(error);
    } on Object {
      throw const AccountLinkException('password_reset_failed');
    }
  }

  @override
  Future<void> updatePassword({required String password}) async {
    try {
      await _client.auth.updateUser(UserAttributes(password: password));
    } on AuthException catch (error) {
      throw _mapAuthError(error);
    } on Object {
      throw const AccountLinkException('password_update_failed');
    }
  }

  @override
  Future<void> linkGoogle({required String redirectTo}) async {
    try {
      final linked = await _client.auth.linkIdentity(
        OAuthProvider.google,
        redirectTo: redirectTo,
      );
      if (!linked) throw const AccountLinkException('link_failed');
    } on AuthException catch (error) {
      throw _mapError(error);
    } on AccountLinkException {
      rethrow;
    } on Object {
      throw const AccountLinkException('link_failed');
    }
  }

  @override
  Future<void> linkEmail({
    required String email,
    required String redirectTo,
  }) async {
    try {
      await _client.auth.updateUser(
        UserAttributes(email: email),
        emailRedirectTo: redirectTo,
      );
    } on AuthException catch (error) {
      throw _mapError(error);
    } on Object {
      throw const AccountLinkException('link_failed');
    }
  }

  @override
  Future<void> sendExistingAccountLink({
    required String email,
    required String redirectTo,
  }) async {
    try {
      await _client.auth.signInWithOtp(
        email: email,
        emailRedirectTo: redirectTo,
      );
    } on Object {
      throw const AccountLinkException('existing_account_link_failed');
    }
  }

  @override
  Future<void> signOutLocal() async {
    await _client.auth.signOut(scope: SignOutScope.local);
  }

  AccountLinkException _mapAuthError(AuthException error) {
    final message = error.message.toLowerCase();

    if (message.contains('already') ||
        message.contains('exists') ||
        message.contains('registered')) {
      return const AccountLinkException('existing_account');
    }

    if (message.contains('invalid login credentials') ||
        message.contains('invalid credentials')) {
      return const AccountLinkException('invalid_credentials');
    }

    if (message.contains('email not confirmed') ||
        message.contains('email_not_confirmed')) {
      return const AccountLinkException('email_not_confirmed');
    }

    if (message.contains('different from the old password') ||
        message.contains('same_password')) {
      return const AccountLinkException('same_password');
    }

    if (message.contains('password') &&
        (message.contains('weak') ||
            message.contains('short') ||
            message.contains('least'))) {
      return const AccountLinkException('weak_password');
    }

    if (message.contains('provider') &&
        (message.contains('disabled') || message.contains('not enabled'))) {
      return const AccountLinkException('provider_disabled');
    }

    return const AccountLinkException('auth_failed');
  }

  AccountLinkException _mapError(AuthException error) {
    final message = error.message.toLowerCase();
    if (message.contains('already') ||
        message.contains('exists') ||
        message.contains('taken') ||
        message.contains('registered')) {
      return const AccountLinkException('existing_account');
    }
    return const AccountLinkException('link_failed');
  }
}
