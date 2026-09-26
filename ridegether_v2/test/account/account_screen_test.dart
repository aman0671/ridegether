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
  FakeAccountRepository({AccountState? initialState})
    : _current = initialState ?? const AccountState(currentUserId: 'user-1');

  AccountState _current;
  final StreamController<AccountState> _changes =
      StreamController<AccountState>.broadcast(sync: true);
  int googleCalls = 0;
  int emailCalls = 0;
  int signOutCalls = 0;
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
  Future<void> signInWithPassword({
    required String email,
    required String password,
  }) async {
    passwordCalls++;
    capturedEmail = email;
    capturedPassword = password;
    _current = const AccountState(
      currentUserId: 'reviewer-42',
      isAnonymous: false,
    );
    _changes.add(_current);
  }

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
  AccountState? initialAccountState,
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
    initialState: initialAccountState,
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
      ),
    ),
  );
  await tester.pumpAndSettle();
  return harness;
}

const _linkedAccountState = AccountState(
  currentUserId: 'user-1',
  isAnonymous: false,
);

void main() {
  testWidgets(
    'guest account screen has linking and policy, but no deletion controls',
    (tester) async {
      final harness = await _pumpAccount(tester);

      expect(find.text('Continue with Google'), findsOneWidget);
      expect(find.text('Use email'), findsOneWidget);
      expect(find.text('Privacy Policy'), findsOneWidget);
      expect(find.text('Account deletion help'), findsNothing);
      expect(find.text('Delete account'), findsNothing);

      await tester.tap(find.text('Use email'));
      await tester.pump();
      await tester.enterText(
        find.byKey(const Key('accountEmailField')),
        'rider@example.com',
      );
      await tester.tap(find.text('Send link'));
      await tester.pumpAndSettle();
      expect(harness.accountRepository.emailCalls, 1);
      expect(find.text('Account deletion help'), findsOneWidget);
      expect(find.text('Delete account'), findsOneWidget);
    },
  );

  testWidgets('guest can sign in with reusable email and password', (
    tester,
  ) async {
    final harness = await _pumpAccount(tester);

    await tester.tap(find.text('Sign in with password'));
    await tester.pump();

    final passwordField = tester.widget<TextField>(
      find.byKey(const Key('accountPasswordField')),
    );
    expect(passwordField.obscureText, isTrue);
    expect(passwordField.autofillHints, contains(AutofillHints.password));

    await tester.enterText(
      find.byKey(const Key('accountPasswordEmailField')),
      'reviewer@example.com',
    );
    await tester.enterText(
      find.byKey(const Key('accountPasswordField')),
      'review-password',
    );
    await tester.tap(find.byKey(const Key('accountPasswordSignInButton')));
    await tester.pumpAndSettle();

    expect(harness.accountRepository.passwordCalls, 1);
    expect(harness.accountRepository.capturedEmail, 'reviewer@example.com');
    expect(harness.accountRepository.capturedPassword, 'review-password');
    expect(find.text('Account linked'), findsOneWidget);
  });

  testWidgets('linked account sees deletion help and delete account controls', (
    tester,
  ) async {
    await _pumpAccount(
      tester,
      rideStatus: null,
      initialAccountState: _linkedAccountState,
    );

    expect(find.text('Privacy Policy'), findsOneWidget);
    expect(find.text('Account deletion help'), findsOneWidget);
    expect(find.text('Delete account'), findsOneWidget);
  });

  testWidgets('policy URLs launch externally and remain visible on failure', (
    tester,
  ) async {
    final launched = <(Uri, LaunchMode)>[];
    await _pumpAccount(
      tester,
      rideStatus: null,
      initialAccountState: _linkedAccountState,
      launchExternal: (uri, mode) async {
        launched.add((uri, mode));
        return false;
      },
    );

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

  testWidgets('linked active leader is told to end the ride before deleting', (
    tester,
  ) async {
    final harness = await _pumpAccount(
      tester,
      rideStatus: 'active',
      initialAccountState: _linkedAccountState,
    );

    await tester.tap(find.text('Delete account'));
    await tester.pumpAndSettle();

    expect(
      find.text('End the ride before deleting your account'),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Delete account'),
      ),
      findsNothing,
    );
    expect(find.text('End ride and delete account'), findsNothing);

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(
      harness.client.calls.where((body) => body['action'] == 'delete_account'),
      isEmpty,
    );
  });

  testWidgets('linked active non-leader confirms deletion sending false', (
    tester,
  ) async {
    final harness = await _pumpAccount(
      tester,
      rideStatus: 'active',
      myMemberId: 'member-2',
      members: const [_leader, _rider],
      initialAccountState: _linkedAccountState,
    );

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
      initialAccountState: _linkedAccountState,
      deletionResponses: [
        {'deletion': 'pending'},
        {'deletion': 'complete'},
      ],
      onDeletionComplete: () async {
        cacheClears++;
      },
      onReturnHome: () => returnedHome++,
    );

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

    expect(router.router.routeInformationProvider.value.uri.path, '/account');
    expect(find.text('Account'), findsOneWidget);
  });
}
