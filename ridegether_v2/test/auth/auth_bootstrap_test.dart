import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/account/application/account_controller.dart';
import 'package:ridegether_v2/features/account/data/account_repository.dart';
import 'package:ridegether_v2/features/account/domain/account_state.dart';
import 'package:ridegether_v2/features/auth/auth_bootstrap.dart';

class FakeAuthClient implements AuthClient {
  FakeAuthClient({
    this.currentUserId,
    this.currentUserIsAnonymous = false,
    this.createdId = 'new-user',
    this.restoreFailure,
  });
  @override
  String? currentUserId;
  @override
  bool currentUserIsAnonymous;
  final String createdId;
  final Object? restoreFailure;
  int signInCalls = 0;
  int signOutCalls = 0;
  int restoreCalls = 0;

  @override
  Future<String> restoreExistingSession() async {
    restoreCalls++;
    if (restoreFailure case final failure?) throw failure;
    return currentUserId!;
  }

  @override
  Future<String> signInAnonymously() async {
    signInCalls++;
    currentUserId = createdId;
    currentUserIsAnonymous = true;
    return createdId;
  }

  @override
  Future<void> signOutLocal() async {
    signOutCalls++;
    currentUserId = null;
  }
}

class FakeAccountRepository implements AccountRepository {
  @override
  AccountState current = const AccountState.initial();
  @override
  Stream<AccountState> get changes => const Stream.empty();

  @override
  Future<void> continueWithGoogle({required String redirectTo}) async {}

  @override
  Future<void> signUpWithEmail({
    required String email,
    required String password,
    required String redirectTo,
  }) async {}

  @override
  Future<void> signInWithEmailPassword({
    required String email,
    required String password,
  }) async {}

  @override
  Future<void> sendPasswordReset({
    required String email,
    required String redirectTo,
  }) async {}

  @override
  Future<void> updatePassword({required String password}) async {}

  @override
  Future<void> linkGoogle({required String redirectTo}) async {}

  @override
  Future<void> linkEmail({
    required String email,
    required String redirectTo,
  }) async {}

  @override
  Future<void> sendExistingAccountLink({
    required String email,
    required String redirectTo,
  }) async {}

  @override
  Future<void> signOutLocal() async {}
}

void main() {
  test('reuses an existing session', () async {
    final fake = FakeAuthClient(currentUserId: 'existing-user');
    final id = await AuthBootstrap(fake).ensureAuthenticatedUserId();
    expect(id, 'existing-user');
    expect(fake.restoreCalls, 1);
    expect(fake.signInCalls, 0);
  });

  test('validates the same restored session only once', () async {
    final fake = FakeAuthClient(currentUserId: 'existing-user');
    final bootstrap = AuthBootstrap(fake);

    final ids = await Future.wait([
      bootstrap.ensureAuthenticatedUserId(),
      bootstrap.ensureAuthenticatedUserId(),
    ]);
    final laterId = await bootstrap.ensureAuthenticatedUserId();

    expect(ids, ['existing-user', 'existing-user']);
    expect(laterId, 'existing-user');
    expect(fake.restoreCalls, 1);
  });

  test('validates again after the authenticated user changes', () async {
    final fake = FakeAuthClient(currentUserId: 'first-user');
    final bootstrap = AuthBootstrap(fake);

    await bootstrap.ensureAuthenticatedUserId();
    fake.currentUserId = 'second-user';
    final id = await bootstrap.ensureAuthenticatedUserId();

    expect(id, 'second-user');
    expect(fake.restoreCalls, 2);
  });

  test(
    'a failed existing-session refresh never creates a replacement guest',
    () async {
      final fake = FakeAuthClient(
        currentUserId: 'existing-guest',
        currentUserIsAnonymous: true,
        restoreFailure: StateError('temporary auth outage'),
      );

      await expectLater(
        AuthBootstrap(fake).ensureAuthenticatedUserId(),
        throwsA(isA<StateError>()),
      );

      expect(fake.restoreCalls, 1);
      expect(fake.signInCalls, 0);
      expect(fake.signOutCalls, 0);
      expect(fake.currentUserId, 'existing-guest');
    },
  );

  test('creates an anonymous session when none exists', () async {
    final fake = FakeAuthClient();
    final id = await AuthBootstrap(fake).ensureAuthenticatedUserId();
    expect(id, 'new-user');
    expect(fake.signInCalls, 1);
  });

  test('replaces a rejected anonymous session', () async {
    final fake = FakeAuthClient(
      currentUserId: 'deleted-guest',
      currentUserIsAnonymous: true,
    );

    final recovered = await AuthBootstrap(fake)
        .recoverRejectedAnonymousSession('deleted-guest');

    expect(recovered, isTrue);
    expect(fake.signOutCalls, 1);
    expect(fake.signInCalls, 1);
    expect(fake.currentUserId, 'new-user');
  });

  test('does not replace a rejected non-anonymous account', () async {
    final fake = FakeAuthClient(
      currentUserId: 'linked-user',
      currentUserIsAnonymous: false,
    );

    final recovered = await AuthBootstrap(fake)
        .recoverRejectedAnonymousSession('linked-user');

    expect(recovered, isFalse);
    expect(fake.signOutCalls, 0);
    expect(fake.signInCalls, 0);
    expect(fake.currentUserId, 'linked-user');
  });

  test('preserves anonymous status for an existing guest session', () async {
    final repository = FakeAccountRepository();
    final controller = AccountController(
      repository: repository,
      hasActiveRide: () => false,
    );
    final auth = FakeAuthClient(
      currentUserId: 'guest-123',
      currentUserIsAnonymous: true,
    );
    addTearDown(controller.dispose);

    await AuthBootstrap(
      auth,
      accountController: controller,
    ).ensureAuthenticatedUserId();

    expect(controller.state.currentUserId, 'guest-123');
    expect(controller.state.isAnonymous, isTrue);
  });
}
