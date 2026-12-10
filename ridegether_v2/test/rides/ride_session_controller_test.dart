import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/core/api/api_failure.dart';
import 'package:ridegether_v2/features/rides/application/ride_session_controller.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';
import 'package:ridegether_v2/features/rides/domain/route_candidate.dart';
import 'package:ridegether_v2/features/rides/domain/ride_route_progress.dart';

class FakeRideApiClient implements RideApiClient {
  FakeRideApiClient(this.responses);
  final List<Map<String, dynamic>> responses;
  int _calls = 0;
  final List<Map<String, dynamic>> bodies = [];

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    bodies.add(body);
    return responses[_calls++];
  }
}

class DeferredRideApiClient implements RideApiClient {
  final response = Completer<Map<String, dynamic>>();

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) =>
      response.future;
}

class DeferredRouteReplacementClient implements RideApiClient {
  final replacement = Completer<Map<String, dynamic>>();
  final actions = <String>[];

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    actions.add(body['action'] as String);
    if (body['action'] == 'replace_active_route') return replacement.future;
    return {
      'ride': {...rideJson, 'status': 'active'},
      'activeRoute': canonicalRouteJson,
      'members': [memberJson],
      'locations': [locationJson],
      'events': const [],
      'myMemberId': 'member-1',
    };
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
  'activeRouteVersion': 1,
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
};

