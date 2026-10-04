import 'package:supabase_flutter/supabase_flutter.dart';

import '../account/application/account_controller.dart';

abstract interface class AuthClient {
  String? get currentUserId;
  bool get currentUserIsAnonymous;
  Future<String> restoreExistingSession();
  Future<String> signInAnonymously();
  Future<void> signOutLocal();
}

class SupabaseAuthClient implements AuthClient {
  SupabaseAuthClient(this._client);
  final SupabaseClient _client;

  @override
  String? get currentUserId => _client.auth.currentUser?.id;

  @override
  bool get currentUserIsAnonymous =>
      _client.auth.currentUser?.isAnonymous ?? true;

  @override
  Future<String> restoreExistingSession() async {
    final response = await _client.auth.refreshSession();
    final userId = response.user?.id;
    if (userId == null) {
      throw StateError('Authentication could not be restored.');
    }
    return userId;
  }

  @override
  Future<String> signInAnonymously() async {
    final response = await _client.auth.signInAnonymously();
    return response.user!.id;
  }

  @override
  Future<void> signOutLocal() =>
      _client.auth.signOut(scope: SignOutScope.local);
}

class AuthBootstrap {
  AuthBootstrap(this._client, {this._accountController});

  final AuthClient _client;
  final AccountController? _accountController;
  Future<String>? _authenticationAttempt;
  String? _validatedUserId;

  String? get currentUserId => _client.currentUserId;
  bool get currentUserIsAnonymous => _client.currentUserIsAnonymous;

  Future<String> ensureAuthenticatedUserId() {
    final current = _client.currentUserId;
    if (current != null && current == _validatedUserId) {
      return Future.value(current);
    }

    final pending = _authenticationAttempt;
    if (pending != null) return pending;

    late final Future<String> tracked;
    tracked = _validateOrCreateSession().whenComplete(() {
      if (identical(_authenticationAttempt, tracked)) {
        _authenticationAttempt = null;
      }
    });
    _authenticationAttempt = tracked;
    return tracked;
  }

  Future<String> _validateOrCreateSession() async {
    final existing = _client.currentUserId;
    if (existing != null) {
      final restored = await _client.restoreExistingSession();
      if (restored != existing) {
        throw StateError('Authentication identity changed during restoration.');
      }
      _validatedUserId = restored;
      await _accountController?.handleAuthStateChange(
        userId: restored,
        isAnonymous: _client.currentUserIsAnonymous,
      );
      return restored;
    }

    final created = await _client.signInAnonymously();
    _validatedUserId = created;
    await _accountController?.handleAuthStateChange(
      userId: created,
      isAnonymous: true,
    );
    return created;
  }

  Future<bool> recoverRejectedAnonymousSession(String rejectedUserId) async {
    final current = _client.currentUserId;

    // Another request may already have replaced the rejected session.
    if (current != rejectedUserId) {
      return current != null;
    }

    // Never silently replace a real linked/signed-in account.
    if (!_client.currentUserIsAnonymous) {
      return false;
    }

    await _client.signOutLocal();
    final created = await _client.signInAnonymously();
    _validatedUserId = created;

    await _accountController?.handleAuthStateChange(
      userId: created,
      isAnonymous: true,
    );

    return true;
  }
}
