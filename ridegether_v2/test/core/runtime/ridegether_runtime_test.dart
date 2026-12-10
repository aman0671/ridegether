import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/core/navigation/app_router.dart';
import 'package:ridegether_v2/core/runtime/ridegether_bootstrap_app.dart';
import 'package:ridegether_v2/core/runtime/ridegether_runtime.dart';
import 'package:ridegether_v2/features/auth/auth_bootstrap.dart';
import 'package:ridegether_v2/features/android_auto/data/car_pending_operation_store.dart';
import 'package:ridegether_v2/features/android_auto/data/car_prepared_operation_store.dart';
import 'package:ridegether_v2/features/android_auto/domain/car_prepared_operation.dart';
import 'package:ridegether_v2/features/android_auto/domain/car_runtime_contract.dart';
import 'package:ridegether_v2/features/group_riding/data/realtime_ride_channel.dart';
import 'package:ridegether_v2/features/group_riding/domain/live_rider_state.dart';
import 'package:ridegether_v2/features/ride_alerts/application/ride_alert_platform.dart';
import 'package:ridegether_v2/features/ride_alerts/application/ride_alert_runtime_controller.dart';
import 'package:ridegether_v2/features/ride_alerts/domain/pending_sos_acknowledgement.dart';
import 'package:ridegether_v2/features/ride_events/domain/ride_event.dart';
import 'package:ridegether_v2/features/rides/application/ride_session_controller.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';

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

