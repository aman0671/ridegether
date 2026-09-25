import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/rides/application/ride_session_controller.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';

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
      expect(client.bodies.single, {'action': 'state', 'rideId': 'ride-1'});
    },
  );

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
}
