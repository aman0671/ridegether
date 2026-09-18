import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/app.dart';
import 'package:ridegether_v2/core/navigation/app_router.dart';
import 'package:ridegether_v2/features/navigation/application/current_location_provider.dart';
import 'package:ridegether_v2/features/rides/application/ride_session_controller.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';
import 'package:ridegether_v2/features/rides/presentation/create_ride_screen.dart';

import 'ride_session_controller_test.dart' as f;

import 'package:ridegether_v2/features/rides/presentation/route_choice_screen.dart';

class FakeCurrentLocationProvider implements CurrentLocationProvider {
  var calls = 0;

  @override
  Future<DeviceLocation> getCurrentLocation() async {
    calls++;
    return const DeviceLocation(latitude: 28.6139, longitude: 77.2090);
  }
}

class SearchFailureClient implements RideApiClient {
  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async => {
    'error': 'server_error',
  };
}

class ChangingStateClient implements RideApiClient {
  bool started = false;
  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async => {
    'ride': {...f.rideJson, 'status': started ? 'active' : 'waiting'},
    'activeRoute': null,
    'members': [f.memberJson],
    'myMemberId': 'member-2',
  };
}

void main() {
  testWidgets('current location fills the origin field', (tester) async {
    final api = RideApi(SearchFailureClient());
    final locationProvider = FakeCurrentLocationProvider();
    await tester.pumpWidget(
      MaterialApp(
        home: CreateRideScreen(
          rideApi: api,
          sessionController: RideSessionController(api),
          currentLocationProvider: locationProvider,
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('useCurrentLocationButton')));
    await tester.pumpAndSettle();

    expect(locationProvider.calls, 1);
    expect(find.text('Current location'), findsOneWidget);
  });
  testWidgets('place search failures are visible and recoverable', (
    tester,
  ) async {
    final api = RideApi(SearchFailureClient());
    await tester.pumpWidget(
      MaterialApp(
        home: CreateRideScreen(
          rideApi: api,
          sessionController: RideSessionController(api),
        ),
      ),
    );
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('createOriginField')),
        matching: find.byType(TextField),
      ),
      'Delhi',
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(
      find.text('Something went wrong. Please try again.'),
      findsOneWidget,
    );
  });
  testWidgets('waiting rider follows a start made on another phone', (
    tester,
  ) async {
    final client = ChangingStateClient();
    final appRouter = AppRouter(RideApi(client));
    await appRouter.sessionController.join('ABCD-1234', 'Rider');
    appRouter.router.go('/ride/ride-1/waiting');
    await tester.pumpWidget(RideGetherApp(router: appRouter.router));
    await tester.pumpAndSettle();
    expect(find.text('Waiting Room'), findsOneWidget);
    client.started = true;
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Waiting Room'), findsNothing);
    expect(
      appRouter.router.routeInformationProvider.value.uri.path,
      '/ride/ride-1/live',
    );
    await tester.pumpWidget(const SizedBox());
    appRouter.router.dispose();
    appRouter.sessionController.dispose();
  });
  testWidgets(
    'route loading failures offer a retry instead of an endless spinner',
    (tester) async {
      final api = RideApi(
        f.FakeRideApiClient([
          {
            'ride': f.rideJson,
            'activeRoute': null,
            'members': [f.memberJson],
            'myMemberId': 'member-1',
          },
          {'error': 'server_error'},
          {'candidates': []},
        ]),
      );
      final controller = RideSessionController(api);
      await controller.join('ABCD-1234', 'Leader');
      await tester.pumpWidget(
        MaterialApp(
          home: RouteChoiceScreen(rideApi: api, sessionController: controller),
        ),
      );
      await tester.pump();
      expect(
        find.text('Something went wrong. Please try again.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('No routes found.'), findsOneWidget);
    },
  );
}