void main() {
  test(
    'cold recovery authorizes identity and restores the active route',
    () async {
      final client = FakeRideApiClient([
        {
          'ride': {...rideJson, 'status': 'active'},
          'activeRoute': canonicalRouteJson,
          'members': [memberJson],
          'locations': [locationJson],
          'events': const [],
          'myMemberId': 'member-1',
        },
      ]);
      final controller = RideSessionController(RideApi(client));

      expect(await controller.restoreActiveRide('ride-1', 'member-1'), isTrue);
      expect(controller.state.status, RideSessionStatus.activeRide);
      expect(controller.state.activeRoute?.version, 1);
      expect(controller.state.members.single.isLeader, isTrue);
      expect(client.bodies.single, {'action': 'state', 'rideId': 'ride-1'});
    },
  );

  test('active ride recovery restores the current stop plan and server dwell history', () async {
    final client = FakeRideApiClient([
      {
        'ride': {...rideJson, 'status': 'active'},
        'activeRoute': {
          ...canonicalRouteJson,
          'waypoints': [
            {
              'placeId': 'fuel',
              'name': 'Fuel',
              'lat': 1.5,
              'lng': 2.5,
              'category': 'fuel',
              'dwellS': 300,
              'notes': 'Pump 2',
              'etaS': 720,
            },
          ],
        },
        'members': [memberJson],
        'locations': [locationJson],
        'events': const [],
        'myMemberId': 'member-1',
        'routeProgress': {
          'routeVersion': 1,
          'nextStopIndex': 0,
          'status': 'waiting',
          'arrivedMemberIds': ['member-1', 'member-2'],
          'minimumDepartureAt': '2026-12-06T00:05:00Z',
          'waitingSince': '2026-12-06T00:00:00Z',
          'stopStates': [
            {
              'stopIndex': 0,
              'status': 'waiting',
              'waitingStartedAt': '2026-12-06T00:00:00Z',
              'endedAt': null,
            },
          ],
        },
      },
    ]);
    final controller = RideSessionController(RideApi(client));

    expect(await controller.restoreActiveRide('ride-1', 'member-1'), isTrue);
    expect(controller.state.activeRoute!.waypoints.single.dwellS, 300);
    expect(controller.state.activeRoute!.waypoints.single.notes, 'Pump 2');
    expect(controller.state.activeRoute!.waypoints.single.etaS, 720);
    expect(
      controller.state.routeProgress!.status,
      RideRouteProgressStatus.waiting,
    );
    expect(controller.state.routeProgress!.arrivedMemberIds, [
      'member-1',
      'member-2',
    ]);
    expect(
      controller.state.routeProgress!.minimumDepartureAt,
      DateTime.utc(2026, 12, 6, 0, 5),
    );
    expect(
      controller.state.routeProgress!.stopStates.single.status,
      RideStopStatus.waiting,
    );
  });

  test('starts idle', () {
    final controller = RideSessionController(RideApi(FakeRideApiClient([])));
    expect(controller.state.status, RideSessionStatus.idle);
  });

  test('joining a waiting ride moves to waitingRoom', () async {
    final client = FakeRideApiClient([
      {
        'ride': rideJson,
        'activeRoute': canonicalRouteJson,
        'members': [memberJson],
        'locations': [locationJson],
        'myMemberId': 'member-1',
      },
    ]);
    final controller = RideSessionController(RideApi(client));

    await controller.join('ABCD-1234', 'Leader');

    expect(controller.state.status, RideSessionStatus.waitingRoom);
    expect(controller.state.ride?.id, 'ride-1');
    expect(controller.state.activeRoute?.version, 1);
    expect(controller.state.members.single.avatarPath, 'leader-1/avatar.jpg');
    expect(controller.state.locations.single.memberId, 'member-2');
  });

  test('create forwards the caller-owned operation id unchanged', () async {
    final client = FakeRideApiClient([
      {'ride': rideJson, 'member': memberJson},
    ]);
    final controller = RideSessionController(RideApi(client));

    await controller.createRide(
      operationId: '123e4567-e89b-42d3-a456-426614174000',
      displayName: 'Leader',
      originPlaceId: 'origin-place',
      originName: 'Origin',
      originLat: 1,
      originLng: 2,
      destinationPlaceId: 'destination-place',
      destinationName: 'Destination',
      destinationLat: 3,
      destinationLng: 4,
    );

    expect(
      client.bodies.single['operationId'],
      '123e4567-e89b-42d3-a456-426614174000',
    );
  });

  test(
    'Create with a prepared route enters waitingRoom with that route',
    () async {
      final client = FakeRideApiClient([
        {
          'ride': {...rideJson, 'activeRouteVersion': 1},
          'member': memberJson,
          'activeRoute': canonicalRouteJson,
        },
      ]);
      final controller = RideSessionController(RideApi(client));
      const selectedRoute = RouteCandidate(
        routeToken: 'token-1',
        encodedPolyline: 'encoded-1',
        distanceM: 1000,
        durationS: 600,
      );

      await controller.createRide(
        operationId: '123e4567-e89b-42d3-a456-426614174030',
        displayName: 'Leader',
        originPlaceId: 'origin-place',
        originName: 'Origin',
        originLat: 1,
        originLng: 2,
        destinationPlaceId: 'destination-place',
        destinationName: 'Destination',
        destinationLat: 3,
        destinationLng: 4,
        selectedRoute: selectedRoute,
      );

      expect(controller.state.status, RideSessionStatus.waitingRoom);
      expect(controller.state.activeRoute?.routeToken, 'token-1');
      expect(client.bodies.single['selectedRoute'], selectedRoute.toJson());
    },
  );

  test(
    'active route replacement refreshes destination and version from server',
    () async {
      final client = FakeRideApiClient([
        {
          'ride': {...rideJson, 'status': 'active'},
          'activeRoute': canonicalRouteJson,
          'members': [memberJson],
          'locations': [locationJson],
          'events': const [],
          'myMemberId': 'member-1',
        },
        {
          'activeRoute': {
            ...canonicalRouteJson,
            'version': 2,
            'routeToken': 'token-2',
          },
        },
        {
          'ride': {
            ...rideJson,
            'status': 'active',
            'destinationName': 'New destination',
            'activeRouteVersion': 2,
          },
          'activeRoute': {
            ...canonicalRouteJson,
            'version': 2,
            'routeToken': 'token-2',
          },
          'members': [memberJson],
          'locations': [locationJson],
          'events': const [],
          'myMemberId': 'member-1',
        },
      ]);
      final controller = RideSessionController(RideApi(client));
      await controller.restoreActiveRide('ride-1', 'member-1');

      await controller.replaceActiveRoute(
        expectedRouteVersion: 1,
        operationId: '123e4567-e89b-42d3-a456-426614174031',
        originLat: 12.0,
        originLng: 77.0,
        candidate: const RouteCandidate(
          routeToken: 'token-2',
          encodedPolyline: 'encoded-1',
          distanceM: 1000,
          durationS: 600,
        ),
      );

      expect(controller.state.ride?.destinationName, 'New destination');
      expect(controller.state.ride?.activeRouteVersion, 2);
      expect(controller.state.activeRoute?.version, 2);
      expect(client.bodies[1]['action'], 'replace_active_route');
      expect(client.bodies[2], {'action': 'state', 'rideId': 'ride-1'});
    },
  );

  test(
    'leader resume advances shared stop while ride remains active',
    () async {
      final client = FakeRideApiClient([
        {
          'ride': {...rideJson, 'status': 'active'},
          'activeRoute': {
            ...canonicalRouteJson,
            'waypoints': [
              {'placeId': 'fuel', 'name': 'Fuel', 'lat': 2.0, 'lng': 3.0},
            ],
          },
          'members': [memberJson],
          'locations': [locationJson],
          'events': const [],
          'myMemberId': 'member-1',
          'routeProgress': {
            'routeVersion': 1,
            'nextStopIndex': 0,
            'status': 'waiting',
            'arrivedMemberIds': ['member-1'],
          },
        },
        {
          'progress': {
            'routeVersion': 1,
            'nextStopIndex': 1,
            'status': 'en_route',
            'arrivedMemberIds': [],
          },
        },
      ]);
      final controller = RideSessionController(RideApi(client));
      await controller.restoreActiveRide('ride-1', 'member-1');

      await controller.updateRouteProgress(
        action: RideRouteProgressAction.resume,
        stopIndex: 0,
        operationId: '123e4567-e89b-42d3-a456-426614174341',
      );

      expect(controller.state.status, RideSessionStatus.activeRide);
      expect(controller.state.routeProgress?.nextStopIndex, 1);
      expect(
        controller.state.routeProgress?.status,
        RideRouteProgressStatus.enRoute,
      );
      expect(client.bodies.last['action'], 'route_progress');
      expect(client.bodies.last['progressAction'], 'resume');
    },
  );

  test('route progress retry reuses its operation ID until success', () async {
    final client = FakeRideApiClient([
      {
        'ride': {...rideJson, 'status': 'active'},
        'activeRoute': {
          ...canonicalRouteJson,
          'waypoints': [
            {'placeId': 'fuel', 'name': 'Fuel', 'lat': 2.0, 'lng': 3.0},
          ],
        },
        'members': [memberJson],
        'locations': [locationJson],
        'events': const [],
        'myMemberId': 'member-1',
        'routeProgress': {
          'routeVersion': 1,
          'nextStopIndex': 0,
          'status': 'waiting',
          'arrivedMemberIds': ['member-1'],
        },
      },
      {'error': 'group_not_ready'},
      {
        'progress': {
          'routeVersion': 1,
          'nextStopIndex': 1,
          'status': 'en_route',
          'arrivedMemberIds': [],
        },
      },
    ]);
    final controller = RideSessionController(RideApi(client));
    await controller.restoreActiveRide('ride-1', 'member-1');

    await expectLater(
      controller.updateRouteProgress(
        action: RideRouteProgressAction.resume,
        stopIndex: 0,
      ),
      throwsA(isA<ApiFailure>()),
    );
    await controller.updateRouteProgress(
      action: RideRouteProgressAction.resume,
      stopIndex: 0,
    );

    final progressRequests = client.bodies
        .where((body) => body['action'] == 'route_progress')
        .toList();
    expect(progressRequests, hasLength(2));
    expect(
      progressRequests[1]['operationId'],
      progressRequests[0]['operationId'],
    );
    expect(controller.state.routeProgress?.nextStopIndex, 1);
  });

  test(
    'route replacement converges on a newer authoritative version',
    () async {
      final client = FakeRideApiClient([
        {
          'ride': {...rideJson, 'status': 'active'},
          'activeRoute': canonicalRouteJson,
          'members': [memberJson],
          'locations': [locationJson],
          'events': const [],
          'myMemberId': 'member-1',
        },
        {
          'activeRoute': {...canonicalRouteJson, 'version': 2},
        },
        {
          'ride': {...rideJson, 'status': 'active', 'activeRouteVersion': 3},
          'activeRoute': {...canonicalRouteJson, 'version': 3},
          'members': [memberJson],
          'locations': [locationJson],
          'events': const [],
          'myMemberId': 'member-1',
        },
      ]);
      final controller = RideSessionController(RideApi(client));
      await controller.restoreActiveRide('ride-1', 'member-1');

      await controller.replaceActiveRoute(
        expectedRouteVersion: 1,
        operationId: '123e4567-e89b-42d3-a456-426614174031',
        originLat: 12,
        originLng: 77,
        candidate: const RouteCandidate(
          routeToken: 'token-2',
          encodedPolyline: 'encoded-1',
          distanceM: 1000,
          durationS: 600,
        ),
      );

      expect(controller.state.status, RideSessionStatus.activeRide);
      expect(controller.state.activeRoute?.version, 3);
      expect(controller.state.ride?.activeRouteVersion, 3);
    },
  );

  test(
    'route replacement rejects stale or inconsistent refreshed state',
    () async {
      final refreshedStates = [
        {
          'ride': {...rideJson, 'status': 'active', 'activeRouteVersion': 1},
          'activeRoute': canonicalRouteJson,
        },
        {
          'ride': {...rideJson, 'status': 'active', 'activeRouteVersion': 3},
          'activeRoute': {...canonicalRouteJson, 'version': 2},
        },
        {
          'ride': {...rideJson, 'status': 'active', 'activeRouteVersion': 2},
          'activeRoute': null,
        },
        {
          'ride': {
            ...rideJson,
            'id': 'another-ride',
            'status': 'active',
            'activeRouteVersion': 2,
          },
          'activeRoute': {...canonicalRouteJson, 'version': 2},
        },
      ];
      for (final refreshed in refreshedStates) {
        final client = FakeRideApiClient([
          {
            'ride': {...rideJson, 'status': 'active'},
            'activeRoute': canonicalRouteJson,
            'members': [memberJson],
            'locations': [locationJson],
            'events': const [],
            'myMemberId': 'member-1',
          },
          {
            'activeRoute': {...canonicalRouteJson, 'version': 2},
          },
          {
            ...refreshed,
            'members': [memberJson],
            'locations': [locationJson],
            'events': const [],
            'myMemberId': 'member-1',
          },
        ]);
        final controller = RideSessionController(RideApi(client));
        await controller.restoreActiveRide('ride-1', 'member-1');

        await expectLater(
          controller.replaceActiveRoute(
            expectedRouteVersion: 1,
            operationId: '123e4567-e89b-42d3-a456-426614174031',
            originLat: 12,
            originLng: 77,
            candidate: const RouteCandidate(
              routeToken: 'token-2',
              encodedPolyline: 'encoded-1',
              distanceM: 1000,
              durationS: 600,
            ),
          ),
          throwsA(
            isA<ApiFailure>().having(
              (error) => error.code,
              'code',
              'route_refresh_pending',
            ),
          ),
        );
        expect(controller.state.status, RideSessionStatus.activeRide);
        expect(controller.state.activeRoute?.version, 1);
        controller.dispose();
      }
    },
  );

  test(
    'failed route replacement preserves the active ride throughout',
    () async {
      final client = DeferredRouteReplacementClient();
      final controller = RideSessionController(RideApi(client));
      await controller.restoreActiveRide('ride-1', 'member-1');

      final pending = controller.replaceActiveRoute(
        expectedRouteVersion: 1,
        operationId: '123e4567-e89b-42d3-a456-426614174031',
        originLat: 12,
        originLng: 77,
        candidate: const RouteCandidate(
          routeToken: 'token-2',
          encodedPolyline: 'encoded-1',
          distanceM: 1000,
          durationS: 600,
        ),
      );
      final failure = expectLater(
        pending,
        throwsA(
          isA<ApiFailure>().having(
            (error) => error.code,
            'code',
            'route_version_mismatch',
          ),
        ),
      );

      final pendingStatus = controller.state.status;
      final pendingRouteVersion = controller.state.activeRoute?.version;
      await controller.refresh();
      expect(client.actions, ['state', 'replace_active_route']);
      client.replacement.complete({'error': 'route_version_mismatch'});
      await failure;

      expect(pendingStatus, RideSessionStatus.activeRide);
      expect(pendingRouteVersion, 1);
      expect(controller.state.status, RideSessionStatus.activeRide);
      expect(controller.state.activeRoute?.version, 1);
      expect(controller.state.members.single.id, 'member-1');
      expect(controller.state.locations.single.memberId, 'member-2');
      await controller.refresh();
      expect(client.actions, ['state', 'replace_active_route', 'state']);
    },
  );

  test('terminal route replacement failures end the local ride', () async {
    for (final code in ['ride_not_found', 'not_a_member']) {
      final client = DeferredRouteReplacementClient();
      final controller = RideSessionController(RideApi(client));
      await controller.restoreActiveRide('ride-1', 'member-1');
      final pending = controller.replaceActiveRoute(
        expectedRouteVersion: 1,
        operationId: '123e4567-e89b-42d3-a456-426614174031',
        originLat: 12,
        originLng: 77,
        candidate: const RouteCandidate(
          routeToken: 'token-2',
          encodedPolyline: 'encoded-1',
          distanceM: 1000,
          durationS: 600,
        ),
      );
      final failure = expectLater(pending, throwsA(isA<ApiFailure>()));
      client.replacement.complete({'error': code});
      await failure;

      expect(controller.state.status, RideSessionStatus.ended, reason: code);
      controller.dispose();
    }
  });

  test('a backend failure moves to error with a friendly message', () async {
    final client = FakeRideApiClient([
      {'error': 'ride_not_found'},
    ]);
    final controller = RideSessionController(RideApi(client));

    await controller.join('NOPE-0000', 'Someone');

    expect(controller.state.status, RideSessionStatus.error);
    expect(
      controller.state.errorMessage,
      'This ride has ended or no longer exists.',
    );
  });

  test(
    'leader starting the ride with a route selected moves to activeRide',
    () async {
      final client = FakeRideApiClient([
        {
          'ride': rideJson,
          'activeRoute': canonicalRouteJson,
          'members': [memberJson],
          'myMemberId': 'member-1',
        },
        {
          'ride': {...rideJson, 'status': 'active'},
        },
      ]);
      final controller = RideSessionController(RideApi(client));
      await controller.join('ABCD-1234', 'Leader');

      await controller.startRide();

      expect(controller.state.status, RideSessionStatus.activeRide);
      expect(controller.state.ride?.status, 'active');
      expect(
        controller.state.activeRoute?.version,
        1,
        reason: 'route stays known across start',
      );
    },
  );

  test(
    'phone and car Start converge while car retries keep the same UUID',
    () async {
      final activeRide = {...rideJson, 'status': 'active'};
      final client = FakeRideApiClient([
        {
          'ride': rideJson,
          'activeRoute': canonicalRouteJson,
          'members': [memberJson],
          'locations': const [],
          'events': const [],
          'myMemberId': 'member-1',
        },
        {'ride': activeRide},
        {'ride': activeRide},
        {'ride': activeRide},
      ]);
      final controller = RideSessionController(RideApi(client));
      await controller.join('ABCD-1234', 'Leader');
      const startId = '123e4567-e89b-42d3-a456-426614174032';

      await Future.wait([
        controller.startRide(),
        controller.startRide(operationId: startId),
      ]);
      await controller.startRide(operationId: startId);

      expect(controller.state.status, RideSessionStatus.activeRide);
      expect(client.bodies[1], {'action': 'start', 'rideId': 'ride-1'});
      expect(client.bodies[2]['operationId'], startId);
      expect(client.bodies[3]['operationId'], startId);
    },
  );

  test(
    'transient cold recovery failure returns to idle without a form banner',
    () async {
      final controller = RideSessionController(
        RideApi(
          FakeRideApiClient([
            {'error': 'server_error'},
          ]),
        ),
      );

      expect(
        await controller.restoreActiveRide('old-ride', 'old-member'),
        isFalse,
      );

      expect(controller.state.status, RideSessionStatus.idle);
      expect(controller.state.errorMessage, isNull);
    },
  );

  test(
    'transient active-ride refresh failures do not surface a stale banner',
    () async {
      final client = FakeRideApiClient([
        {
          'ride': {...rideJson, 'status': 'active'},
          'activeRoute': canonicalRouteJson,
          'members': [memberJson],
          'locations': [locationJson],
          'events': const [],
          'myMemberId': 'member-1',
        },
        {'error': 'server_error'},
      ]);
      final controller = RideSessionController(RideApi(client));
      expect(await controller.restoreActiveRide('ride-1', 'member-1'), isTrue);

      await controller.refresh();

      expect(controller.state.status, RideSessionStatus.activeRide);
      expect(controller.state.errorMessage, isNull);
      expect(controller.state.activeRoute?.version, 1);
    },
  );

  test(
    'auth change resets the same controller and invalidates pending work',
    () async {
      final client = DeferredRideApiClient();
      final controller = RideSessionController(RideApi(client));

      final pending = controller.join('ABCD-1234', 'Leader');
      expect(controller.state.status, RideSessionStatus.loading);

      controller.resetForAuthChange();
      expect(controller.state.status, RideSessionStatus.idle);

      client.response.complete({
        'ride': rideJson,
        'activeRoute': canonicalRouteJson,
        'members': [memberJson],
        'locations': [locationJson],
        'myMemberId': 'member-1',
      });
      await pending;

      expect(controller.state.status, RideSessionStatus.idle);
    },
  );
}
