import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/app.dart';
import 'package:ridegether_v2/core/navigation/app_router.dart';
import 'package:ridegether_v2/features/account/application/account_controller.dart';
import 'package:ridegether_v2/features/account/application/sign_in_prompt_controller.dart';
import 'package:ridegether_v2/features/account/data/account_repository.dart';
import 'package:ridegether_v2/features/account/data/sign_in_prompt_store.dart';
import 'package:ridegether_v2/features/account/domain/account_state.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';

class FakeRideApiClient implements RideApiClient {
  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async => {};
}

class FakeAccountRepository implements AccountRepository {
  AccountState _current = const AccountState(currentUserId: 'anon-123');
  final StreamController<AccountState> _changes =
      StreamController<AccountState>.broadcast(sync: true);
  int googleCalls = 0;
  int emailCalls = 0;

  @override
  AccountState get current => _current;

  @override
  Stream<AccountState> get changes => _changes.stream;

  @override
  Future<void> continueWithGoogle({required String redirectTo}) async {
    googleCalls++;
  }

  @override
  Future<void> signUpWithEmail({
    required String email,
    required String password,
    required String redirectTo,
  }) async {
    emailCalls++;
  }

  @override
  Future<void> signInWithEmailPassword({
    required String email,
    required String password,
  }) async {
    emailCalls++;
  }

  @override
  Future<void> sendPasswordReset({
    required String email,
    required String redirectTo,
  }) async {}

  @override
  Future<void> updatePassword({required String password}) async {}

  @override
  Future<void> linkGoogle({required String redirectTo}) async {
    googleCalls++;
  }

  @override
  Future<void> linkEmail({
    required String email,
    required String redirectTo,
  }) async {
    emailCalls++;
    _current = AccountState(currentUserId: 'anon-123', isAnonymous: false);
    _changes.add(_current);
  }

  @override
  Future<void> sendExistingAccountLink({
    required String email,
    required String redirectTo,
  }) async {}

  @override
  Future<void> signOutLocal() async {}

  Future<void> close() => _changes.close();
}

class MemorySignInPromptStore implements SignInPromptStore {
  DateTime? suppressedUntil;

  @override
  Future<DateTime?> readSuppressedUntil() async => suppressedUntil;

  @override
  Future<void> writeSuppressedUntil(DateTime value) async {
    suppressedUntil = value;
  }
}

void main() {
  final now = DateTime.utc(2026, 9, 25, 12);

  Future<
    (
      AppRouter,
      AccountController,
      FakeAccountRepository,
      MemorySignInPromptStore,
    )
  >
  pumpHome(WidgetTester tester) async {
    final repository = FakeAccountRepository();
    final accountController = AccountController(
      repository: repository,
      hasActiveRide: () => false,
    );
    final store = MemorySignInPromptStore();
    final promptController = SignInPromptController(
      store: store,
      clock: () => now,
    );
    final appRouter = AppRouter(
      RideApi(FakeRideApiClient()),
      accountController: accountController,
      signInPromptController: promptController,
    );
    addTearDown(appRouter.router.dispose);
    addTearDown(accountController.dispose);
    addTearDown(repository.close);
    await tester.pumpWidget(RideGetherApp(router: appRouter.router));
    await tester.pumpAndSettle();
    return (appRouter, accountController, repository, store);
  }

  testWidgets('home has one non-modal card with sign-up and sign-in actions', (
    tester,
  ) async {
    await pumpHome(tester);

    expect(find.byKey(const Key('signInPromptCard')), findsOneWidget);
    expect(find.text('Secure your account'), findsOneWidget);
    expect(
      find.text('Keep access if you reinstall RideGether or change phones.'),
      findsOneWidget,
    );
    expect(find.text('Sign up'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);

    final signInButton = find.byKey(const Key('promptSignInButton'));
    await tester.ensureVisible(signInButton);
    await tester.pumpAndSettle();
    await tester.tap(signInButton);
    await tester.pumpAndSettle();

    expect(find.text('Forgot password?'), findsOneWidget);
    expect(find.byKey(const Key('accountConfirmPasswordField')), findsNothing);
  });

  testWidgets('Create and Join routes do not produce another prompt', (
    tester,
  ) async {
    final (appRouter, _, _, _) = await pumpHome(tester);

    expect(find.byKey(const Key('signInPromptCard')), findsOneWidget);
    appRouter.router.go('/create');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('signInPromptCard')), findsNothing);
    expect(find.byType(Dialog), findsNothing);

    appRouter.router.go('/join');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('signInPromptCard')), findsNothing);
    expect(find.byType(Dialog), findsNothing);

    appRouter.router.go('/');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('signInPromptCard')), findsNothing);
  });

  testWidgets(
    'close dismisses the card and persists its suppression deadline',
    (tester) async {
      final (_, _, _, store) = await pumpHome(tester);

      await tester.tap(find.byTooltip('Dismiss account reminder'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('signInPromptCard')), findsNothing);
      expect(store.suppressedUntil, now.add(const Duration(days: 14)));
      expect(find.byType(Dialog), findsNothing);
    },
  );
}
