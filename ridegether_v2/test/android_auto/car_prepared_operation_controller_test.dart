import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/core/api/api_failure.dart';
import 'package:ridegether_v2/features/android_auto/application/car_prepared_operation_controller.dart';
import 'package:ridegether_v2/features/android_auto/data/car_prepared_operation_store.dart';
import 'package:ridegether_v2/features/android_auto/domain/car_prepared_operation.dart';
import 'package:ridegether_v2/features/rides/application/ride_session_controller.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';
import 'package:ridegether_v2/features/rides/domain/route_candidate.dart';

const _route = RouteCandidate(
  routeToken: 'route-token',
  encodedPolyline: 'encoded',
  distanceM: 1000,
  durationS: 600,
);

const _summary = CarPreparedSummary(
  title: 'Create ride',
  primaryText: 'Origin to Destination',
  secondaryText: '10 min',
);

const _createPayload = <String, Object?>{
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
};

const _ride = <String, Object?>{
  'id': 'ride-1',
  'code': 'ABCD-1234',
  'name': null,
  'leaderUserId': 'user-1',
  'status': 'waiting',
  'originName': 'Origin',
  'destinationName': 'Destination',
  'travelMode': 'TWO_WHEELER',
  'behindThresholdM': 800,
  'activeRouteVersion': 1,
};

const _member = <String, Object?>{
  'id': 'member-1',
  'rideId': 'ride-1',
  'userId': 'user-1',
  'displayName': 'Leader',
  'role': 'leader',
  'joinedAt': '2026-09-30T00:00:00.000Z',
  'avatarPath': null,
};

const _canonicalRoute = <String, Object?>{
  'version': 1,
  'routeToken': 'route-token',
  'encodedPolyline': 'encoded',
  'distanceM': 1000,
  'durationS': 600,
  'originLat': 1.0,
  'originLng': 2.0,
  'destinationLat': 3.0,
  'destinationLng': 4.0,
  'travelMode': 'TWO_WHEELER',
};

Map<String, dynamic> get _routePreview => {
  'candidates': [_route.toJson()],
};

Map<String, dynamic> get _created => {
  'ride': _ride,
  'member': _member,
  'activeRoute': _canonicalRoute,
};

Map<String, dynamic> get _waitingState => {
  'ride': _ride,
  'activeRoute': _canonicalRoute,
  'members': [_member],
  'locations': <Object?>[],
  'events': <Object?>[],
  'myMemberId': 'member-1',
};

