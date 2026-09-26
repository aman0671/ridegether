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

  Future<void> linkGoogle({required String redirectTo});
  Future<void> linkEmail({required String email, required String redirectTo});
  Future<void> sendExistingAccountLink({
    required String email,
    required String redirectTo,
  });
  Future<void> signInWithPassword({
    required String email,
    required String password,
  });
  Future<void> signOutLocal();
}

class SupabaseAccountRepository implements AccountRepository {
  SupabaseAccountRepository(this._client);

  final SupabaseClient _client;

  @override
  AccountState get current {
    final user = _client.auth.currentUser;
    return AccountState(
      currentUserId: user?.id,
      isAnonymous: user?.isAnonymous ?? true,
    );
  }

  @override
  Stream<AccountState> get changes =>
      _client.auth.onAuthStateChange.map((event) {
        final user = event.session?.user;
        return AccountState(
          currentUserId: user?.id,
          isAnonymous: user?.isAnonymous ?? true,
        );
      });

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
  Future<void> signInWithPassword({
    required String email,
    required String password,
  }) async {
    try {
      await _client.auth.signInWithPassword(email: email, password: password);
    } on Object {
      throw const AccountLinkException('sign_in_failed');
    }
  }

  @override
  Future<void> signOutLocal() async {
    await _client.auth.signOut(scope: SignOutScope.local);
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