const _route = {
  'version': 1,
  'routeToken': 'route-token',
  'encodedPolyline': 'encoded',
  'distanceM': 1000,
  'durationS': 600,
  'originLat': 1.0,
  'originLng': 2.0,
  'destinationLat': 3.0,
  'destinationLng': 4.0,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'concurrent bootstrap callers share one runtime and controller',
    () async {
      final gate = Completer<void>();
      var initializeCalls = 0;
      final fixture = _RuntimeFixture();
      final dependencies = fixture.dependencies(
        initialize: () async {
          initializeCalls++;
          await gate.future;
          return fixture.components;
        },
      );
      final host = RideGetherRuntimeBootstrap(dependencies);

      final first = host.start();
      final second = host.start();
      expect(identical(first, second), isTrue);

      gate.complete();
      final runtimes = await Future.wait([first, second]);
      expect(identical(runtimes.first, runtimes.last), isTrue);
      expect(initializeCalls, 1);
      expect(
        identical(
          runtimes.first.sessionController,
          runtimes.first.appRouter.sessionController,
        ),
        isTrue,
      );
      expect(
        identical(
          runtimes.first.sessionController,
          runtimes.first.carRideCoordinator.sessionController,
        ),
        isTrue,
      );
      expect(
        identical(
          runtimes.first.preparedOperationController,
          runtimes.first.appRouter.preparedOperationController,
        ),
        isTrue,
      );
      expect(
        identical(
          runtimes.first.alertRuntimeController,
          runtimes.first.appRouter.alertRuntimeController,
        ),
        isTrue,
      );
      expect(fixture.alertPlatform.startRideCalls, 0);
      expect(
        identical(
          runtimes.first.preparedOperationController,
          runtimes.first.carRideCoordinator.preparedOperationController,
        ),
        isTrue,
      );
    },
  );

  test('authentication completes before recovery', () async {
    final events = <String>[];
    final fixture = _RuntimeFixture(
      authClient: _FakeAuthClient(onSignIn: () => events.add('auth')),
      apiClient: _FakeRideApiClient(
        response: _activeState,
        onInvoke: (_) => events.add('recovery'),
      ),
      preparedOperationStore: _RecordingPreparedStore(
        onRead: () => events.add('prepared'),
      ),
    );

    final host = RideGetherRuntimeBootstrap(
      fixture.dependencies(
        initialize: () async {
          events.add('runtime');
          return fixture.components;
        },
        recoveryIdentity: const RideRecoveryIdentity(
          rideId: 'ride-1',
          memberId: 'member-1',
        ),
      ),
    );
    await host.start();

    expect(events, ['runtime', 'auth', 'prepared', 'recovery']);
  });

  test(
    'bootstrap publishes error and retryBootstrap resumes the same graph',
    () async {
      var initializeCalls = 0;
      final fixture = _RuntimeFixture(
        apiClient: _FakeRideApiClient(response: {'error': 'server_error'}),
      );
      final host = RideGetherRuntimeBootstrap(
        fixture.dependencies(
          initialize: () async {
            initializeCalls++;
            return fixture.components;
          },
          recoveryIdentity: const RideRecoveryIdentity(
            rideId: 'ride-1',
            memberId: 'member-1',
          ),
        ),
      );
      addTearDown(host.dispose);

      await expectLater(
        host.start(),
        throwsA(isA<RuntimeBootstrapException>()),
      );
      expect(host.snapshot.runtimeStatus, CarRuntimeStatus.error);
      expect(host.snapshot.availableActions, ['retryBootstrap']);

      fixture.apiClient.response = _activeState;
      final result = await host.execute(
        CarRuntimeCommand.fromChannel({
          'protocolVersion': carRuntimeProtocolVersion,
          'operationId': '123e4567-e89b-42d3-a456-426614174099',
          'type': 'retryBootstrap',
          'payload': <String, Object?>{},
        }),
      );

      expect(result.success, isTrue);
      expect(host.snapshot.runtimeStatus, CarRuntimeStatus.ready);
      expect(initializeCalls, 1);
      expect(host.snapshot.ride?.rideId, 'ride-1');
    },
  );

  test(
    'terminal bootstrap failure does not advertise or attempt retry',
    () async {
      var initializeCalls = 0;
      final fixture = _RuntimeFixture();
      final host = RideGetherRuntimeBootstrap(
        fixture.dependencies(
          initialize: () async {
            initializeCalls++;
            throw const RuntimeBootstrapException(
              'configuration_error',
              retryable: false,
            );
          },
        ),
      );
      addTearDown(host.dispose);

      await expectLater(
        host.start(),
        throwsA(
          isA<RuntimeBootstrapException>()
              .having((error) => error.code, 'code', 'configuration_error')
              .having((error) => error.retryable, 'retryable', isFalse),
        ),
      );
      expect(host.snapshot.runtimeStatus, CarRuntimeStatus.error);
      expect(host.snapshot.availableActions, isEmpty);

      final result = await host.execute(
        CarRuntimeCommand.fromChannel({
          'protocolVersion': carRuntimeProtocolVersion,
          'operationId': '123e4567-e89b-42d3-a456-426614174097',
          'type': 'retryBootstrap',
          'payload': <String, Object?>{},
        }),
      );

      expect(result.success, isFalse);
      expect(result.errorCode, 'configuration_error');
      expect(result.retryable, isFalse);
      expect(initializeCalls, 1);
    },
  );

  test(
    'pending operation recovery precedes native ride identity validation',
    () async {
      final events = <String>[];
      final store = MemoryCarPendingOperationStore();
      await store.upsert(
        const CarPendingOperation(
          operationId: '123e4567-e89b-42d3-a456-426614174098',
          type: 'createRide',
          requestHash: 'safe-hash',
        ),
      );
      final apiClient = _FakeRideApiClient(
        responses: [
          {
            'operationId': '123e4567-e89b-42d3-a456-426614174098',
            'status': 'succeeded',
            'rideId': 'ride-1',
            'memberId': 'member-1',
            'resultAvailable': true,
            'ride': _ride,
            'member': (_activeState['members']! as List<Object?>)[0],
          },
          _activeState,
          _activeState,
        ],
        onInvoke: (body) => events.add(body['action'] as String),
      );
      final fixture = _RuntimeFixture(
        apiClient: apiClient,
        pendingOperationStore: store,
      );

      final host = RideGetherRuntimeBootstrap(
        fixture.dependencies(
          recoveryIdentity: const RideRecoveryIdentity(
            rideId: 'ride-1',
            memberId: 'member-1',
          ),
          onReadRecovery: () => events.add('native_identity'),
        ),
      );
      await host.start();

      expect(events, [
        'create_operation_state',
        'state',
        'native_identity',
        'state',
      ]);
    },
  );

  test(
    'transient ride recovery remains retryable and preserves identity',
    () async {
      var clearCalls = 0;
      final fixture = _RuntimeFixture(
        apiClient: _FakeRideApiClient(response: {'error': 'server_error'}),
      );
      final host = RideGetherRuntimeBootstrap(
        fixture.dependencies(
          recoveryIdentity: const RideRecoveryIdentity(
            rideId: 'ride-1',
            memberId: 'member-1',
          ),
          onClearRecovery: () async => clearCalls++,
        ),
      );

      await expectLater(
        host.start(),
        throwsA(
          isA<RuntimeBootstrapException>()
              .having((error) => error.code, 'code', 'ride_recovery_failed')
              .having((error) => error.retryable, 'retryable', isTrue),
        ),
      );

      expect(clearCalls, 0);

      fixture.apiClient.response = _activeState;
      final runtime = await host.start();
      expect(
        runtime.sessionController.state.status,
        RideSessionStatus.activeRide,
      );
      expect(clearCalls, 0);
    },
  );

  testWidgets(
    'retryable bootstrap failure replaces the splash and retry reaches the app',
    (tester) async {
      var initializeCalls = 0;
      final fixture = _RuntimeFixture();
      final host = RideGetherRuntimeBootstrap(
        fixture.dependencies(
          initialize: () async {
            initializeCalls++;
            if (initializeCalls == 1) {
              throw const RuntimeBootstrapException(
                'auth_restore_failed',
                retryable: true,
              );
            }
            return fixture.components;
          },
        ),
      );
      addTearDown(host.dispose);

      await tester.pumpWidget(
        RideGetherBootstrapApp(
          bootstrap: host,
          readyBuilder: (_) =>
              const MaterialApp(home: Scaffold(body: Text('RideGether ready'))),
        ),
      );
      await tester.pump();

      expect(find.text('RideGether is temporarily unavailable.'), findsOne);
      final errorTitle = tester.widget<Text>(
        find.text('RideGether is temporarily unavailable.'),
      );
      expect(errorTitle.style?.color, const Color(0xFFFFFFFF));
      expect(find.widgetWithText(FilledButton, 'Try again'), findsOne);

      await tester.tap(find.widgetWithText(FilledButton, 'Try again'));
      await tester.pumpAndSettle();

      expect(find.text('RideGether ready'), findsOne);
      expect(find.text('RideGether is temporarily unavailable.'), findsNothing);
      expect(initializeCalls, 2);
    },
  );

  testWidgets('phone resume retries foreground-required alert startup', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    var initializeCalls = 0;
    final fixture = _RuntimeFixture();
    final host = RideGetherRuntimeBootstrap(
      fixture.dependencies(
        initialize: () async {
          initializeCalls++;
          if (initializeCalls == 1) {
            throw PlatformException(code: 'ride_alert_foreground_required');
          }
          return fixture.components;
        },
      ),
    );
    addTearDown(host.dispose);

    await tester.pumpWidget(
      RideGetherBootstrapApp(
        bootstrap: host,
        readyBuilder: (_) =>
            const MaterialApp(home: Scaffold(body: Text('RideGether ready'))),
      ),
    );
    await tester.pump();
    expect(
      find.text('Open RideGether on your phone to resume ride alerts.'),
      findsOneWidget,
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('RideGether ready'), findsOneWidget);
    expect(initializeCalls, 2);
  });

  testWidgets('foreground timeout after resume retries once without looping', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    var initializeCalls = 0;
    final fixture = _RuntimeFixture();
    final host = RideGetherRuntimeBootstrap(
      fixture.dependencies(
        initialize: () async {
          initializeCalls++;
          throw PlatformException(code: 'ride_alert_foreground_required');
        },
      ),
    );
    addTearDown(host.dispose);

    await tester.pumpWidget(RideGetherBootstrapApp(bootstrap: host));
    await tester.pumpAndSettle();
    expect(initializeCalls, 2);
    expect(
      find.text('Open RideGether on your phone to resume ride alerts.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'car-only runApp startup invokes no Activity UI permission disclosure or browser operation',
    (tester) async {
      var activityOnlyCalls = 0;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      for (final channelName in <String>[
        'app.ridegether.mobile/external_links',
        'flutter.baseflow.com/permissions/methods',
      ]) {
        messenger.setMockMethodCallHandler(MethodChannel(channelName), (
          call,
        ) async {
          activityOnlyCalls++;
          fail('Headless startup invoked ${call.method} on $channelName');
        });
      }
      final fixture = _RuntimeFixture();
      final host = RideGetherRuntimeBootstrap(fixture.dependencies());
      addTearDown(host.dispose);

      await tester.pumpWidget(RideGetherBootstrapApp(bootstrap: host));
      await tester.pump();

      expect(activityOnlyCalls, 0);
      expect(find.byType(Dialog), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);

      for (final channelName in <String>[
        'app.ridegether.mobile/external_links',
        'flutter.baseflow.com/permissions/methods',
      ]) {
        messenger.setMockMethodCallHandler(MethodChannel(channelName), null);
      }
    },
  );

  test('terminal ride recovery clears the scoped identity', () async {
    var clearCalls = 0;
    final fixture = _RuntimeFixture(
      apiClient: _FakeRideApiClient(response: {'error': 'ride_not_found'}),
    );

    final host = RideGetherRuntimeBootstrap(
      fixture.dependencies(
        recoveryIdentity: const RideRecoveryIdentity(
          rideId: 'ride-1',
          memberId: 'member-1',
        ),
        onClearRecovery: () async => clearCalls++,
      ),
    );
    final runtime = await host.start();

    expect(runtime.sessionController.state.status, RideSessionStatus.ended);
    expect(clearCalls, 1);
  });

  test('transient Supabase session restore failure never creates a new anonymous identity', () async {
    var restoreAttempts = 0;
    final authClient = _FakeAuthClient();
    final fixture = _RuntimeFixture(authClient: authClient);
    final dependencies = fixture.dependencies(
      initialize: () async {
        restoreAttempts++;
        if (restoreAttempts == 1) {
          throw const RuntimeBootstrapException(
            'auth_restore_failed',
            retryable: true,
          );
        }
        return fixture.components;
      },
    );
    final host = RideGetherRuntimeBootstrap(dependencies);

    await expectLater(
      host.start(),
      throwsA(
        isA<RuntimeBootstrapException>()
            .having((error) => error.code, 'code', 'auth_restore_failed')
            .having((error) => error.retryable, 'retryable', isTrue),
      ),
    );
    expect(authClient.signInCalls, 0);

    final runtime = await host.start();
    expect(runtime.authenticatedUserId, 'anonymous-1');
    expect(authClient.signInCalls, 1);
    expect(restoreAttempts, 2);
  });
}

const _activeState = {
  'ride': _ride,
  'activeRoute': _route,
  'members': [
    {
      'id': 'member-1',
      'rideId': 'ride-1',
      'userId': 'user-1',
      'displayName': 'Leader',
      'role': 'leader',
      'joinedAt': '2026-09-13T10:00:00.000Z',
      'avatarPath': null,
    },
  ],
  'locations': <Object?>[],
  'events': <Object?>[],
  'myMemberId': 'member-1',
};

final class _RuntimeFixture {
  _RuntimeFixture({
    _FakeAuthClient? authClient,
    _FakeRideApiClient? apiClient,
    CarPendingOperationStore? pendingOperationStore,
    CarPreparedOperationStore? preparedOperationStore,
  }) : authClient = authClient ?? _FakeAuthClient(),
       apiClient = apiClient ?? _FakeRideApiClient(response: const {}) {
    rideApi = RideApi(this.apiClient);
    sessionController = RideSessionController(rideApi);
    authBootstrap = AuthBootstrap(this.authClient);
    appRouter = AppRouter(rideApi, sessionController: sessionController);
    alertPlatform = _RuntimeAlertPlatform();
    alertChannel = _RuntimeAlertChannel();
    alertRuntimeController = RideAlertRuntimeController(
      sessionController: sessionController,
      rideApi: rideApi,
      platform: alertPlatform,
      channelFactory: ({required rideId, required memberId}) => alertChannel,
    );
    components = RideGetherRuntimeComponents(
      appRouter: appRouter,
      rideApi: rideApi,
      authBootstrap: authBootstrap,
      sessionController: sessionController,
      alertRuntimeController: alertRuntimeController,
      startupDiagnostic: null,
      pendingOperationStore: pendingOperationStore,
      preparedOperationStore: preparedOperationStore,
    );
  }

  final _FakeAuthClient authClient;
  final _FakeRideApiClient apiClient;
  late final RideApi rideApi;
  late final RideSessionController sessionController;
  late final AuthBootstrap authBootstrap;
  late final AppRouter appRouter;
  late final _RuntimeAlertPlatform alertPlatform;
  late final _RuntimeAlertChannel alertChannel;
  late final RideAlertRuntimeController alertRuntimeController;
  late final RideGetherRuntimeComponents components;

  RideGetherRuntimeDependencies dependencies({
    Future<RideGetherRuntimeComponents> Function()? initialize,
    RideRecoveryIdentity? recoveryIdentity,
    Future<void> Function()? onClearRecovery,
    void Function()? onReadRecovery,
  }) => RideGetherRuntimeDependencies(
    initializeComponents: initialize ?? () async => components,
    readRecoveryIdentity: () async {
      onReadRecovery?.call();
      return recoveryIdentity;
    },
    clearTerminalRecoveryIdentity: onClearRecovery ?? () async {},
  );
}

final class _RuntimeAlertChannel implements RealtimeRideChannel {
  @override
  Stream<LiveRiderState> get states => const Stream.empty();
  @override
  Stream<RideEvent> get events => const Stream.empty();
  @override
  Stream<RideEventAcknowledgement> get acknowledgements => const Stream.empty();
  @override
  Stream<void> get membershipChanges => const Stream.empty();
  @override
  Stream<RideChannelConnectionState> get connectionStates =>
      const Stream.empty();
  @override
  Future<void> connect() async {}
  @override
  Future<void> send(LiveRiderState state) async {}
  @override
  Future<void> dispose() async {}
}

final class _RuntimeAlertPlatform implements RideAlertPlatform {
  int startRideCalls = 0;
  @override
  Stream<RideAlertAction> get actions => const Stream.empty();
  @override
  Future<void> prepareRideRecovery({
    required String rideId,
    required String memberId,
  }) async {}
  @override
  Future<void> startRide({
    required String rideId,
    required String memberId,
  }) async => startRideCalls++;
  @override
  Future<void> stopRide() async {}
  @override
  Future<void> endRide() async {}
  @override
  Future<void> playMessage({
    required String eventId,
    required String sender,
    required String text,
  }) async {}
  @override
  Future<void> activateSos(SosAlertPresentation alert) async {}
  @override
  Future<void> updateSos(SosAlertPresentation alert) async {}
  @override
  Future<void> acknowledgeSosLocally(
    PendingSosAcknowledgement acknowledgement,
  ) async {}
  @override
  Future<void> resolveSos(String eventId) async {}
  @override
  Future<List<PendingSosAcknowledgement>> pendingAcknowledgements() async =>
      const [];
  @override
  Future<void> completeAcknowledgement(
    PendingSosAcknowledgement acknowledgement,
  ) async {}
  @override
  Future<RideAlertSnapshot?> loadSnapshot() async => null;
  @override
  Future<void> saveSnapshot(RideAlertSnapshot snapshot) async {}
}

final class _RecordingPreparedStore implements CarPreparedOperationStore {
  _RecordingPreparedStore({required this.onRead});

  final void Function() onRead;

  @override
  Future<void> clear() async {}

  @override
  Future<CarPreparedOperationRecord?> read() async {
    onRead();
    return null;
  }

  @override
  Future<void> write(CarPreparedOperationRecord record) async {}
}

final class _FakeAuthClient implements AuthClient {
  _FakeAuthClient({this.onSignIn});

  final void Function()? onSignIn;
  int signInCalls = 0;
  String? _userId;

  @override
  String? get currentUserId => _userId;

  @override
  bool get currentUserIsAnonymous => true;

  @override
  Future<String> restoreExistingSession() async => currentUserId!;

  @override
  Future<String> signInAnonymously() async {
    onSignIn?.call();
    signInCalls++;
    return _userId = 'anonymous-1';
  }

  @override
  Future<void> signOutLocal() async => _userId = null;
}

final class _FakeRideApiClient implements RideApiClient {
  _FakeRideApiClient({
    Map<String, dynamic>? response,
    List<Map<String, dynamic>>? responses,
    this.onInvoke,
  }) : response = response ?? const {},
       _responses = responses == null ? null : List.of(responses);

  Map<String, dynamic> response;
  final List<Map<String, dynamic>>? _responses;
  final void Function(Map<String, dynamic> body)? onInvoke;

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    onInvoke?.call(body);
    final responses = _responses;
    if (responses != null) return responses.removeAt(0);
    return response;
  }
}