void main() {
  test(
    'validated draft needs explicit handoff with exact 15-minute expiry',
    () async {
      final fixture = _Fixture([_routePreview]);

      await fixture.controller.validateCreateDraft(
        draftId: 'draft-1',
        revision: 1,
        payload: _createPayload,
        selectedRoute: _route,
        summary: _summary,
      );

      expect(fixture.controller.record!.handoff, isNull);
      final handoff = await fixture.controller.handoffToCar();
      expect(handoff.state, CarHandoffState.carReady);
      expect(handoff.readyAt, fixture.now);
      expect(handoff.expiresAt, fixture.now.add(const Duration(minutes: 15)));
    },
  );

  test(
    'current-location Create can be validated and handed to the car',
    () async {
      final fixture = _Fixture([_routePreview]);

      await fixture.controller.validateCreateDraft(
        draftId: 'draft-current-location',
        revision: 1,
        payload: {..._createPayload, 'originPlaceId': ''},
        selectedRoute: _route,
        summary: _summary,
      );
      final handoff = await fixture.controller.handoffToCar();

      expect(handoff.state, CarHandoffState.carReady);
      expect(fixture.controller.record!.draft!.payload['originPlaceId'], '');
    },
  );

  test('current-location Create can be confirmed from the car', () async {
    final fixture = _Fixture([_routePreview, _routePreview, _created]);
    await fixture.controller.validateCreateDraft(
      draftId: 'draft-current-location',
      revision: 1,
      payload: {..._createPayload, 'originPlaceId': ''},
      selectedRoute: _route,
      summary: _summary,
    );
    final handoff = await fixture.controller.handoffToCar();

    final result = await fixture.controller.confirmPreparedOperation(
      handoffId: handoff.handoffId,
      draftRevision: handoff.draftRevision,
      operationId: '123e4567-e89b-42d3-a456-426614174039',
    );

    expect(result, CarPreparedExecutionResult.waitingRoom);
    expect(fixture.session.state.status, RideSessionStatus.waitingRoom);
  });

  test(
    'refreshes the selected route token and duration before dispatch',
    () async {
      const refreshedRoute = RouteCandidate(
        routeToken: 'refreshed-token',
        encodedPolyline: 'encoded',
        distanceM: 1000,
        durationS: 610,
      );
      const finalRoute = RouteCandidate(
        routeToken: 'final-token',
        encodedPolyline: 'encoded',
        distanceM: 1000,
        durationS: 620,
      );
      final fixture = _Fixture([
        {
          'candidates': [refreshedRoute.toJson()],
        },
        {
          'candidates': [finalRoute.toJson()],
        },
        _created,
      ]);

      await fixture.validateCreate();
      expect(
        fixture.controller.record!.draft!.payload['selectedRoute'],
        refreshedRoute.toJson(),
      );
      final handoff = await fixture.controller.handoffToCar();
      final result = await fixture.controller.confirmPreparedOperation(
        handoffId: handoff.handoffId,
        draftRevision: handoff.draftRevision,
        operationId: '123e4567-e89b-42d3-a456-426614174040',
      );

      expect(result, CarPreparedExecutionResult.waitingRoom);
      expect(fixture.client.bodies.last['selectedRoute'], finalRoute.toJson());
    },
  );

  test('rejects a refreshed route with different geometry', () async {
    final fixture = _Fixture([
      {
        'candidates': [
          {..._route.toJson(), 'encodedPolyline': 'different'},
        ],
      },
    ]);

    await expectLater(
      fixture.validateCreate(),
      throwsA(
        isA<ApiFailure>().having(
          (error) => error.code,
          'code',
          'route_invalid',
        ),
      ),
    );
  });

  test(
    'cancel and expiry retain a valid draft and next handoff is fresh',
    () async {
      final fixture = _Fixture([_routePreview]);
      await fixture.validateCreate();
      final first = await fixture.controller.handoffToCar();

      await fixture.controller.cancelHandoff(
        first.handoffId,
        first.draftRevision,
      );
      expect(fixture.controller.record!.draft, isNotNull);
      expect(fixture.controller.record!.handoff, isNull);

      fixture.now = fixture.now.add(const Duration(minutes: 2));
      final second = await fixture.controller.handoffToCar();
      expect(second.handoffId, isNot(first.handoffId));
      expect(second.expiresAt, fixture.now.add(const Duration(minutes: 15)));

      fixture.now = second.expiresAt;
      await fixture.controller.expireIfNeeded();
      expect(fixture.controller.record!.draft, isNotNull);
      expect(fixture.controller.record!.handoff, isNull);
    },
  );

  test(
    'editing revokes handoff and requires validation before another handoff',
    () async {
      final fixture = _Fixture([_routePreview]);
      await fixture.validateCreate();
      await fixture.controller.handoffToCar();

      await fixture.controller.markDraftEdited('draft-1', 2);

      expect(fixture.controller.record, isNull);
      expect(fixture.controller.handoffToCar(), throwsStateError);
    },
  );

  test('a newer handoff supersedes the old handoff', () async {
    final fixture = _Fixture([_routePreview]);
    await fixture.validateCreate();
    final first = await fixture.controller.handoffToCar();
    final second = await fixture.controller.handoffToCar();

    expect(second.handoffId, isNot(first.handoffId));
    expect(fixture.controller.record!.handoff, second);
  });

  test('handoff rejects a draft replaced after car validation', () async {
    final fixture = _Fixture([_routePreview, _routePreview]);
    await fixture.validateCreate();
    await fixture.controller.validateCreateDraft(
      draftId: 'draft-2',
      revision: 1,
      payload: _createPayload,
      selectedRoute: _route,
      summary: _summary,
    );

    await expectLater(
      fixture.controller.handoffToCar(
        expectedDraftId: 'draft-1',
        expectedRevision: 1,
      ),
      throwsA(isA<ApiFailure>()),
    );
    expect(fixture.controller.record?.draft?.draftId, 'draft-2');
    expect(fixture.controller.record?.handoff, isNull);
  });

  test(
    'same-user token refresh preserves Car Ready but identity change clears it',
    () async {
      final fixture = _Fixture([_routePreview]);
      await fixture.validateCreate();
      final handoff = await fixture.controller.handoffToCar();

      await fixture.controller.handleAuthContext(
        userId: 'user-1',
        restorationComplete: true,
      );
      expect(fixture.controller.record!.handoff, handoff);

      await fixture.controller.handleAuthContext(
        userId: 'user-2',
        restorationComplete: true,
      );
      expect(fixture.controller.record, isNull);
    },
  );

  test('transient auth restore failure retains state and never creates an identity', () async {
    final store = MemoryCarPreparedOperationStore();
    final fixture = _Fixture([_routePreview], store: store);
    await fixture.validateCreate();
    await fixture.controller.handoffToCar();
    final restored = _Fixture(const [], store: store, userId: null);

    await restored.controller.restore();
    await restored.controller.handleAuthContext(
      userId: null,
      restorationComplete: false,
    );

    expect(restored.controller.record, isNotNull);
    expect(restored.userId, isNull);
  });

  test('expiry is rechecked immediately before Create dispatch', () async {
    final fixture = _Fixture([_routePreview]);
    await fixture.validateCreate();
    final handoff = await fixture.controller.handoffToCar();
    fixture.now = handoff.expiresAt;

    final result = await fixture.controller.confirmPreparedOperation(
      handoffId: handoff.handoffId,
      draftRevision: handoff.draftRevision,
      operationId: '123e4567-e89b-42d3-a456-426614174040',
    );

    expect(result, CarPreparedExecutionResult.expired);
    expect(fixture.client.bodies, hasLength(1));
  });

  test(
    'Create confirmation persists before dispatch and reaches waiting room',
    () async {
      final fixture = _Fixture([_routePreview, _routePreview, _created]);
      await fixture.validateCreate();
      final handoff = await fixture.controller.handoffToCar();

      final result = await fixture.controller.confirmPreparedOperation(
        handoffId: handoff.handoffId,
        draftRevision: handoff.draftRevision,
        operationId: '123e4567-e89b-42d3-a456-426614174040',
      );

      expect(result, CarPreparedExecutionResult.waitingRoom);
      expect(fixture.session.state.status, RideSessionStatus.waitingRoom);
      expect(
        fixture.client.bodies.last['operationId'],
        '123e4567-e89b-42d3-a456-426614174040',
      );
      expect(fixture.controller.record!.execution, isNull);
    },
  );

  test('prepared confirmation cannot replace an already active ride', () async {
    final fixture = _Fixture([
      _routePreview,
      {
        ..._waitingState,
        'ride': {..._ride, 'status': 'active'},
      },
      _routePreview,
      _created,
    ]);
    await fixture.validateCreate();
    final handoff = await fixture.controller.handoffToCar();
    await fixture.session.join('ABCD-1234', 'Rider');

    final result = await fixture.controller.confirmPreparedOperation(
      handoffId: handoff.handoffId,
      draftRevision: handoff.draftRevision,
      operationId: '123e4567-e89b-42d3-a456-426614174040',
    );

    expect(result, CarPreparedExecutionResult.invalidated);
    expect(fixture.session.state.status, RideSessionStatus.activeRide);
    expect(fixture.client.bodies.map((body) => body['action']), [
      'route_preview',
      'join',
    ]);
  });

  test(
    'prepared confirmation rejects a ride activated during revalidation',
    () async {
      final fixture = _Fixture([
        _routePreview,
        {
          ..._waitingState,
          'ride': {..._ride, 'status': 'active'},
        },
      ]);
      await fixture.validateCreate();
      final handoff = await fixture.controller.handoffToCar();
      fixture.client.routeGate = Completer<Map<String, dynamic>>();
      final pending = fixture.controller.confirmPreparedOperation(
        handoffId: handoff.handoffId,
        draftRevision: handoff.draftRevision,
        operationId: '123e4567-e89b-42d3-a456-426614174040',
      );
      await Future<void>.delayed(Duration.zero);
      await fixture.session.join('ABCD-1234', 'Rider');
      fixture.client.routeGate!.complete(_routePreview);

      expect(await pending, CarPreparedExecutionResult.invalidated);
      expect(fixture.session.state.status, RideSessionStatus.activeRide);
      expect(fixture.client.bodies.map((body) => body['action']), [
        'route_preview',
        'route_preview',
        'join',
      ]);
    },
  );

  test(
    'retryable Start recovery keeps operationType and the identical UUID',
    () async {
      final store = MemoryCarPreparedOperationStore();
      const operationId = '123e4567-e89b-42d3-a456-426614174041';
      await store.write(
        const CarPreparedOperationRecord(
          execution: CarExecutionState(
            operationId: operationId,
            operationType: CarExecutionType.start,
            requestHash: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
            status: CarExecutionStatus.retryableFailure,
            errorCode: 'network_error',
            retryable: true,
            rideId: 'ride-1',
            memberId: 'member-1',
          ),
        ),
      );
      final fixture = _Fixture([
        {
          'operationId': operationId,
          'operationType': 'start',
          'status': 'succeeded',
          'rideId': 'ride-1',
          'memberId': 'member-1',
          'errorCode': null,
          'resultAvailable': true,
          'ride': {..._ride, 'status': 'active'},
          'member': _member,
          'activeRoute': _canonicalRoute,
        },
        {
          ..._waitingState,
          'ride': {..._ride, 'status': 'active'},
        },
      ], store: store);

      await fixture.controller.restore();
      final result = await fixture.controller.resolveOperation();

      expect(result, CarPreparedExecutionResult.activeRide);
      expect(fixture.client.bodies.first, {
        'action': 'operation_state',
        'operationId': operationId,
        'operationType': 'start',
      });
      expect(
        fixture.client.bodies.any((body) => body['action'] == 'create'),
        isFalse,
      );
      expect(
        fixture.client.bodies.any((body) => body['action'] == 'join'),
        isFalse,
      );
    },
  );

  test('new drafts cannot overwrite an unresolved operation', () async {
    for (final create in [true, false]) {
      final store = MemoryCarPreparedOperationStore();
      const execution = CarExecutionState(
        operationId: '123e4567-e89b-42d3-a456-426614174041',
        operationType: CarExecutionType.create,
        requestHash:
            'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        status: CarExecutionStatus.retryableFailure,
        errorCode: 'network_error',
        retryable: true,
      );
      await store.write(const CarPreparedOperationRecord(execution: execution));
      final fixture = _Fixture([
        _routePreview,
        {'ride': _ride},
      ], store: store);
      await fixture.controller.restore();

      final attempt = create
          ? fixture.validateCreate()
          : fixture.controller.validateJoinDraft(
              draftId: 'another-draft',
              revision: 1,
              payload: {'code': 'ABCD1234', 'displayName': 'Rider'},
            );
      await expectLater(
        attempt,
        throwsA(
          isA<ApiFailure>().having(
            (failure) => failure.code,
            'code',
            'operation_in_progress',
          ),
        ),
      );
      expect(fixture.controller.record?.execution, execution);
      expect(fixture.client.bodies, isEmpty);
    }
  });

  test(
    'unresolved execution survives draft edits and repeated confirmation',
    () async {
      final fixture = _Fixture([_routePreview]);
      await fixture.validateCreate();
      final handoff = await fixture.controller.handoffToCar();
      final ready = fixture.controller.record!;
      const execution = CarExecutionState(
        operationId: '123e4567-e89b-42d3-a456-426614174041',
        operationType: CarExecutionType.create,
        requestHash:
            'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        status: CarExecutionStatus.retryableFailure,
        errorCode: 'network_error',
        retryable: true,
      );
      await fixture.store.write(
        CarPreparedOperationRecord(
          draft: ready.draft,
          handoff: ready.handoff,
          execution: execution,
        ),
      );
      final restored = _Fixture([], store: fixture.store);
      await restored.controller.restore();

      await restored.controller.markDraftEdited('draft-1', 2);
      expect(restored.controller.record?.execution, execution);
      await expectLater(
        restored.controller.handoffToCar(),
        throwsA(isA<ApiFailure>()),
      );
      final result = await restored.controller.confirmPreparedOperation(
        handoffId: handoff.handoffId,
        draftRevision: handoff.draftRevision,
        operationId: '123e4567-e89b-42d3-a456-426614174042',
      );
      expect(result, CarPreparedExecutionResult.retryableFailure);
      expect(restored.controller.record?.execution, execution);
      expect(restored.client.bodies, isEmpty);
    },
  );
}

