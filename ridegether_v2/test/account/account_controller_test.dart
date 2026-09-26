import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/account/application/account_controller.dart';
import 'package:ridegether_v2/features/account/data/account_repository.dart';
import 'package:ridegether_v2/features/account/domain/account_state.dart';

class FakeAccountRepository implements AccountRepository {
  FakeAccountRepository({AccountState? initialState})
    : _current = initialState ?? const AccountState.initial();

  AccountState _current;
  final StreamController<AccountState> _changes =
      StreamController<AccountState>.broadcast(sync: true);
  bool activeRide = false;
  Object? googleFailure;
  Object? emailFailure;
  Object? passwordFailure;
  int googleCalls = 0;
  int emailCalls = 0;
  int signOutCalls = 0;
  int existingEmailLinkCalls = 0;
  int passwordCalls = 0;
  String? capturedEmail;
  String? capturedPassword;

  @override
  AccountState get current => _current;

  @override
  Stream<AccountState> get changes => _changes.stream;

  @override
  Future<void> linkGoogle({required String redirectTo}) async {
    googleCalls++;
    if (googleFailure case final error?) throw error;
    emit(_current.copyWith(isAnonymous: false));
  }

  @override
  Future<void> linkEmail({
    required String email,
    required String redirectTo,
  }) async {
    emailCalls++;
    capturedEmail = email;
    if (emailFailure case final error?) throw error;
    emit(_current.copyWith(isAnonymous: false));
  }

  @override
  Future<void> sendExistingAccountLink({
    required String email,
    required String redirectTo,
  }) async {
    existingEmailLinkCalls++;
    capturedEmail = email;
  }

  @override
  Future<void> signInWithPassword({
    required String email,
    required String password,
  }) async {
    passwordCalls++;
    capturedEmail = email;
    capturedPassword = password;
    if (passwordFailure case final error?) throw error;
    emit(const AccountState(currentUserId: 'reviewer-42', isAnonymous: false));
  }

  @override
  Future<void> signOutLocal() async {
    signOutCalls++;
  }

  void emit(AccountState state) {
    _current = state;
    _changes.add(state);
  }

  Future<void> close() => _changes.close();
}

