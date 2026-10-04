import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/core/api/api_failure.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';
import 'package:ridegether_v2/features/rides/domain/route_candidate.dart';
import 'package:ridegether_v2/features/group_riding/domain/live_rider_state.dart';
import 'package:ridegether_v2/features/integrity/application/integrity_request_signer.dart';
import 'package:ridegether_v2/features/integrity/data/integrity_token_provider.dart';

class FakeIntegrityTokenProvider implements IntegrityTokenProvider {
  final requestHashes = <String>[];

  @override
  Future<String?> requestToken(String requestHash) async {
    requestHashes.add(requestHash);
    return 'test-integrity-token';
  }
}

class FakeRideApiClient implements RideApiClient {
  FakeRideApiClient(this.response);
  Map<String, dynamic> response;
  Map<String, dynamic>? lastBody;

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    lastBody = body;
    return response;
  }
}

const rideJson = {
  'id': 'ride-1',
  'code': 'ABCD-1234',
  'name': null,
  'leaderUserId': 'leader-1',
  'status': 'waiting',
  'originName': 'Origin',
  'destinationName': 'Destination',
  'travelMode': 'DRIVE',
  'behindThresholdM': 800,
  'activeRouteVersion': null,
};

const memberJson = {
  'id': 'member-1',
  'rideId': 'ride-1',
  'userId': 'leader-1',
  'displayName': 'Leader',
  'role': 'leader',
  'joinedAt': '2026-09-13T10:00:00.000Z',
  'avatarPath': 'leader-1/avatar.jpg',
};

const locationJson = {
  'rideId': 'ride-1',
  'memberId': 'member-2',
  'latitude': 12.9716,
  'longitude': 77.5946,
  'recordedAt': '2026-09-13T10:01:00.000Z',
  'speedMps': 11.5,
  'headingDeg': 90.0,
  'accuracyM': 4.0,
  'routeProgressM': 321.5,
  'navigationState': 'onRoute',
  'routeVersion': 1,
};

const canonicalRouteJson = {
  'version': 1,
  'routeToken': 'token-1',
  'encodedPolyline': 'encoded-1',
  'distanceM': 1000,
  'durationS': 600,
  'originLat': 1.0,
  'originLng': 2.0,
  'destinationLat': 3.0,
  'destinationLng': 4.0,
  'travelMode': 'TWO_WHEELER',
};