final class _Fixture {
  _Fixture(
    List<Map<String, dynamic>> responses, {
    MemoryCarPreparedOperationStore? store,
    this.userId = 'user-1',
  }) : client = _QueueClient(responses),
       store = store ?? MemoryCarPreparedOperationStore() {
    api = RideApi(client);
    session = RideSessionController(api);
    controller = CarPreparedOperationController(
      rideApi: api,
      sessionController: session,
      store: this.store,
      currentUserId: () => userId,
      now: () => now,
      newId: () => 'generated-${++generatedIds}',
    );
  }

  final _QueueClient client;
  final MemoryCarPreparedOperationStore store;
  String? userId;
  DateTime now = DateTime.utc(2026, 9, 30, 10);
  int generatedIds = 0;
  late final RideApi api;
  late final RideSessionController session;
  late final CarPreparedOperationController controller;

  Future<void> validateCreate() => controller.validateCreateDraft(
    draftId: 'draft-1',
    revision: 1,
    payload: _createPayload,
    selectedRoute: _route,
    summary: _summary,
  );
}

final class _QueueClient implements RideApiClient {
  _QueueClient(List<Map<String, dynamic>> responses)
    : _responses = List.of(responses);

  final List<Map<String, dynamic>> _responses;
  final List<Map<String, dynamic>> bodies = [];
  Completer<Map<String, dynamic>>? routeGate;

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    bodies.add(body);
    if (body['action'] == 'route_preview' && routeGate != null) {
      return routeGate!.future;
    }
    return _responses.removeAt(0);
  }
}
