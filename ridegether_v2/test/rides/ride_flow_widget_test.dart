import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/app.dart';
import 'package:ridegether_v2/core/navigation/app_router.dart';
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
      expect(
        find.byKey(const Key('chooseAnotherRouteButton')),
        findsNothing,
      );
      expect(
        find.text('No route is available for this ride yet.'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
}
