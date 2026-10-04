import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/app.dart';
import 'package:ridegether_v2/core/navigation/app_router.dart';
import 'package:ridegether_v2/features/account/application/account_controller.dart';
import 'package:ridegether_v2/features/account/data/account_repository.dart';
import 'package:ridegether_v2/features/account/domain/account_state.dart';
import 'package:ridegether_v2/features/account/presentation/account_screen.dart';
import 'package:ridegether_v2/features/rides/application/ride_session_controller.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';
import 'package:url_launcher/url_launcher.dart';

const _privacyUrl = 'https://ridegether.netlify.app/privacy';
const _deletionUrl = 'https://ridegether.netlify.app/delete-account';
const _ride = {
  'id': 'ride-1',
  'code': 'ABCD-1234',
  'name': null,
  'leaderUserId': 'user-1',
  'status': 'active',
  'originName': 'Origin',
  'destinationName': 'Destination',
  'travelMode': 'DRIVE',
  'behindThresholdM': 800,
  'activeRouteVersion': 1,
};
const _leader = {
  'id': 'member-1',
  'rideId': 'ride-1',
  'userId': 'user-1',
  'displayName': 'Leader',
  'role': 'leader',
  'joinedAt': '2026-09-13T10:00:00.000Z',
};
const _rider = {
  'id': 'member-2',
  'rideId': 'ride-1',
  'userId': 'user-2',
  'displayName': 'Rider',
  'role': 'member',
  'joinedAt': '2026-09-13T10:01:00.000Z',
};

class FakeRideApiClient implements RideApiClient {
  FakeRideApiClient({
    this.rideStatus = 'active',
    this.myMemberId = 'member-1',
    this.members = const [_leader],
    List<Map<String, dynamic>>? deletionResponses,
  }) : deletionResponses =
           deletionResponses ??
           [
             {'deletion': 'complete'},
           ];

  final String rideStatus;
  final String myMemberId;
  final List<Map<String, dynamic>> members;
  final List<Map<String, dynamic>> deletionResponses;
  final calls = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    calls.add(Map<String, dynamic>.from(body));
    if (body['action'] == 'join' || body['action'] == 'state') {
      return {
        'ride': {..._ride, 'status': rideStatus},
        'activeRoute': null,
        'members': members,
        'myMemberId': myMemberId,
      };
    }
    if (body['action'] == 'delete_account') {
      return deletionResponses.removeAt(0);
    }
    throw StateError('Unexpected action: ${body['action']}');
  }
}

class FakeAccountRepository implements AccountRepository {
  FakeAccountRepository({
    bool isAnonymous = true,
    String? displayName,
    String? email,
    String? avatarUrl,
    String? authProvider,
  }) : _current = AccountState(
         currentUserId: 'user-1',
         isAnonymous: isAnonymous,
         displayName: displayName,
         email: email,
         avatarUrl: avatarUrl,
         authProvider: authProvider,
       );

  AccountState _current;
  final StreamController<AccountState> _changes =
      StreamController<AccountState>.broadcast(sync: true);
  int googleCalls = 0;
  int emailCalls = 0;
  int signUpCalls = 0;
  int signInCalls = 0;
  int passwordResetCalls = 0;
  int updatePasswordCalls = 0;
  int signOutCalls = 0;
  String? capturedEmail;
  String? capturedPassword;
  AccountLinkException? passwordUpdateFailure;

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
    signUpCalls++;
    capturedEmail = email;
    capturedPassword = password;
  }

  @override
  Future<void> signInWithEmailPassword({
    required String email,
    required String password,
  }) async {
    emailCalls++;
    signInCalls++;
    capturedEmail = email;
    capturedPassword = password;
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
    final failure = passwordUpdateFailure;
    if (failure != null) throw failure;
  }

  @override
  Future<void> linkGoogle({required String redirectTo}) async {
    googleCalls++;
    _current = AccountState(
      currentUserId: _current.currentUserId,
      isAnonymous: false,
    );
    _changes.add(_current);
  }

  @override
  Future<void> linkEmail({
    required String email,
    required String redirectTo,
  }) async {
    emailCalls++;
    _current = AccountState(
      currentUserId: _current.currentUserId,
      isAnonymous: false,
    );
    _changes.add(_current);
  }

  @override
  Future<void> sendExistingAccountLink({
    required String email,
    required String redirectTo,
  }) async {}

  @override
  Future<void> signOutLocal() async {
    signOutCalls++;
    _current = const AccountState.initial();
    _changes.add(_current);
  }

  Future<void> close() => _changes.close();
}

