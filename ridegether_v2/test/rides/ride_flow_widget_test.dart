import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/app.dart';
import 'package:ridegether_v2/core/navigation/app_router.dart';
import 'package:ridegether_v2/features/android_auto/application/car_prepared_operation_controller.dart';
import 'package:ridegether_v2/features/android_auto/data/car_prepared_operation_store.dart';
import 'package:ridegether_v2/features/android_auto/domain/car_prepared_operation.dart';
import 'package:ridegether_v2/features/rides/application/ride_session_controller.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';
import 'package:ridegether_v2/features/rides/presentation/car_create_route_screen.dart';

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

Future<void> _joinAs(WidgetTester tester, {required String status}) async {
  final client = FakeRideApiClient({
    'ride': rideJson(status),
    'activeRoute': null,
    'members': [memberJson],
    'myMemberId': 'member-1',
  });
  final router = AppRouter(RideApi(client)).router;
  await tester.pumpWidget(RideGetherApp(router: router));

  await tester.tap(find.text('Join Ride'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('joinCodeField')), 'ABCD-1234');
  await tester.enterText(
    find.byKey(const Key('joinDisplayNameField')),
    'Rider One',
  );
  await tester.tap(find.text('Join'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Android Auto Create preparation requires explicit handoff and creates no ride',
    (tester) async {
      final client = _QueueRideApiClient([
        {
          'candidates': [
            {
              'routeToken': 'route-1',
              'encodedPolyline': 'encoded-1',
              'distanceM': 8200,
              'durationS': 720,
            },
          ],
        },
        {
          'candidates': [
            {
              'routeToken': 'route-1',
              'encodedPolyline': 'encoded-1',
              'distanceM': 8200,
              'durationS': 720,
            },
          ],
        },
      ]);
      final api = RideApi(client);
      final session = RideSessionController(api);
      final prepared = CarPreparedOperationController(
        rideApi: api,
        sessionController: session,
        store: MemoryCarPreparedOperationStore(),
        currentUserId: () => 'user-1',
        newId: () => 'handoff-1',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: CarCreateRouteScreen(
            rideApi: api,
            preparedOperationController: prepared,
            draft: const CarCreateDraft(
              draftId: 'draft-1',
              revision: 1,
              displayName: 'Leader',
              originPlaceId: 'origin-place',
              originName: 'Origin',
              originLat: 1,
              originLng: 2,
              destinationPlaceId: 'destination-place',
              destinationName: 'Destination',
              destinationLat: 3,
              destinationLng: 4,
              travelMode: 'TWO_WHEELER',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('12 min'), findsOneWidget);
      expect(prepared.record, isNull);
      await tester.tap(find.text('Continue on Android Auto'));
      await tester.pumpAndSettle();

      expect(prepared.record!.handoff!.state, CarHandoffState.carReady);
      expect(
        client.bodies.where((body) => body['action'] == 'create'),
        isEmpty,
      );
      expect(
        client.bodies.where((body) => body['action'] == 'route_preview'),
        hasLength(2),
      );
    },
  );

  testWidgets('Home shows Create Ride and Join Ride', (tester) async {
    final router = AppRouter(RideApi(FakeRideApiClient({}))).router;
    await tester.pumpWidget(RideGetherApp(router: router));

    expect(find.text('Create Ride'), findsOneWidget);
    expect(find.text('Join Ride'), findsOneWidget);
  });

  testWidgets('joining a waiting ride shows the waiting room', (tester) async {
    await _joinAs(tester, status: 'waiting');

    expect(find.text('Waiting Room'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'a late joiner to an active ride skips the waiting room entirely',
    (tester) async {
      await _joinAs(tester, status: 'active');

      expect(find.text('Waiting Room'), findsNothing);
      expect(find.byKey(const Key('chooseAnotherRouteButton')), findsNothing);
      expect(
        find.text('No route is available for this ride yet.'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
}

final class _QueueRideApiClient implements RideApiClient {
  _QueueRideApiClient(List<Map<String, dynamic>> responses)
    : _responses = List.of(responses);

  final List<Map<String, dynamic>> _responses;
  final List<Map<String, dynamic>> bodies = [];

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    bodies.add(body);
    return _responses.removeAt(0);
  }
}