void main() {
  test(
    'backend ride_not_found becomes a friendly ApiFailure, not a raw code',
    () async {
      final api = RideApi(FakeRideApiClient({'error': 'ride_not_found'}));

      await expectLater(
        () => api.getState('ride-1'),
        throwsA(
          isA<ApiFailure>().having(
            (f) => f.message,
            'message',
            'This ride has ended or no longer exists.',
          ),
        ),
      );
    },
  );

  test('createRide sends the create action and parses ride + member', () async {
    final client = FakeRideApiClient({'ride': rideJson, 'member': memberJson});
    final api = RideApi(client);

    final result = await api.createRide(
      operationId: '123e4567-e89b-42d3-a456-426614174000',
      displayName: 'Leader',
      originPlaceId: 'origin-place',
      originName: 'Origin',
      originLat: 1,
      originLng: 2,
      destinationPlaceId: 'dest-place',
      destinationName: 'Destination',
      destinationLat: 3,
      destinationLng: 4,
    );

    expect(client.lastBody!['action'], 'create');
    expect(
      client.lastBody!['operationId'],
      '123e4567-e89b-42d3-a456-426614174000',
    );
    expect(client.lastBody!['travelMode'], 'TWO_WHEELER');
    expect(result.ride.id, 'ride-1');
    expect(result.member.role, 'leader');
  });

  test('createRide sends and returns the phone-prepared route', () async {
    final client = FakeRideApiClient({
      'ride': {...rideJson, 'activeRouteVersion': 1},
      'member': memberJson,
      'activeRoute': canonicalRouteJson,
    });
    final api = RideApi(client);
    const selectedRoute = RouteCandidate(
      routeToken: 'token-1',
      encodedPolyline: 'encoded-1',
      distanceM: 1000,
      durationS: 600,
    );

    final result = await api.createRide(
      operationId: '123e4567-e89b-42d3-a456-426614174030',
      displayName: 'Leader',
      originPlaceId: 'origin-place',
      originName: 'Origin',
      originLat: 1,
      originLng: 2,
      destinationPlaceId: 'dest-place',
      destinationName: 'Destination',
      destinationLat: 3,
      destinationLng: 4,
      selectedRoute: selectedRoute,
    );

    expect(client.lastBody!['selectedRoute'], selectedRoute.toJson());
    expect(result.activeRoute?.routeToken, 'token-1');
  });

  test(
    'recoverCreateOperation sends only the creator-scoped operation id',
    () async {
      final client = FakeRideApiClient({
        'operationId': '123e4567-e89b-42d3-a456-426614174000',
        'status': 'succeeded',
        'rideId': 'ride-1',
        'memberId': 'member-1',
        'resultAvailable': false,
      });
      final api = RideApi(client);

      final result = await api.recoverCreateOperation(
        '123e4567-e89b-42d3-a456-426614174000',
      );

      expect(client.lastBody, {
        'action': 'create_operation_state',
        'operationId': '123e4567-e89b-42d3-a456-426614174000',
      });
      expect(result.status, CreateOperationStatus.succeeded);
      expect(result.rideId, 'ride-1');
      expect(result.resultAvailable, isFalse);
    },
  );

  test('create integrity hash binds the caller-owned operation id', () async {
    final client = FakeRideApiClient({'ride': rideJson, 'member': memberJson});
    final tokens = FakeIntegrityTokenProvider();
    final api = RideApi(
      client,
      integritySigner: IntegrityRequestSigner(tokens),
      currentUserId: () => 'leader-1',
    );

    Future<void> create(String operationId) async {
      await api.createRide(
        operationId: operationId,
        displayName: 'Leader',
        originPlaceId: 'origin-place',
        originName: 'Origin',
        originLat: 1,
        originLng: 2,
        destinationPlaceId: 'dest-place',
        destinationName: 'Destination',
        destinationLat: 3,
        destinationLng: 4,
      );
    }

    await create('123e4567-e89b-42d3-a456-426614174000');
    await create('123e4567-e89b-42d3-a456-426614174001');

    expect(tokens.requestHashes, hasLength(2));
    expect(tokens.requestHashes.first, isNot(tokens.requestHashes.last));
    expect(client.lastBody!['integrityToken'], 'test-integrity-token');
    expect(client.lastBody!['requestHash'], tokens.requestHashes.last);
  });

  test('previewRide parses the ride', () async {
    final client = FakeRideApiClient({'ride': rideJson});
    final api = RideApi(client);

    final ride = await api.previewRide('ABCD-1234');

    expect(client.lastBody, {'action': 'preview', 'code': 'ABCD-1234'});
    expect(ride.code, 'ABCD-1234');
    expect(ride.isWaiting, true);
  });

  test('previewRouteOptions validates route data without a ride', () async {
    final client = FakeRideApiClient({
      'candidates': [
        {
          'routeToken': 'candidate-1',
          'encodedPolyline': 'polyline-1',
          'distanceM': 1200,
          'durationS': 700,
        },
      ],
    });
    final api = RideApi(client);

    final candidates = await api.previewRouteOptions(
      originPlaceId: 'origin-place',
      originName: 'Origin',
      originLat: 1,
      originLng: 2,
      destinationPlaceId: 'dest-place',
      destinationName: 'Destination',
      destinationLat: 3,
      destinationLng: 4,
      travelMode: 'TWO_WHEELER',
    );

    expect(client.lastBody!['action'], 'route_preview');
    expect(client.lastBody!['rideId'], isNull);
    expect(candidates.single.routeToken, 'candidate-1');
  });

  test(
    'recoverOperation preserves the requested Start operation type',
    () async {
      final client = FakeRideApiClient({
        'operationId': '123e4567-e89b-42d3-a456-426614174032',
        'operationType': 'start',
        'status': 'succeeded',
        'rideId': 'ride-1',
        'memberId': 'member-1',
        'errorCode': null,
        'resultAvailable': true,
        'ride': {...rideJson, 'status': 'active'},
        'member': memberJson,
        'activeRoute': canonicalRouteJson,
      });
      final api = RideApi(client);

      final result = await api.recoverOperation(
        '123e4567-e89b-42d3-a456-426614174032',
        ClientOperationType.start,
      );

      expect(client.lastBody, {
        'action': 'operation_state',
        'operationId': '123e4567-e89b-42d3-a456-426614174032',
        'operationType': 'start',
      });
      expect(result.operationType, ClientOperationType.start);
      expect(result.ride?.isActive, isTrue);
    },
  );

  test('joinRide returns ride status so late joiners can be routed to the live screen', () async {
    final activeRide = {
      ...rideJson,
      'status': 'active',
      'activeRouteVersion': 1,
    };
    final client = FakeRideApiClient({
      'ride': activeRide,
      'activeRoute': canonicalRouteJson,
      'members': [memberJson],
      'myMemberId': 'member-2',
    });
    final api = RideApi(client);

    final state = await api.joinRide('ABCD-1234', 'Rider One');

    expect(client.lastBody, {
      'action': 'join',
      'code': 'ABCD-1234',
      'displayName': 'Rider One',
    });
    expect(state.ride.isActive, true);
    expect(state.activeRoute?.version, 1);
    expect(state.members, hasLength(1));
    expect(state.myMemberId, 'member-2');
  });

  test(
    'getState parses a null activeRoute before a route is selected',
    () async {
      final client = FakeRideApiClient({
        'ride': rideJson,
        'activeRoute': null,
        'members': [memberJson],
        'locations': [locationJson],
        'myMemberId': 'member-1',
      });
      final api = RideApi(client);

      final state = await api.getState('ride-1');

      expect(client.lastBody, {'action': 'state', 'rideId': 'ride-1'});
      expect(state.activeRoute, isNull);
      expect(state.members.single.avatarPath, 'leader-1/avatar.jpg');
      expect(state.locations.single.memberId, 'member-2');
      expect(state.locations.single.routeProgressM, 321.5);
      expect(state.locations.single.navigationState, 'onRoute');
      expect(state.locations.single.routeVersion, 1);
    },
  );

  test(
    'getState defaults absent optional member and location fields',
    () async {
      final client = FakeRideApiClient({
        'ride': rideJson,
        'activeRoute': null,
        'members': [
          {...memberJson}..remove('avatarPath'),
        ],
        'myMemberId': 'member-1',
      });
      final api = RideApi(client);

      final state = await api.getState('ride-1');

      expect(state.members.single.avatarPath, isNull);
      expect(state.locations, isEmpty);
    },
  );

  test('searchPlaces parses suggestions', () async {
    final client = FakeRideApiClient({
      'suggestions': [
        {'placeId': 'p1', 'description': '221B Baker Street'},
      ],
    });
    final api = RideApi(client);

    final suggestions = await api.searchPlaces('Baker', 'session-1');

    expect(client.lastBody, {
      'action': 'place_search',
      'input': 'Baker',
      'sessionToken': 'session-1',
    });
    expect(suggestions, [(placeId: 'p1', description: '221B Baker Street')]);
  });

  test(
    'searchPlaces sends a current-location bias only when complete',
    () async {
      final client = FakeRideApiClient({'suggestions': <dynamic>[]});
      final api = RideApi(client);

      await api.searchPlaces(
        'MG Road',
        'session-1',
        biasLatitude: 12.9716,
        biasLongitude: 77.5946,
      );
      expect(client.lastBody, {
        'action': 'place_search',
        'input': 'MG Road',
        'sessionToken': 'session-1',
        'latitude': 12.9716,
        'longitude': 77.5946,
      });

      await api.searchPlaces('MG Road', 'session-2');
      expect(client.lastBody, {
        'action': 'place_search',
        'input': 'MG Road',
        'sessionToken': 'session-2',
      });
    },
  );

  test('getPlaceDetails parses a place', () async {
    final client = FakeRideApiClient({
      'place': {
        'placeId': 'p1',
        'name': 'Baker Street',
        'lat': 1.5,
        'lng': 2.5,
      },
    });
    final api = RideApi(client);

    final place = await api.getPlaceDetails('p1', 'session-1');

    expect(client.lastBody, {
      'action': 'place_details',
      'placeId': 'p1',
      'sessionToken': 'session-1',
    });
    expect(place, (placeId: 'p1', name: 'Baker Street', lat: 1.5, lng: 2.5));
  });

  test('getRouteOptions parses candidates without storing them', () async {
    final client = FakeRideApiClient({
      'candidates': [
        {
          'routeToken': 'token-1',
          'encodedPolyline': 'poly-1',
          'distanceM': 1000,
          'durationS': 600,
        },
      ],
    });
    final api = RideApi(client);

    final candidates = await api.getRouteOptions('ride-1');

    expect(client.lastBody, {'action': 'route_options', 'rideId': 'ride-1'});
    expect(candidates.single.routeToken, 'token-1');
  });

  test(
    'setTravelMode persists the leader route mode and parses the ride',
    () async {
      final client = FakeRideApiClient({
        'ride': {...rideJson, 'travelMode': 'TWO_WHEELER'},
      });
      final api = RideApi(client);

      final ride = await api.setTravelMode('ride-1', 'TWO_WHEELER');

      expect(client.lastBody, {
        'action': 'set_travel_mode',
        'rideId': 'ride-1',
        'travelMode': 'TWO_WHEELER',
      });
      expect(ride.travelMode, 'TWO_WHEELER');
    },
  );

  test('selectRoute sends the chosen candidate and parses the stored canonical route', () async {
    final client = FakeRideApiClient({'activeRoute': canonicalRouteJson});
    final api = RideApi(client);
    const candidate = RouteCandidate(
      routeToken: 'token-1',
      encodedPolyline: 'encoded-1',
      distanceM: 1000,
      durationS: 600,
    );

    final route = await api.selectRoute('ride-1', candidate);

    expect(client.lastBody, {
      'action': 'select_route',
      'rideId': 'ride-1',
      'candidate': candidate.toJson(),
    });
    expect(route.version, 1);
    expect(route.travelMode, 'TWO_WHEELER');
  });

  test('startRide parses the now-active ride', () async {
    final client = FakeRideApiClient({
      'ride': {...rideJson, 'status': 'active', 'activeRouteVersion': 1},
    });
    final api = RideApi(client);

    final ride = await api.startRide('ride-1');

    expect(client.lastBody, {'action': 'start', 'rideId': 'ride-1'});
    expect(ride.isActive, true);
  });

  test(
    'Join and Start include stable operation IDs only when supplied',
    () async {
      final client = FakeRideApiClient({
        'ride': {...rideJson, 'status': 'active'},
        'activeRoute': canonicalRouteJson,
        'members': [memberJson],
        'locations': const [],
        'events': const [],
        'myMemberId': 'member-1',
      });
      final api = RideApi(client);

      await api.joinRide(
        'ABCD-1234',
        'Rider',
        operationId: '123e4567-e89b-42d3-a456-426614174031',
      );
      expect(
        client.lastBody!['operationId'],
        '123e4567-e89b-42d3-a456-426614174031',
      );

      client.response = {
        'ride': {...rideJson, 'status': 'active'},
      };
      await api.startRide(
        'ride-1',
        operationId: '123e4567-e89b-42d3-a456-426614174032',
      );
      expect(client.lastBody, {
        'action': 'start',
        'rideId': 'ride-1',
        'operationId': '123e4567-e89b-42d3-a456-426614174032',
      });
    },
  );

  test('deleteAccount sends the exact deletion action and boolean', () async {
    final client = FakeRideApiClient({'deletion': 'pending'});
    final api = RideApi(client);

    final result = await api.deleteAccount(endLedRides: false);

    expect(client.lastBody, {'action': 'delete_account', 'endLedRides': false});
    expect(result, AccountDeletionResult.pending);
  });

  test(
    'setAvatar associates an owner-scoped path with the ride member',
    () async {
      final client = FakeRideApiClient({});
      final api = RideApi(client);

      await api.setAvatar('ride-1', 'user-1/avatar.jpg');

      expect(client.lastBody, {
        'action': 'set_avatar',
        'rideId': 'ride-1',
        'avatarPath': 'user-1/avatar.jpg',
      });
    },
  );

  test('publishLocation sends the complete current live state', () async {
    final client = FakeRideApiClient({});
    final api = RideApi(client);
    final state = LiveRiderState(
      memberId: 'member-1',
      latitude: 12.9716,
      longitude: 77.5946,
      routeProgressM: 321.5,
      navigationState: 'onRoute',
      routeVersion: 2,
      recordedAt: DateTime.utc(2026, 9, 18, 11, 59, 55),
    );

    await api.publishLocation('ride-1', state);

    expect(client.lastBody, {
      'action': 'location',
      'rideId': 'ride-1',
      ...state.toJson(),
    });
  });

  test('acknowledgeEvent returns the event and acknowledgement', () async {
    final acknowledgedAt = DateTime.utc(2026, 9, 21, 3);
    final client = FakeRideApiClient({
      'event': {
        'id': 'event-1',
        'rideId': 'ride-1',
        'memberId': 'member-2',
        'type': 'sos',
        'status': 'open',
        'createdAt': '2026-09-21T02:59:00Z',
      },
      'acknowledgement': {
        'eventId': 'event-1',
        'memberId': 'member-1',
        'acknowledgedAt': '2026-09-21T03:00:00Z',
      },
    });
    final api = RideApi(client);

    final result = await api.acknowledgeEvent(
      'ride-1',
      'event-1',
      acknowledgedAt: acknowledgedAt,
    );

    expect(client.lastBody, {
      'action': 'acknowledge_event',
      'rideId': 'ride-1',
      'eventId': 'event-1',
      'acknowledgedAt': '2026-09-21T03:00:00.000Z',
    });
    expect(result.event.id, 'event-1');
    expect(result.acknowledgement, isNotNull);
    expect(result.acknowledgement!.memberId, 'member-1');
    expect(result.acknowledgement!.acknowledgedAt, acknowledgedAt);
  });

  test(
    'acknowledgeEvent preserves a resolved event without an acknowledgement',
    () async {
      final client = FakeRideApiClient({
        'event': {
          'id': 'event-1',
          'rideId': 'ride-1',
          'memberId': 'member-2',
          'type': 'sos',
          'status': 'resolved',
          'createdAt': '2026-09-21T02:59:00Z',
        },
      });
      final api = RideApi(client);

      final result = await api.acknowledgeEvent(
        'ride-1',
        'event-1',
        acknowledgedAt: DateTime.utc(2026, 9, 21, 3),
      );

      expect(result.event.isOpen, isFalse);
      expect(result.acknowledgement, isNull);
    },
  );

  test('requests fastest SOS route with receiver sample', () async {
    final client = FakeRideApiClient({
      'routeSummary': {
        'eventId': 'event-1',
        'distanceM': 7400,
        'durationS': 720,
        'sosLocationRecordedAt': '2026-09-21T03:00:05Z',
        'receiverLocationRecordedAt': '2026-09-21T03:00:00Z',
        'calculatedAt': '2026-09-21T03:00:06Z',
      },
    });
    final api = RideApi(client);

    final summary = await api.getSosRouteSummary(
      rideId: 'ride-1',
      eventId: 'event-1',
      receiverLatitude: 12.9,
      receiverLongitude: 77.5,
      receiverRecordedAt: DateTime.utc(2026, 9, 21, 3),
    );

    expect(summary, isNotNull);
    expect(summary!.eventId, 'event-1');
    expect(summary.distanceM, 7400);
    expect(summary.durationS, 720);
    expect(summary.sosLocationRecordedAt, DateTime.utc(2026, 9, 21, 3, 0, 5));
    expect(summary.receiverLocationRecordedAt, DateTime.utc(2026, 9, 21, 3));
    expect(summary.calculatedAt, DateTime.utc(2026, 9, 21, 3, 0, 6));
    expect(client.lastBody, {
      'action': 'sos_route_summary',
      'rideId': 'ride-1',
      'eventId': 'event-1',
      'receiverLatitude': 12.9,
      'receiverLongitude': 77.5,
      'receiverRecordedAt': '2026-09-21T03:00:00.000Z',
    });
  });

  test('surfaces unavailable SOS routes as an ApiFailure', () async {
    final api = RideApi(
      FakeRideApiClient({'error': 'sos_location_unavailable'}),
    );

    await expectLater(
      () => api.getSosRouteSummary(
        rideId: 'ride-1',
        eventId: 'event-1',
        receiverLatitude: 12.9,
        receiverLongitude: 77.5,
        receiverRecordedAt: DateTime.utc(2026, 9, 21, 3),
      ),
      throwsA(isA<ApiFailure>()),
    );
  });

  test('accepts a graceful unavailable SOS route response', () async {
    final api = RideApi(FakeRideApiClient({'routeSummary': null}));

    final summary = await api.getSosRouteSummary(
      rideId: 'ride-1',
      eventId: 'event-1',
      receiverLatitude: 12.9,
      receiverLongitude: 77.5,
      receiverRecordedAt: DateTime.utc(2026, 9, 21, 3),
    );

    expect(summary, isNull);
  });
}