class _Harness {
  _Harness({
    required this.client,
    required this.accountRepository,
    required this.accountController,
    required this.rideApi,
    required this.sessionController,
  });

  final FakeRideApiClient client;
  final FakeAccountRepository accountRepository;
  final AccountController accountController;
  final RideApi rideApi;
  final RideSessionController sessionController;

  Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    sessionController.dispose();
    accountController.dispose();
    await accountRepository.close();
  }
}

Future<_Harness> _pumpAccount(
  WidgetTester tester, {
  String? rideStatus,
  String myMemberId = 'member-1',
  List<Map<String, dynamic>> members = const [_leader],
  List<Map<String, dynamic>>? deletionResponses,
  Future<bool> Function(Uri uri, LaunchMode mode)? launchExternal,
  Future<void> Function()? onDeletionComplete,
  VoidCallback? onReturnHome,
  bool initiallySignedIn = false,
  bool initialRecovery = false,
  String? displayName,
  String? email,
  String? avatarUrl,
  String? authProvider,
}) async {
  final client = FakeRideApiClient(
    rideStatus: rideStatus ?? 'active',
    myMemberId: myMemberId,
    members: members,
    deletionResponses: deletionResponses,
  );
  final rideApi = RideApi(client);
  final sessionController = RideSessionController(rideApi);
  if (rideStatus != null) {
    await sessionController.join('ABCD-1234', 'Rider');
  }
  final accountRepository = FakeAccountRepository(
    isAnonymous: !initiallySignedIn,
    displayName: displayName,
    email: email,
    avatarUrl: avatarUrl,
    authProvider: authProvider,
  );
  final accountController = AccountController(
    repository: accountRepository,
    hasActiveRide: () =>
        sessionController.state.status == RideSessionStatus.activeRide,
  );
  final harness = _Harness(
    client: client,
    accountRepository: accountRepository,
    accountController: accountController,
    rideApi: rideApi,
    sessionController: sessionController,
  );
  addTearDown(() => harness.dispose(tester));
  await tester.pumpWidget(
    MaterialApp(
      home: AccountScreen(
        accountController: accountController,
        rideApi: rideApi,
        sessionController: sessionController,
        launchExternal: launchExternal,
        onDeletionComplete: onDeletionComplete ?? () async {},
        onReturnHome: onReturnHome ?? () {},
        initialRecovery: initialRecovery,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return harness;
}

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'guest account screen has linking, policy, and deletion actions',
    (tester) async {
      final harness = await _pumpAccount(tester);

      expect(find.text('Sign up'), findsOneWidget);
      expect(find.text('Sign in'), findsOneWidget);
      expect(find.text('Continue with Google'), findsOneWidget);
      expect(find.byKey(const Key('accountEmailField')), findsOneWidget);
      expect(find.byKey(const Key('accountPasswordField')), findsOneWidget);
      expect(
        find.byKey(const Key('accountConfirmPasswordField')),
        findsOneWidget,
      );
      expect(find.text('Create account'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('accountEmailField')),
        'rider@example.com',
      );
      await tester.enterText(
        find.byKey(const Key('accountPasswordField')),
        'Password123!',
      );
      await tester.enterText(
        find.byKey(const Key('accountConfirmPasswordField')),
        'Password123!',
      );
      await tester.tap(find.text('Create account'));
      await tester.pumpAndSettle();

      expect(harness.accountRepository.emailCalls, 1);

      await _scrollTo(tester, find.text('Privacy Policy'));
      expect(find.text('Privacy Policy'), findsOneWidget);
      expect(find.text('Account deletion help'), findsOneWidget);

      await _scrollTo(tester, find.byKey(const Key('deleteAccountButton')));
      expect(find.text('Delete account'), findsOneWidget);
    },
  );

  testWidgets('sign in mode uses email and password', (tester) async {
    final harness = await _pumpAccount(tester);

    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('accountConfirmPasswordField')), findsNothing);
    expect(find.byKey(const Key('forgotPasswordButton')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('accountEmailField')),
      'rider@example.com',
    );
    await tester.enterText(
      find.byKey(const Key('accountPasswordField')),
      'Password123!',
    );

    await tester.ensureVisible(find.byKey(const Key('emailAuthSubmitButton')));
    await tester.tap(find.byKey(const Key('emailAuthSubmitButton')));
    await tester.pumpAndSettle();

    expect(harness.accountRepository.signInCalls, 1);
    expect(harness.accountRepository.capturedEmail, 'rider@example.com');
    expect(harness.accountRepository.capturedPassword, 'Password123!');
  });

  testWidgets('forgot password sends reset email', (tester) async {
    final harness = await _pumpAccount(tester);

    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('accountEmailField')),
      'rider@example.com',
    );

    await tester.ensureVisible(find.byKey(const Key('forgotPasswordButton')));
    await tester.tap(find.byKey(const Key('forgotPasswordButton')));
    await tester.pumpAndSettle();

    expect(harness.accountRepository.passwordResetCalls, 1);
    expect(harness.accountRepository.capturedEmail, 'rider@example.com');
    expect(find.byKey(const Key('passwordResetSentMessage')), findsOneWidget);
  });

  testWidgets('password recovery updates password and continues', (
    tester,
  ) async {
    var returnedHome = 0;
    final harness = await _pumpAccount(
      tester,
      initiallySignedIn: true,
      initialRecovery: true,
      onReturnHome: () => returnedHome++,
    );

    expect(find.text('Reset password'), findsOneWidget);
    expect(find.byKey(const Key('recoveryPasswordField')), findsOneWidget);
    expect(
      find.byKey(const Key('recoveryConfirmPasswordField')),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const Key('recoveryPasswordField')),
      'NewPassword123!',
    );
    await tester.enterText(
      find.byKey(const Key('recoveryConfirmPasswordField')),
      'NewPassword123!',
    );

    await tester.tap(find.byKey(const Key('updatePasswordButton')));
    await tester.pumpAndSettle();

    expect(harness.accountRepository.updatePasswordCalls, 1);
    expect(harness.accountRepository.capturedPassword, 'NewPassword123!');
    expect(find.byKey(const Key('passwordUpdatedMessage')), findsOneWidget);

    await tester.tap(find.byKey(const Key('passwordRecoveryContinueButton')));
    await tester.pumpAndSettle();

    expect(returnedHome, 1);
  });

  testWidgets('password recovery shows same-password error', (tester) async {
    final harness = await _pumpAccount(
      tester,
      initiallySignedIn: true,
      initialRecovery: true,
    );

    harness.accountRepository.passwordUpdateFailure =
        const AccountLinkException('same_password');

    await tester.enterText(
      find.byKey(const Key('recoveryPasswordField')),
      'Password123!',
    );
    await tester.enterText(
      find.byKey(const Key('recoveryConfirmPasswordField')),
      'Password123!',
    );

    await tester.tap(find.byKey(const Key('updatePasswordButton')));
    await tester.pumpAndSettle();

    expect(harness.accountRepository.updatePasswordCalls, 1);
    expect(
      find.text('New password must be different from your current password.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('passwordUpdatedMessage')), findsNothing);
  });
  testWidgets('signed-in account shows personal profile and can sign out', (
    tester,
  ) async {
    var returnedHome = 0;
    final harness = await _pumpAccount(
      tester,
      initiallySignedIn: true,
      displayName: 'Ayushman Priyadarshi',
      email: 'ayushman@example.com',
      authProvider: 'google',
      onReturnHome: () => returnedHome++,
    );

    expect(find.byKey(const Key('accountProfileCard')), findsOneWidget);
    expect(find.byKey(const Key('accountProfileAvatar')), findsOneWidget);
    expect(find.text('AP'), findsOneWidget);
    expect(find.text('Ayushman Priyadarshi'), findsOneWidget);
    expect(find.text('ayushman@example.com'), findsOneWidget);
    expect(find.text('Google account'), findsOneWidget);
    expect(find.byKey(const Key('signOutButton')), findsOneWidget);

    await tester.tap(find.byKey(const Key('signOutButton')));
    await tester.pumpAndSettle();

    expect(harness.accountRepository.signOutCalls, 1);
    expect(harness.accountController.state.isAnonymous, isTrue);
    expect(returnedHome, 1);
  });
  testWidgets('policy URLs launch externally and remain visible on failure', (
    tester,
  ) async {
    final launched = <(Uri, LaunchMode)>[];
    await _pumpAccount(
      tester,
      launchExternal: (uri, mode) async {
        launched.add((uri, mode));
        return false;
      },
    );

    await _scrollTo(tester, find.text('Privacy Policy'));
    await tester.tap(find.text('Privacy Policy'));
    await tester.pumpAndSettle();
    expect(launched.single, (
      Uri.parse(_privacyUrl),
      LaunchMode.externalApplication,
    ));
    expect(find.text(_privacyUrl), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Account deletion help'));
    await tester.pumpAndSettle();
    expect(launched.last, (
      Uri.parse(_deletionUrl),
      LaunchMode.externalApplication,
    ));
    expect(find.text(_deletionUrl), findsOneWidget);
  });

  testWidgets('active leader must explicitly end ride and delete account', (
    tester,
  ) async {
    final harness = await _pumpAccount(tester, rideStatus: 'active');

    await _scrollTo(tester, find.text('Delete account'));
    await tester.tap(find.text('Delete account'));
    await tester.pumpAndSettle();

    expect(find.text('End ride and delete account'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Delete account'),
      ),
      findsNothing,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(
      harness.client.calls.where((body) => body['action'] == 'delete_account'),
      isEmpty,
    );

    await _scrollTo(tester, find.text('Delete account'));
    await tester.tap(find.text('Delete account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('End ride and delete account'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(harness.client.calls.last, {
      'action': 'delete_account',
      'endLedRides': true,
    });
  });

  testWidgets('active rider is told they will leave and lose account data', (
    tester,
  ) async {
    final harness = await _pumpAccount(
      tester,
      rideStatus: 'active',
      myMemberId: 'member-2',
      members: const [_leader, _rider],
    );

    await _scrollTo(tester, find.byKey(const Key('deleteAccountButton')));
    await tester.tap(find.byKey(const Key('deleteAccountButton')));
    await tester.pumpAndSettle();

    expect(find.textContaining('You will leave the ride'), findsOneWidget);
    expect(find.textContaining('account data will be deleted'), findsOneWidget);
    expect(find.text('End ride and delete account'), findsNothing);

    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Delete account'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(harness.client.calls.last, {
      'action': 'delete_account',
      'endLedRides': false,
    });
  });

  testWidgets('pending deletion stays on account and retry completes safely', (
    tester,
  ) async {
    var cacheClears = 0;
    var returnedHome = 0;
    final harness = await _pumpAccount(
      tester,
      rideStatus: null,
      deletionResponses: [
        {'deletion': 'pending'},
        {'deletion': 'complete'},
      ],
      onDeletionComplete: () async {
        cacheClears++;
      },
      onReturnHome: () => returnedHome++,
    );

    await _scrollTo(tester, find.text('Delete account'));
    await tester.tap(find.text('Delete account'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Delete account'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Deletion is still processing'), findsOneWidget);

    await _scrollTo(tester, find.text('Retry deletion'));
    expect(find.text('Retry deletion'), findsOneWidget);

    expect(harness.accountRepository.signOutCalls, 0);
    expect(cacheClears, 0);
    expect(returnedHome, 0);

    await tester.tap(find.text('Retry deletion'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(harness.client.calls.last, {
      'action': 'delete_account',
      'endLedRides': false,
    });
    expect(harness.accountRepository.signOutCalls, 1);
    expect(cacheClears, 1);
    expect(returnedHome, 1);
  });

  testWidgets('recovery route opens password reset form', (tester) async {
    final client = FakeRideApiClient();
    final rideApi = RideApi(client);
    final accountRepository = FakeAccountRepository();
    final accountController = AccountController(
      repository: accountRepository,
      hasActiveRide: () => false,
    );
    final router = AppRouter(rideApi, accountController: accountController);

    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await router.dispose();
      accountController.dispose();
      await accountRepository.close();
    });

    await tester.pumpWidget(RideGetherApp(router: router.router));
    await tester.pumpAndSettle();

    router.router.go('/account?mode=recovery');
    await tester.pumpAndSettle();

    expect(
      router.router.routeInformationProvider.value.uri.toString(),
      '/account?mode=recovery',
    );
    expect(find.text('Reset password'), findsOneWidget);
    expect(find.byKey(const Key('recoveryPasswordField')), findsOneWidget);
    expect(
      find.byKey(const Key('recoveryConfirmPasswordField')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('updatePasswordButton')), findsOneWidget);
  });
  testWidgets('Account is reachable from Home through the named route', (
    tester,
  ) async {
    final client = FakeRideApiClient();
    final rideApi = RideApi(client);
    final accountRepository = FakeAccountRepository();
    final accountController = AccountController(
      repository: accountRepository,
      hasActiveRide: () => false,
    );
    final router = AppRouter(rideApi, accountController: accountController);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      router.router.dispose();
      router.sessionController.dispose();
      accountController.dispose();
      await accountRepository.close();
    });
    await tester.pumpWidget(RideGetherApp(router: router.router));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('homeAccountButton')));
    await tester.pumpAndSettle();

    expect(find.text('Account'), findsOneWidget);
    expect(find.byKey(const Key('accountBackButton')), findsOneWidget);

    await tester.tap(find.byKey(const Key('accountBackButton')));
    await tester.pumpAndSettle();

    expect(find.text('RideGether'), findsOneWidget);
  });
}
