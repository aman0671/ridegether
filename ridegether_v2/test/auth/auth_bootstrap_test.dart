import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/auth/auth_bootstrap.dart';

class FakeAuthClient implements AuthClient {
  FakeAuthClient({
    this.currentUserId,
    this.currentUserIsAnonymous = false,
    this.createdId = 'new-user',
  });
  @override
  String? currentUserId;
  @override
  bool currentUserIsAnonymous;
  final String createdId;
  int signInCalls = 0;

  @override
  Future<String> signInAnonymously() async {
    signInCalls++;
    currentUserId = createdId;
    currentUserIsAnonymous = true;
    return createdId;
  }
}

void main() {
  test('reuses an existing session', () async {
    final fake = FakeAuthClient(currentUserId: 'existing-user');
    final id = await AuthBootstrap(fake).ensureAuthenticatedUserId();
    expect(id, 'existing-user');
    expect(fake.signInCalls, 0);
  });

  test('creates an anonymous session when none exists', () async {
    final fake = FakeAuthClient();
    final id = await AuthBootstrap(fake).ensureAuthenticatedUserId();
    expect(id, 'new-user');
    expect(fake.signInCalls, 1);
  });
}
