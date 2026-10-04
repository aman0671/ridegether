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
  int googleCalls = 0;
  int emailCalls = 0;
  int signOutCalls = 0;
  int existingEmailLinkCalls = 0;
  String? capturedEmail;

  @override
  AccountState get current => _current;

  @override
  Stream<AccountState> get changes => _changes.stream;

  int continueGoogleCalls = 0;
  int signUpCalls = 0;
  int signInCalls = 0;
  int passwordResetCalls = 0;
  int updatePasswordCalls = 0;
  String? capturedPassword;

  @override
  Future<void> continueWithGoogle({required String redirectTo}) async {
    continueGoogleCalls++;
    emit(_current.copyWith(isAnonymous: false));
  }

  @override
  Future<void> signUpWithEmail({
    required String email,
    required String password,
    required String redirectTo,
  }) async {
    signUpCalls++;
    capturedEmail = email;
    capturedPassword = password;
    emit(_current.copyWith(isAnonymous: false));
  }

  @override
  Future<void> signInWithEmailPassword({
    required String email,
    required String password,
  }) async {
    signInCalls++;
    capturedEmail = email;
    capturedPassword = password;
    emit(AccountState(currentUserId: 'existing-user', isAnonymous: false));
  }

  @override
  Future<void> sendPasswordReset({
    required String email,
    required String redirectTo,
  }) async {
    passwordResetCalls++;
    capturedEmail = email;
  }

  @override
  Future<void> updatePassword({required String password}) async {
    updatePasswordCalls++;
    capturedPassword = password;
  }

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
  Future<void> signOutLocal() async {
    signOutCalls++;
  }

  void emit(AccountState state) {
    _current = state;
    _changes.add(state);
  }

  void emitError(Object error) => _changes.addError(error);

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

  test(
    'email sign-up rejects mismatched passwords before repository call',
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

      await controller.signUpWithEmail(
        email: 'rider@example.com',
        password: 'Password123!',
        confirmPassword: 'DifferentPassword!',
        redirectTo: redirectTo,
      );

      expect(repository.signUpCalls, 0);
      expect(controller.state.errorCode, 'password_mismatch');
    },
  );

  test('email sign-in delegates normalized email and password', () async {
    final repository = FakeAccountRepository(
      initialState: const AccountState(currentUserId: 'anon-123'),
    );
    final controller = AccountController(
      repository: repository,
      hasActiveRide: () => repository.activeRide,
    );

    addTearDown(controller.dispose);
    addTearDown(repository.close);

    await controller.signInWithEmailPassword(
      email: '  rider@example.com  ',
      password: 'Password123!',
    );

    expect(repository.signInCalls, 1);
    expect(repository.capturedEmail, 'rider@example.com');
    expect(repository.capturedPassword, 'Password123!');
    expect(controller.state.currentUserId, 'existing-user');
    expect(controller.state.isAnonymous, isFalse);
  });

  test('email sign-in is blocked during an active ride', () async {
    final repository = FakeAccountRepository(
      initialState: const AccountState(currentUserId: 'anon-123'),
    )..activeRide = true;

    final controller = AccountController(
      repository: repository,
      hasActiveRide: () => repository.activeRide,
    );

    addTearDown(controller.dispose);
    addTearDown(repository.close);

    await controller.signInWithEmailPassword(
      email: 'rider@example.com',
      password: 'Password123!',
    );

    expect(repository.signInCalls, 0);
    expect(controller.state.currentUserId, 'anon-123');
    expect(controller.state.errorCode, 'identity_in_use_active_ride');
  });

  test('password reset delegates normalized email', () async {
    final repository = FakeAccountRepository(
      initialState: const AccountState(currentUserId: 'anon-123'),
    );
    final controller = AccountController(
      repository: repository,
      hasActiveRide: () => repository.activeRide,
    );

    addTearDown(controller.dispose);
    addTearDown(repository.close);

    await controller.sendPasswordReset(
      email: '  rider@example.com  ',
      redirectTo: redirectTo,
    );

    expect(repository.passwordResetCalls, 1);
    expect(repository.capturedEmail, 'rider@example.com');
    expect(controller.state.errorCode, isNull);
  });

  test(
    'password recovery updates password when confirmation matches',
    () async {
      final repository = FakeAccountRepository(
        initialState: const AccountState(
          currentUserId: 'signed-in-user',
          isAnonymous: false,
        ),
      );
      final controller = AccountController(
        repository: repository,
        hasActiveRide: () => repository.activeRide,
      );

      addTearDown(controller.dispose);
      addTearDown(repository.close);

      await controller.updatePassword(
        password: 'NewPassword123!',
        confirmPassword: 'NewPassword123!',
      );

      expect(repository.updatePasswordCalls, 1);
      expect(repository.capturedPassword, 'NewPassword123!');
      expect(controller.state.errorCode, isNull);
    },
  );

  test('password recovery rejects mismatched confirmation', () async {
    final repository = FakeAccountRepository(
      initialState: const AccountState(
        currentUserId: 'signed-in-user',
        isAnonymous: false,
      ),
    );
    final controller = AccountController(
      repository: repository,
      hasActiveRide: () => repository.activeRide,
    );

    addTearDown(controller.dispose);
    addTearDown(repository.close);

    await controller.updatePassword(
      password: 'NewPassword123!',
      confirmPassword: 'DifferentPassword123!',
    );

    expect(repository.updatePasswordCalls, 0);
    expect(controller.state.errorCode, 'password_mismatch');
  });

  test('sign out clears the signed-in account state', () async {
    final repository = FakeAccountRepository(
      initialState: const AccountState(
        currentUserId: 'signed-in-user',
        isAnonymous: false,
      ),
    );
    final controller = AccountController(
      repository: repository,
      hasActiveRide: () => repository.activeRide,
    );

    addTearDown(controller.dispose);
    addTearDown(repository.close);

    await controller.signOut();

    expect(repository.signOutCalls, 1);
    expect(controller.state.currentUserId, isNull);
    expect(controller.state.isAnonymous, isTrue);
    expect(controller.state.errorCode, isNull);
  });

  test('sign out is blocked during an active ride', () async {
    final repository = FakeAccountRepository(
      initialState: const AccountState(
        currentUserId: 'signed-in-user',
        isAnonymous: false,
      ),
    )..activeRide = true;
    final controller = AccountController(
      repository: repository,
      hasActiveRide: () => repository.activeRide,
    );

    addTearDown(controller.dispose);
    addTearDown(repository.close);

    await controller.signOut();

    expect(repository.signOutCalls, 0);
    expect(controller.state.currentUserId, 'signed-in-user');
    expect(controller.state.errorCode, 'identity_in_use_active_ride');
  });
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

  test('transient auth stream errors preserve the current identity', () async {
    final repository = FakeAccountRepository(
      initialState: const AccountState(currentUserId: 'anon-123'),
    );
    final controller = AccountController(
      repository: repository,
      hasActiveRide: () => repository.activeRide,
    );
    addTearDown(controller.dispose);
    addTearDown(repository.close);

    repository.emitError(StateError('temporary refresh failure'));
    await Future<void>.delayed(Duration.zero);

    expect(controller.state.currentUserId, 'anon-123');
    expect(controller.state.isAnonymous, isTrue);
  });
}
