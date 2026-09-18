import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:ridegether_v2/core/api/api_failure.dart';
import 'package:ridegether_v2/features/rides/application/ride_session_controller.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';

import 'ride_session_controller_test.dart' as fixtures;

class ThrowingClient implements RideApiClient {
  ThrowingClient(this.error);
  final Exception error;
  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async =>
      throw error;
}

void main() {
  test('HTTP error payload is converted to the same friendly failure as a successful transport', () async {
    final api = RideApi(
      ThrowingClient(
        FunctionException(status: 404, details: {'error': 'ride_not_found'}),
      ),
    );
    await expectLater(
      api.getState('gone'),
      throwsA(
        isA<ApiFailure>().having(
          (e) => e.message,
          'message',
          'This ride has ended or no longer exists.',
        ),
      ),
    );
  });
  test('offline requests become a recoverable product error', () async {
    final api = RideApi(
      ThrowingClient(const SocketException('sensitive host')),
    );
    await expectLater(
      api.getState('ride'),
      throwsA(
        isA<ApiFailure>().having(
          (e) => e.message,
          'message',
          isNot(contains('sensitive host')),
        ),
      ),
    );
  });
  test(
    'a failed start preserves the route and membership so the rider can retry',
    () async {
      final controller = RideSessionController(
        RideApi(
          fixtures.FakeRideApiClient([
            {
              'ride': fixtures.rideJson,
              'activeRoute': fixtures.canonicalRouteJson,
              'members': [fixtures.memberJson],
              'myMemberId': 'member-1',
            },
            {'error': 'server_error'},
            {
              'ride': {...fixtures.rideJson, 'status': 'active'},
            },
          ]),
        ),
      );
      await controller.join('ABCD-1234', 'Leader');
      await controller.startRide();
      expect(controller.state.ride?.id, 'ride-1');
      expect(controller.state.activeRoute?.version, 1);
      expect(controller.state.errorMessage, isNotNull);
      await controller.startRide();
      expect(controller.state.status, RideSessionStatus.activeRide);
    },
  );
}
