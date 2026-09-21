import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/rides/application/ride_session_controller.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';

class FakeRideApiClient implements RideApiClient {
  FakeRideApiClient(this.response);
  final Map<String, dynamic> response;

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async =>
      response;
}

const memberJson = {
  'id': 'member-1',
  'rideId': 'ride-1',
  'userId': 'leader-1',
  'displayName': 'Leader',
  'role': 'leader',
  'joinedAt': '2026-09-13T10:00:00.000Z',
};

Map<String, dynamic> rideJson(String status) => {
  'id': 'ride-1',
  'code': 'ABCD-1234',
  'name': null,
  'leaderUserId': 'leader-1',
  'status': status,
  'originName': 'Origin',
  'destinationName': 'Destination',
  'travelMode': 'DRIVE',
  'behindThresholdM': 800,
  'activeRouteVersion': 1,
};

void main() {
  test(
    'joining a waiting ride routes to the waiting room, not live navigation',
    () async {
      final controller = RideSessionController(
        RideApi(
          FakeRideApiClient({
            'ride': rideJson('waiting'),
            'activeRoute': null,
            'members': [memberJson],
            'myMemberId': 'member-1',
          }),
        ),
      );

      await controller.join('ABCD-1234', 'Rider');

      expect(controller.state.status, RideSessionStatus.waitingRoom);
    },
  );

  test(
    'a late joiner to an active ride goes directly to the live-screen flow',
    () async {
      final controller = RideSessionController(
        RideApi(
          FakeRideApiClient({
            'ride': rideJson('active'),
            'activeRoute': null,
            'members': [memberJson],
            'myMemberId': 'member-2',
          }),
        ),
      );

      await controller.join('ABCD-1234', 'Late Rider');

      expect(controller.state.status, RideSessionStatus.activeRide);
    },
  );

  test('joining an ended or unknown ride surfaces a friendly error, not raw backend text', () async {
    final controller = RideSessionController(
      RideApi(FakeRideApiClient({'error': 'ride_not_found'})),
    );

    await controller.join('GONE-0000', 'Someone');

    expect(controller.state.status, RideSessionStatus.error);
    expect(controller.state.errorMessage, isNot(contains('ride_not_found')));
  });
}
