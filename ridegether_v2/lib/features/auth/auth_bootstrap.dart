import 'package:supabase_flutter/supabase_flutter.dart';

abstract interface class AuthClient {
  String? get currentUserId;
  Future<String> signInAnonymously();
}

class SupabaseAuthClient implements AuthClient {
  SupabaseAuthClient(this._client);
  final SupabaseClient _client;

  @override
  String? get currentUserId => _client.auth.currentUser?.id;

  @override
  Future<String> signInAnonymously() async {
    final response = await _client.auth.signInAnonymously();
    return response.user!.id;
  }
}

class AuthBootstrap {
  AuthBootstrap(this._client);
  final AuthClient _client;

  Future<String> ensureAuthenticatedUserId() async {
    final existing = _client.currentUserId;
    if (existing != null) return existing;
    return _client.signInAnonymously();
  }
}