void main() {
  const redirectTo = 'app.ridegether.mobile://login-callback';

  test('anonymous initial state is anonymous and idle', () async {
    final repository = FakeAccountRepository(
      initialState: const AccountState(currentUserId: 'anon-123'),
    );
    final controller = AccountController(
      repository: repository,
      hasActiveRide: () => repository.activeRide,
    );
    addTearDown(controller.dispose);
    addTearDown(repository.close);

    expect(controller.state.currentUserId, 'anon-123');
    expect(controller.state.isAnonymous, isTrue);
    expect(controller.state.isBusy, isFalse);
    expect(controller.state.errorCode, isNull);
  });

  test('Google linking preserves the anonymous UUID', () async {
    final repository = FakeAccountRepository(
      initialState: const AccountState(currentUserId: 'anon-123'),
    );
    final controller = AccountController(
      repository: repository,
      hasActiveRide: () => repository.activeRide,
    );
    addTearDown(controller.dispose);
    addTearDown(repository.close);

    await controller.linkGoogle(redirectTo: redirectTo);

    expect(repository.googleCalls, 1);
    expect(controller.state.currentUserId, 'anon-123');
    expect(controller.state.isAnonymous, isFalse);
    expect(controller.state.isBusy, isFalse);
  });

  test('verified email linking preserves the anonymous UUID', () async {
    final repository = FakeAccountRepository(
      initialState: const AccountState(currentUserId: 'anon-123'),
    );
    final controller = AccountController(
      repository: repository,
      hasActiveRide: () => repository.activeRide,
    );
    addTearDown(controller.dispose);
    addTearDown(repository.close);

    await controller.linkEmail(
      email: 'rider@example.com',
      redirectTo: redirectTo,
    );

    expect(repository.emailCalls, 1);
    expect(repository.capturedEmail, 'rider@example.com');
    expect(controller.state.currentUserId, 'anon-123');
    expect(controller.state.isAnonymous, isFalse);
  });

  for (final email in ['', '   ', 'not-an-email']) {
    test('rejects invalid email <$email> before repository calls', () async {
      final repository = FakeAccountRepository(
        initialState: const AccountState(currentUserId: 'anon-123'),
      );
      final controller = AccountController(
        repository: repository,
        hasActiveRide: () => repository.activeRide,
      );
      addTearDown(controller.dispose);
      addTearDown(repository.close);

      await controller.linkEmail(email: email, redirectTo: redirectTo);

      expect(repository.emailCalls, 0);
      expect(controller.state.currentUserId, 'anon-123');
      expect(controller.state.errorCode, 'invalid_email');
    });
  }

  test(
    'link failure retains anonymous UUID and exposes stable error code',
    () async {
      final repository = FakeAccountRepository(
        initialState: const AccountState(currentUserId: 'anon-123'),
      )..emailFailure = const AccountLinkException('link_failed');
      final controller = AccountController(
        repository: repository,
        hasActiveRide: () => repository.activeRide,
      );
      addTearDown(controller.dispose);
      addTearDown(repository.close);

      await controller.linkEmail(
        email: 'rider@example.com',
        redirectTo: redirectTo,
      );

      expect(controller.state.currentUserId, 'anon-123');
      expect(controller.state.isAnonymous, isTrue);
      expect(controller.state.errorCode, 'link_failed');
      expect(repository.signOutCalls, 0);
      expect(repository.existingEmailLinkCalls, 0);
    },
  );

  test(
    'password sign-in replaces the guest only after successful auth',
    () async {
      final repository = FakeAccountRepository(
        initialState: const AccountState(currentUserId: 'anon-123'),
      );
      final controller = AccountController(
        repository: repository,
        hasActiveRide: () => repository.activeRide,
      );
      addTearDown(controller.dispose);
      addTearDown(repository.close);

      await controller.signInWithPassword(
        email: '  reviewer@example.com  ',
        password: 'review-password',
      );

      expect(repository.passwordCalls, 1);
      expect(repository.capturedEmail, 'reviewer@example.com');
      expect(repository.capturedPassword, 'review-password');
      expect(repository.signOutCalls, 0);
      expect(controller.state.currentUserId, 'reviewer-42');
      expect(controller.state.isAnonymous, isFalse);
    },
  );

  test('failed password sign-in preserves the current guest session', () async {
    final repository = FakeAccountRepository(
      initialState: const AccountState(currentUserId: 'anon-123'),
    )..passwordFailure = const AccountLinkException('sign_in_failed');
    final controller = AccountController(
      repository: repository,
      hasActiveRide: () => repository.activeRide,
    );
    addTearDown(controller.dispose);
    addTearDown(repository.close);

    await controller.signInWithPassword(
      email: 'reviewer@example.com',
      password: 'incorrect-password',
    );

    expect(repository.signOutCalls, 0);
    expect(controller.state.currentUserId, 'anon-123');
    expect(controller.state.isAnonymous, isTrue);
    expect(controller.state.errorCode, 'sign_in_failed');
  });

  test('password sign-in is blocked during an active ride', () async {
    final repository = FakeAccountRepository(
      initialState: const AccountState(currentUserId: 'anon-123'),
    )..activeRide = true;
    final controller = AccountController(
      repository: repository,
      hasActiveRide: () => repository.activeRide,
    );
    addTearDown(controller.dispose);
    addTearDown(repository.close);

    await controller.signInWithPassword(
      email: 'reviewer@example.com',
      password: 'review-password',
    );

    expect(repository.passwordCalls, 0);
    expect(controller.state.errorCode, 'identity_in_use_active_ride');
  });

  test(
    'active-ride identity conflict never signs out or sends an OTP',
    () async {
      final repository =
          FakeAccountRepository(
              initialState: const AccountState(currentUserId: 'anon-123'),
            )
            ..activeRide = true
            ..emailFailure = const AccountLinkException('existing_account');
      final controller = AccountController(
        repository: repository,
        hasActiveRide: () => repository.activeRide,
      );
      addTearDown(controller.dispose);
      addTearDown(repository.close);

      await controller.linkEmail(
        email: 'rider@example.com',
        redirectTo: redirectTo,
      );

      expect(controller.state.currentUserId, 'anon-123');
      expect(controller.state.errorCode, 'identity_in_use_active_ride');
      expect(repository.signOutCalls, 0);
      expect(repository.existingEmailLinkCalls, 0);
    },
  );

  test(
    'existing-email fallback signs out and sends one link without active ride',
    () async {
      final repository = FakeAccountRepository(
        initialState: const AccountState(currentUserId: 'anon-123'),
      )..emailFailure = const AccountLinkException('existing_account');
      final controller = AccountController(
        repository: repository,
        hasActiveRide: () => repository.activeRide,
      );
      addTearDown(controller.dispose);
      addTearDown(repository.close);

      await controller.linkEmail(
        email: 'rider@example.com',
        redirectTo: redirectTo,
      );

      expect(repository.signOutCalls, 1);
      expect(repository.existingEmailLinkCalls, 1);
      expect(repository.capturedEmail, 'rider@example.com');
      expect(controller.state.errorCode, 'existing_account');
    },
  );

  test('repository auth changes update account state', () async {
    final repository = FakeAccountRepository(
      initialState: const AccountState(currentUserId: 'anon-123'),
    );
    final controller = AccountController(
      repository: repository,
      hasActiveRide: () => repository.activeRide,
    );
    addTearDown(controller.dispose);
    addTearDown(repository.close);

    repository.emit(
      const AccountState(currentUserId: 'linked-42', isAnonymous: false),
    );

    expect(controller.state.currentUserId, 'linked-42');
    expect(controller.state.isAnonymous, isFalse);
  });
}
