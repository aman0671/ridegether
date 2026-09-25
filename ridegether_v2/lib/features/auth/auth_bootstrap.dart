import 'package:supabase_flutter/supabase_flutter.dart';

import '../account/application/account_controller.dart';

abstract interface class AuthClient {
  String? get currentUserId;
  bool get currentUserIsAnonymous;
  Future<String> signInAnonymously();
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
  Future<String> signInAnonymously() async {
    final response = await _client.auth.signInAnonymously();
    return response.user!.id;
  }
}

class AuthBootstrap {
  AuthBootstrap(this._client, {this._accountController});

  final AuthClient _client;
  final AccountController? _accountController;

  Future<String> ensureAuthenticatedUserId() async {
    final existing = _client.currentUserId;
    if (existing != null) {
      await _accountController?.handleAuthStateChange(
        userId: existing,
        isAnonymous: _client.currentUserIsAnonymous,
      );
      return existing;
    }

    final created = await _client.signInAnonymously();
    await _accountController?.handleAuthStateChange(
      userId: created,
      isAnonymous: true,
    );
    return created;
  }
}
