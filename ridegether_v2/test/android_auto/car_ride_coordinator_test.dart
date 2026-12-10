import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/android_auto/application/car_phone_setup_gate.dart';
import 'package:ridegether_v2/features/android_auto/application/car_direct_operation_controller.dart';
import 'package:ridegether_v2/features/android_auto/application/car_prepared_operation_controller.dart';
import 'package:ridegether_v2/features/android_auto/application/car_ride_coordinator.dart';
import 'package:ridegether_v2/features/android_auto/data/car_pending_operation_store.dart';
import 'package:ridegether_v2/features/android_auto/data/car_prepared_operation_store.dart';
import 'package:ridegether_v2/features/android_auto/domain/car_prepared_operation.dart';
import 'package:ridegether_v2/features/android_auto/domain/car_runtime_contract.dart';
import 'package:ridegether_v2/features/auth/auth_bootstrap.dart';
import 'package:ridegether_v2/features/navigation/application/location_permission_service.dart';
import 'package:ridegether_v2/features/rides/application/ride_session_controller.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';
import 'package:ridegether_v2/features/rides/domain/route_candidate.dart';

const _operationId = '123e4567-e89b-42d3-a456-426614174000';
const _secondOperationId = '123e4567-e89b-42d3-a456-426614174001';

void main() {
  test(
    'profile availability changes without exposing the profile name',
    () async {
      String? name = 'Profile Rider';
      final fixture = _Fixture(currentProfileDisplayName: () => name);
      await fixture.coordinator.initialize();

      expect(fixture.coordinator.snapshot.hasProfileDisplayName, isTrue);
      expect(
        jsonEncode(fixture.coordinator.snapshot.toChannel()),
        isNot(contains('Profile Rider')),
      );
      name = null;
      fixture.coordinator.handleAuthStateChanged();
      expect(fixture.coordinator.snapshot.hasProfileDisplayName, isFalse);
    },
  );

  test(
    'initialize publishes restoring then ready with monotonic revisions',
    () async {
      final fixture = _Fixture();
      final snapshots = <CarRuntimeSnapshot>[];
      fixture.coordinator.snapshots.listen(snapshots.add);

      await fixture.coordinator.initialize();

      expect(snapshots.map((value) => value.runtimeStatus), [
        CarRuntimeStatus.restoring,
        CarRuntimeStatus.ready,
      ]);
      expect(snapshots[1].revision, greaterThan(snapshots[0].revision));
      expect(
        identical(
          fixture.coordinator.sessionController,
          fixture.sessionController,
        ),
        isTrue,
      );
    },
  );

  test(
    'identical native operation retries execute once and preserve UUID',
    () async {
      final response = Completer<Map<String, dynamic>>();
      final fixture = _Fixture(client: _QueuedRideApiClient([response.future]));
      await fixture.coordinator.initialize();
      final command = _createCommand();

      final first = fixture.coordinator.execute(command);
      final retry = fixture.coordinator.execute(command);
      expect(identical(first, retry), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(fixture.client.bodies, hasLength(1));

      response.complete(_createdRideResponse);
      final results = await Future.wait([first, retry]);
      expect(results.first.operationId, _operationId);
      expect(results.first.success, isTrue);
      expect(fixture.client.bodies, hasLength(1));
    },
  );

  test('reusing an operation ID with changed input is rejected', () async {
    final fixture = _Fixture(
      client: _QueuedRideApiClient([Future.value(_createdRideResponse)]),
    );
    await fixture.coordinator.initialize();
    await fixture.coordinator.execute(_createCommand());

    final conflict = await fixture.coordinator.execute(
      _createCommand(destinationName: 'Changed'),
    );

    expect(conflict.success, isFalse);
    expect(conflict.errorCode, 'operation_id_conflict');
    expect(fixture.client.bodies, hasLength(1));
  });

  test(
    'direct car place inputs use their endpoint before ride-action gating',
    () async {
      final directOperations = _FakeDirectOperationEndpoint();
      final fixture = _Fixture(directOperationController: directOperations);
      await fixture.coordinator.initialize();

      final response = await fixture.coordinator.execute(
        CarRuntimeCommand.fromChannel({
          'protocolVersion': 3,
          'operationId': _operationId,
          'type': 'searchPlaces',
          'payload': {'query': 'Destination'},
        }),
      );

      expect(response.success, isTrue);
      expect(
        directOperations.commands.single.type,
        CarRuntimeCommandType.searchPlaces,
      );

      final originResponse = await fixture.coordinator.execute(
        CarRuntimeCommand.fromChannel({
          'protocolVersion': 3,
          'operationId': '123e4567-e89b-42d3-a456-426614174001',
          'type': 'selectOrigin',
          'payload': {'selectionId': 'origin-selection'},
        }),
      );

      expect(originResponse.success, isTrue);
      for (final (type, payload, id) in [
        (
          'searchAlongRoutePlaces',
          {'query': 'fuel'},
          '123e4567-e89b-42d3-a456-426614174002',
        ),
        (
          'previewActiveRouteForStop',
          {'selectionId': 'stop-selection'},
          '123e4567-e89b-42d3-a456-426614174003',
        ),
        (
          'searchWaitingStopPlaces',
          {'query': 'fuel'},
          '123e4567-e89b-42d3-a456-426614174004',
        ),
        (
          'previewWaitingStop',
          {'selectionId': 'stop-selection'},
          '123e4567-e89b-42d3-a456-426614174005',
        ),
        (
          'previewWaitingRouteEdit',
          {'action': 'remove', 'stopIndex': 0, 'routeVersion': 1},
          '123e4567-e89b-42d3-a456-426614174006',
        ),
        (
          'selectWaitingRoute',
          {'selectionId': 'route-selection'},
          '123e4567-e89b-42d3-a456-426614174007',
        ),
      ]) {
        final response = await fixture.coordinator.execute(
          CarRuntimeCommand.fromChannel({
            'protocolVersion': 3,
            'operationId': id,
            'type': type,
            'payload': payload,
          }),
        );
        expect(response.success, isTrue);
      }
      expect(directOperations.commands.map((command) => command.type), [
        CarRuntimeCommandType.searchPlaces,
        CarRuntimeCommandType.selectOrigin,
        CarRuntimeCommandType.searchAlongRoutePlaces,
        CarRuntimeCommandType.previewActiveRouteForStop,
        CarRuntimeCommandType.searchWaitingStopPlaces,
        CarRuntimeCommandType.previewWaitingStop,
        CarRuntimeCommandType.previewWaitingRouteEdit,
        CarRuntimeCommandType.selectWaitingRoute,
      ]);
      expect(fixture.client.bodies, isEmpty);
    },
  );

  test('waiting leader QR request reaches the direct operation endpoint', () async {
    final directOperations = _FakeDirectOperationEndpoint();
    final fixture = _Fixture(
      client: _QueuedRideApiClient([Future.value(_waitingWithRouteState)]),
      directOperationController: directOperations,
    );
    await fixture.coordinator.initialize();
    await fixture.sessionController.join('ABCD-1234', 'Leader');

    final command = CarRuntimeCommand.fromChannel({
      'protocolVersion': 3,
      'operationId': _operationId,
      'type': 'getJoinQr',
      'payload': <String, Object?>{},
    });
    final response = await fixture.coordinator.execute(command);

    expect(response.success, isTrue);
    expect(directOperations.commands.single.type, CarRuntimeCommandType.getJoinQr);
    directOperations.rejectQr = true;
    final retry = await fixture.coordinator.execute(command);
    expect(retry.errorCode, 'action_not_available');
    expect(directOperations.commands, hasLength(2));
  });

  test(
    'active ride leader can update the current waypoint from the car',
    () async {
      final initial = {
        'ride': {..._ride, 'status': 'active', 'activeRouteVersion': 1},
        'activeRoute': {
          ..._waitingWithRouteState['activeRoute'] as Map<String, dynamic>,
          'version': 1,
          'waypoints': [
            {'placeId': 'fuel', 'name': 'Fuel', 'lat': 2.0, 'lng': 3.0},
          ],
        },
        'members': [_member],
        'locations': <Object?>[],
        'events': <Object?>[],
        'myMemberId': 'member-1',
        'routeProgress': {
          'routeVersion': 1,
          'nextStopIndex': 0,
          'status': 'waiting',
          'arrivedMemberIds': ['member-1'],
        },
      };
      final fixture = _Fixture(
        client: _QueuedRideApiClient([
          Future.value(initial),
          Future.value({
            'progress': {
              'routeVersion': 1,
              'nextStopIndex': 1,
              'status': 'en_route',
              'arrivedMemberIds': [],
            },
          }),
        ]),
      );
      await fixture.coordinator.initialize();
      await fixture.sessionController.restoreActiveRide('ride-1', 'member-1');

      expect(
        fixture.coordinator.snapshot.availableActions,
        contains('updateRouteProgress'),
      );
      expect(fixture.coordinator.snapshot.ride?.currentMemberArrived, isTrue);
      final response = await fixture.coordinator.execute(
        CarRuntimeCommand.fromChannel({
          'protocolVersion': 3,
          'operationId': '123e4567-e89b-42d3-a456-426614174341',
          'type': 'updateRouteProgress',
          'payload': {'action': 'resume', 'routeVersion': 1, 'stopIndex': 0},
        }),
      );

      expect(response.success, isTrue);
      expect(
        fixture.sessionController.state.status,
        RideSessionStatus.activeRide,
      );
      expect(fixture.sessionController.state.routeProgress?.nextStopIndex, 1);
      expect(fixture.coordinator.snapshot.ride?.currentMemberArrived, isFalse);
      expect(fixture.client.bodies.last['action'], 'route_progress');
      expect(fixture.client.bodies.last['progressAction'], 'resume');
    },
  );

  test(
    'queued mutation waits then revalidates authoritative ride state',
    () async {
      final createResponse = Completer<Map<String, dynamic>>();
      final joinResponse = Completer<Map<String, dynamic>>();
      final fixture = _Fixture(
        client: _QueuedRideApiClient([
          createResponse.future,
          joinResponse.future,
        ]),
      );
      await fixture.coordinator.initialize();

      final create = fixture.coordinator.execute(_createCommand());
      final join = fixture.coordinator.execute(_joinCommand());
      await Future<void>.delayed(Duration.zero);
      expect(fixture.client.bodies, hasLength(1));

      createResponse.complete(_createdRideResponse);
      await create;
      final joinResult = await join;
      expect(joinResult.errorCode, 'action_not_available');
      expect(fixture.client.bodies, hasLength(1));
      expect(joinResponse.isCompleted, isFalse);
    },
  );

  test(
    'cold start recovers a lost Create response and clears journal',
    () async {
      final store = MemoryCarPendingOperationStore();
      await store.upsert(
        const CarPendingOperation(
          operationId: _operationId,
          type: 'createRide',
          requestHash: 'safe-hash',
        ),
      );
      final fixture = _Fixture(
        store: store,
        client: _QueuedRideApiClient([
          Future.value({
            'operationId': _operationId,
            'status': 'succeeded',
            'rideId': 'ride-1',
            'memberId': 'member-1',
            'resultAvailable': true,
            'ride': _ride,
            'member': _member,
          }),
          Future.value(_waitingStateResponse),
        ]),
      );

      await fixture.coordinator.initialize();

      expect(
        fixture.sessionController.state.status,
        RideSessionStatus.waitingRoom,
      );
      expect(await store.readAll(), isEmpty);
      expect(
        fixture.coordinator.snapshot.operation?.status,
        CarOperationStatus.succeeded,
      );
    },
  );

  test(
    'absent Create recovery becomes retryable without losing journal',
    () async {
      final store = MemoryCarPendingOperationStore();
      await store.upsert(
        const CarPendingOperation(
          operationId: _operationId,
          type: 'createRide',
          requestHash: 'safe-hash',
        ),
      );
      final fixture = _Fixture(
        store: store,
        client: _QueuedRideApiClient([
          Future.value({'error': 'operation_not_found'}),
        ]),
      );

      await fixture.coordinator.initialize();

      expect(
        fixture.coordinator.snapshot.operation?.status,
        CarOperationStatus.failed,
      );
      expect(fixture.coordinator.snapshot.operation?.retryable, isTrue);
      expect(await store.readAll(), hasLength(1));
    },
  );

  test('auth generation change discards a stale mutation completion', () async {
    final response = Completer<Map<String, dynamic>>();
    final auth = _FakeAuthClient(userId: 'user-1');
    final fixture = _Fixture(
      authClient: auth,
      client: _QueuedRideApiClient([response.future]),
    );
    await fixture.coordinator.initialize();

    final pending = fixture.coordinator.execute(_createCommand());
    auth.userId = 'user-2';
    fixture.coordinator.handleAuthStateChanged();
    response.complete(_createdRideResponse);

    final result = await pending;
    expect(result.success, isFalse);
    expect(result.errorCode, 'auth_changed');
    expect(fixture.sessionController.state.status, RideSessionStatus.idle);
  });

  test(
    'auth change during delayed phone readiness dispatches no API call',
    () async {
      final gate = _DelayedSetupGate();
      final auth = _FakeAuthClient(userId: 'user-1');
      final fixture = _Fixture(authClient: auth, phoneSetupGate: gate);
      await fixture.coordinator.initialize();

      final pending = fixture.coordinator.execute(
        _createCommand(usesCurrentLocation: true),
      );
      await gate.started.future;
      auth.userId = 'user-2';
      fixture.coordinator.handleAuthStateChanged();
      gate.complete(const CarPhoneSetupReadiness.allowed());

      final result = await pending;
      expect(result.errorCode, 'auth_changed');
      expect(fixture.client.bodies, isEmpty);
    },
  );

  test(
    'auth change during delayed journal write dispatches no API call',
    () async {
      final store = _DelayedPendingStore();
      final auth = _FakeAuthClient(userId: 'user-1');
      final fixture = _Fixture(authClient: auth, store: store);
      await fixture.coordinator.initialize();

      final pending = fixture.coordinator.execute(_createCommand());
      await store.upsertStarted.future;
      auth.userId = 'user-2';
      fixture.coordinator.handleAuthStateChanged();
      store.releaseUpsert.complete();

      final result = await pending;
      expect(result.errorCode, 'auth_changed');
      expect(fixture.client.bodies, isEmpty);
      expect(await store.readAll(), isEmpty);
    },
  );

  test(
    'auth change during completed journal write cannot publish success',
    () async {
      final store = _DelayedCompletedPendingStore();
      final auth = _FakeAuthClient(userId: 'user-1');
      final fixture = _Fixture(
        authClient: auth,
        store: store,
        client: _QueuedRideApiClient([Future.value(_createdRideResponse)]),
      );
      await fixture.coordinator.initialize();

      final pending = fixture.coordinator.execute(_createCommand());
      await store.completedUpsertStarted.future;
      auth.userId = 'user-2';
      fixture.coordinator.handleAuthStateChanged();
      store.releaseCompletedUpsert.complete();

      final result = await pending;
      expect(result.success, isFalse);
      expect(result.errorCode, 'auth_changed');
      expect(
        fixture.coordinator.snapshot.operation?.status,
        isNot(CarOperationStatus.succeeded),
      );
      await Future<void>.delayed(Duration.zero);
      expect(await store.readAll(), isEmpty);
    },
  );

  test('retryable failure can replay the same operation UUID', () async {
    final fixture = _Fixture(
      client: _QueuedRideApiClient([
        Future.value({'error': 'server_error'}),
        Future.value(_createdRideResponse),
      ]),
    );
    await fixture.coordinator.initialize();
    final command = _createCommand();

    final failed = await fixture.coordinator.execute(command);
    final replayed = await fixture.coordinator.execute(command);

    expect(failed.retryable, isTrue);
    expect(replayed.success, isTrue);
    expect(fixture.client.bodies, hasLength(2));
    expect(
      fixture.client.bodies.every(
        (body) => body['operationId'] == _operationId,
      ),
      isTrue,
    );
  });

  test('actions require authentication leader role and active route', () async {
    final unauthenticated = _Fixture(authClient: _FakeAuthClient(userId: null));
    await unauthenticated.coordinator.initialize();
    expect(unauthenticated.coordinator.snapshot.availableActions, isEmpty);

    final client = _QueuedRideApiClient([
      Future.value(_riderWaitingStateResponse),
    ]);
    final rider = _Fixture(client: client);
    await rider.coordinator.initialize();
    await rider.sessionController.restoreActiveRide('ride-1', 'member-rider');
    expect(rider.coordinator.snapshot.availableActions, isEmpty);
    final blocked = await rider.coordinator.execute(_createCommand());
    expect(blocked.errorCode, 'action_not_available');
    expect(client.bodies, hasLength(1));
  });

  test(
    'multiple observers receive one authoritative controller outcome',
    () async {
      final fixture = _Fixture(
        client: _QueuedRideApiClient([Future.value(_createdRideResponse)]),
      );
      await fixture.coordinator.initialize();
      final first = <CarRuntimeSnapshot>[];
      final second = <CarRuntimeSnapshot>[];
      fixture.coordinator.snapshots.listen(first.add);
      fixture.coordinator.snapshots.listen(second.add);

      await fixture.coordinator.execute(_createCommand());

      expect(first.last.revision, second.last.revision);
      expect(first.last.ride?.rideId, 'ride-1');
      expect(second.last.ride?.rideId, 'ride-1');
    },
  );

  test(
    'pending-operation journal stores only approved non-secret fields',
    () async {
      final store = MemoryCarPendingOperationStore();
      await store.upsert(
        const CarPendingOperation(
          operationId: _operationId,
          type: 'joinRide',
          requestHash: 'hash',
          rideId: 'ride-1',
          memberId: 'member-1',
        ),
      );

      expect(store.debugChannelValues(), [
        {
          'operationId': _operationId,
          'type': 'joinRide',
          'requestHash': 'hash',
          'rideId': 'ride-1',
          'memberId': 'member-1',
        },
      ]);
    },
  );

  test(
    'coordinator blocks Start without requesting phone permissions',
    () async {
      final reader = _DeniedStatusReader();
      final fixture = _Fixture(
        phoneSetupGate: CarPhoneSetupGate(reader),
        client: _QueuedRideApiClient([Future.value(_waitingWithRouteState)]),
      );
      await fixture.coordinator.initialize();
      await fixture.sessionController.restoreActiveRide('ride-1', 'member-1');
      final command = CarRuntimeCommand.internal(
        operationId: _operationId,
        type: CarRuntimeCommandType.startRide,
        payload: const <String, Object?>{},
      );

      final response = await fixture.coordinator.execute(command);

      expect(response.success, isFalse);
      expect(response.errorCode, 'phone_setup_required');
      expect(
        fixture.coordinator.snapshot.phoneSetup.message,
        'Complete setup on phone',
      );
      expect(reader.statusReads, 1);
    },
  );

  test('coordinator confirms only a Dart-owned prepared handoff', () async {
    final fixture = _Fixture(
      client: _QueuedRideApiClient([
        Future.value({
          'candidates': [
            const RouteCandidate(
              routeToken: 'route-token',
              encodedPolyline: 'encoded',
              distanceM: 1000,
              durationS: 600,
            ).toJson(),
          ],
        }),
        Future.value({
          'candidates': [
            const RouteCandidate(
              routeToken: 'route-token',
              encodedPolyline: 'encoded',
              distanceM: 1000,
              durationS: 600,
            ).toJson(),
          ],
        }),
        Future.value({
          ..._createdRideResponse,
          'activeRoute': _waitingWithRouteState['activeRoute'],
        }),
      ]),
      withPreparedController: true,
    );
    await fixture.coordinator.initialize();
    await fixture.preparedController!.validateCreateDraft(
      draftId: 'draft-1',
      revision: 1,
      payload: const {
        'displayName': 'Leader',
        'originPlaceId': 'origin-place',
        'originName': 'Origin',
        'originLat': 1.0,
        'originLng': 2.0,
        'destinationPlaceId': 'destination-place',
        'destinationName': 'Destination',
        'destinationLat': 3.0,
        'destinationLng': 4.0,
        'travelMode': 'TWO_WHEELER',
        'behindThresholdM': 800,
      },
      selectedRoute: const RouteCandidate(
        routeToken: 'route-token',
        encodedPolyline: 'encoded',
        distanceM: 1000,
        durationS: 600,
      ),
      summary: const CarPreparedSummary(
        title: 'Create ride',
        primaryText: 'Origin to Destination',
      ),
    );
    final handoff = await fixture.preparedController!.handoffToCar();

    final result = await fixture.coordinator.confirmPreparedOperation(
      handoffId: handoff.handoffId,
      draftRevision: handoff.draftRevision,
      operationId: _operationId,
    );

    expect(result, CarPreparedExecutionResult.waitingRoom);
    expect(
      fixture.sessionController.state.status,
      RideSessionStatus.waitingRoom,
    );
  });
}

CarRuntimeCommand _createCommand({
  String destinationName = 'Destination',
  bool usesCurrentLocation = false,
}) => CarRuntimeCommand.internal(
  operationId: _operationId,
  type: CarRuntimeCommandType.createRide,
  payload: {
    'displayName': 'Leader',
    'originPlaceId': 'origin-place',
    'originName': 'Origin',
    'originLat': 1.0,
    'originLng': 2.0,
    'destinationPlaceId': 'destination-place',
    'destinationName': destinationName,
    'destinationLat': 3.0,
    'destinationLng': 4.0,
    'travelMode': 'TWO_WHEELER',
    'behindThresholdM': 800,
    'usesCurrentLocation': usesCurrentLocation,
  },
);

CarRuntimeCommand _joinCommand() => CarRuntimeCommand.internal(
  operationId: _secondOperationId,
  type: CarRuntimeCommandType.joinRide,
  payload: const {'code': 'ABCD-1234', 'displayName': 'Rider'},
);

const _ride = {
  'id': 'ride-1',
  'code': 'ABCD-1234',
  'name': null,
  'leaderUserId': 'user-1',
  'status': 'waiting',
  'originName': 'Origin',
  'destinationName': 'Destination',
  'travelMode': 'TWO_WHEELER',
  'behindThresholdM': 800,
  'activeRouteVersion': null,
};

const _member = {
  'id': 'member-1',
  'rideId': 'ride-1',
  'userId': 'user-1',
  'displayName': 'Leader',
  'role': 'leader',
  'joinedAt': '2026-09-29T00:00:00.000Z',
  'avatarPath': null,
};

const _createdRideResponse = {'ride': _ride, 'member': _member};

const _waitingStateResponse = {
  'ride': _ride,
  'activeRoute': null,
  'members': [_member],
  'locations': <Object?>[],
  'events': <Object?>[],
  'myMemberId': 'member-1',
};

const _waitingWithRouteState = {
  'ride': _ride,
  'activeRoute': {
    'version': 1,
    'routeToken': 'route-token',
    'encodedPolyline': 'encoded',
    'distanceM': 1000,
    'durationS': 600,
    'originLat': 1.0,
    'originLng': 2.0,
    'destinationLat': 3.0,
    'destinationLng': 4.0,
  },
  'members': [_member],
  'locations': <Object?>[],
  'events': <Object?>[],
  'myMemberId': 'member-1',
};

const _riderWaitingStateResponse = {
  'ride': _ride,
  'activeRoute': null,
  'members': [
    {
      'id': 'member-rider',
      'rideId': 'ride-1',
      'userId': 'user-1',
      'displayName': 'Rider',
      'role': 'rider',
      'joinedAt': '2026-09-29T00:00:00.000Z',
      'avatarPath': null,
    },
  ],
  'locations': <Object?>[],
  'events': <Object?>[],
  'myMemberId': 'member-rider',
};

final class _Fixture {
  _Fixture({
    _QueuedRideApiClient? client,
    _FakeAuthClient? authClient,
    CarPendingOperationStore? store,
    CarPhoneSetupReadinessGate? phoneSetupGate,
    CarDirectOperationEndpoint? directOperationController,
    String? Function()? currentProfileDisplayName,
    bool withPreparedController = false,
  }) : client = client ?? _QueuedRideApiClient(const []),
       authClient = authClient ?? _FakeAuthClient(userId: 'user-1'),
       store = store ?? MemoryCarPendingOperationStore() {
    rideApi = RideApi(this.client);
    sessionController = RideSessionController(rideApi);
    preparedController = withPreparedController
        ? CarPreparedOperationController(
            rideApi: rideApi,
            sessionController: sessionController,
            store: MemoryCarPreparedOperationStore(),
            currentUserId: () => this.authClient.userId,
          )
        : null;
    coordinator = CarRideCoordinator(
      rideApi: rideApi,
      sessionController: sessionController,
      authBootstrap: AuthBootstrap(this.authClient),
      pendingOperationStore: this.store,
      phoneSetupGate: phoneSetupGate,
      preparedOperationController: preparedController,
      directOperationController: directOperationController,
      currentProfileDisplayName: currentProfileDisplayName,
    );
  }

  final _QueuedRideApiClient client;
  final _FakeAuthClient authClient;
  final CarPendingOperationStore store;
  late final RideApi rideApi;
  late final RideSessionController sessionController;
  late final CarPreparedOperationController? preparedController;
  late final CarRideCoordinator coordinator;
}

final class _FakeDirectOperationEndpoint implements CarDirectOperationEndpoint {
  final commands = <CarRuntimeCommand>[];
  bool rejectQr = false;

  @override
  Future<CarRuntimeResponse> execute(CarRuntimeCommand command) async {
    commands.add(command);
    if (rejectQr && command.type == CarRuntimeCommandType.getJoinQr) {
      return CarRuntimeResponse.failure(
        operationId: command.operationId,
        errorCode: 'action_not_available',
        retryable: false,
      );
    }
    return CarRuntimeResponse.success(operationId: command.operationId);
  }

  @override
  void handleAuthStateChanged() {}
}

final class _DelayedSetupGate implements CarPhoneSetupReadinessGate {
  final started = Completer<void>();
  final _result = Completer<CarPhoneSetupReadiness>();

  void complete(CarPhoneSetupReadiness result) => _result.complete(result);

  @override
  Future<CarPhoneSetupReadiness> readinessFor(
    CarPhoneSetupOperation operation, {
    bool usesCurrentLocation = false,
  }) {
    if (!started.isCompleted) started.complete();
    return _result.future;
  }
}

final class _DelayedPendingStore implements CarPendingOperationStore {
  final operations = <String, CarPendingOperation>{};
  final upsertStarted = Completer<void>();
  final releaseUpsert = Completer<void>();

  @override
  Future<List<CarPendingOperation>> readAll() async =>
      operations.values.toList();

  @override
  Future<void> remove(String operationId) async {
    operations.remove(operationId);
  }

  @override
  Future<void> upsert(CarPendingOperation operation) async {
    if (!upsertStarted.isCompleted) upsertStarted.complete();
    await releaseUpsert.future;
    operations[operation.operationId] = operation;
  }
}

final class _DelayedCompletedPendingStore implements CarPendingOperationStore {
  final operations = <String, CarPendingOperation>{};
  final completedUpsertStarted = Completer<void>();
  final releaseCompletedUpsert = Completer<void>();
  var upsertCalls = 0;

  @override
  Future<List<CarPendingOperation>> readAll() async =>
      operations.values.toList();

  @override
  Future<void> remove(String operationId) async {
    operations.remove(operationId);
  }

  @override
  Future<void> upsert(CarPendingOperation operation) async {
    upsertCalls++;
    if (upsertCalls == 2) {
      completedUpsertStarted.complete();
      await releaseCompletedUpsert.future;
    }
    operations[operation.operationId] = operation;
  }
}

final class _DeniedStatusReader implements CarLocationPermissionStatusReader {
  int statusReads = 0;

  @override
  Future<LocationPermissionState> foregroundStatus() async {
    statusReads++;
    return LocationPermissionState.denied;
  }

  @override
  Future<LocationPermissionState> backgroundStatus() async {
    statusReads++;
    return LocationPermissionState.denied;
  }
}

final class _QueuedRideApiClient implements RideApiClient {
  _QueuedRideApiClient(List<Future<Map<String, dynamic>>> responses)
    : _responses = List.of(responses);

  final List<Future<Map<String, dynamic>>> _responses;
  final bodies = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) {
    bodies.add(body);
    return _responses.removeAt(0);
  }
}

final class _FakeAuthClient implements AuthClient {
  _FakeAuthClient({required this.userId});

  String? userId;

  @override
  String? get currentUserId => userId;

  @override
  bool get currentUserIsAnonymous => true;

  @override
  Future<String> restoreExistingSession() async => currentUserId!;

  @override
  Future<String> signInAnonymously() async => userId = 'anonymous-1';

  @override
  Future<void> signOutLocal() async => userId = null;
}
