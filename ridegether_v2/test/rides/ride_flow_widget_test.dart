import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/app.dart';
import 'package:ridegether_v2/core/navigation/app_router.dart';
import 'package:ridegether_v2/features/android_auto/application/car_prepared_operation_controller.dart';
import 'package:ridegether_v2/features/android_auto/application/car_phone_setup_gate.dart';
import 'package:ridegether_v2/features/navigation/application/current_location_provider.dart';
import 'package:ridegether_v2/features/rides/domain/canonical_route.dart';
import 'package:ridegether_v2/features/rides/presentation/route_waypoint_picker_sheet.dart';
import 'package:ridegether_v2/features/android_auto/data/car_prepared_operation_store.dart';
import 'package:ridegether_v2/features/android_auto/domain/car_prepared_operation.dart';
import 'package:ridegether_v2/features/rides/application/ride_session_controller.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';
import 'package:ridegether_v2/features/rides/presentation/car_create_route_screen.dart';
import 'package:ridegether_v2/features/rides/presentation/join_ride_screen.dart';
import 'package:ridegether_v2/features/rides/presentation/route_proposal_sheet.dart';
import 'package:ridegether_v2/features/rides/domain/ride_join_link.dart';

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
  testWidgets('a new link replaces the current Join code and stale preview', (
    tester,
  ) async {
    final client = _PendingPreviewClient();
    final api = RideApi(client);
    final session = RideSessionController(api);
    Widget screen(String code) => MaterialApp(
      home: JoinRideScreen(
        rideApi: api,
        sessionController: session,
        initialCode: code,
      ),
    );

    await tester.pumpWidget(screen('ABCD-1234'));
    await tester.pumpWidget(screen('WXYZ-5678'));
    expect(client.bodies.map((body) => body['code']), [
      'ABCD-1234',
      'WXYZ-5678',
    ]);
    client.second.complete({
      'ride': {...rideJson('waiting'), 'originName': 'Second'},
    });
    await tester.pumpAndSettle();
    client.first.complete({
      'ride': {...rideJson('waiting'), 'originName': 'First'},
    });
    await tester.pumpAndSettle();
    final code = tester.widget<TextField>(
      find.byKey(const Key('joinCodeField')),
    );
    expect(code.controller?.text, 'WXYZ-5678');
    expect(find.textContaining('Second to Destination'), findsOneWidget);
    expect(find.textContaining('First to Destination'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });

  testWidgets(
    'phone requester cancels and leader rejects without replacing the route',
    (tester) async {
      for (final leader in [false, true]) {
        final proposal = <String, dynamic>{
          'proposalId': '80000000-0000-4000-8000-000000000005',
          'rideId': 'ride-1',
          'proposerMemberId': 'member-1',
          'proposerName': 'Rider',
          'baseRouteVersion': 1,
          'kind': 'destination',
          'place': {
            'placeId': 'requested',
            'name': 'Requested place',
            'lat': 2.0,
            'lng': 2.0,
          },
          'status': 'pending',
          'createdAt': '2026-12-06T00:00:00Z',
          'expiresAt': '2100-12-06T00:00:00Z',
          'appliedRouteVersion': null,
        };
        Map<String, dynamic> state(String status) => {
          'ride': {
            ...rideJson('active'),
            'routeProposals': [
              {...proposal, 'status': status},
            ],
          },
          'activeRoute': {
            'version': 1,
            'routeToken': 'original',
            'encodedPolyline': '??',
            'distanceM': 1000,
            'durationS': 600,
            'originLat': 0.0,
            'originLng': 0.0,
            'destinationLat': 1.0,
            'destinationLng': 1.0,
            'travelMode': 'DRIVE',
          },
          'members': [
            {...memberJson, 'role': leader ? 'leader' : 'rider'},
          ],
          'myMemberId': 'member-1',
        };
        final resolved = leader ? 'rejected' : 'cancelled';
        final client = _QueueRideApiClient([
          state('pending'),
          {
            'proposal': {...proposal, 'status': resolved},
          },
          state(resolved),
        ]);
        final api = RideApi(client);
        final session = RideSessionController(api);
        await session.join('ABCD1234', 'Rider');
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: RouteProposalSheet(
                rideApi: api,
                sessionController: session,
              ),
            ),
          ),
        );
        expect(find.text('Requested place'), findsOneWidget);
        if (!leader) expect(find.byTooltip('Review request'), findsNothing);
        await tester.tap(
          find.byTooltip(leader ? 'Reject request' : 'Cancel request'),
        );
        await tester.pumpAndSettle();
        expect(session.state.activeRoute?.version, 1);
        expect(client.bodies[1]['action'], 'resolve_route_proposal');
        expect(client.bodies[1]['resolution'], leader ? 'reject' : 'cancel');
        await tester.pumpWidget(const SizedBox());
        session.dispose();
      }
    },
  );

  testWidgets(
    'QR-derived phone Join previews and hands off safely to Android Auto',
    (tester) async {
      final client = _QueueRideApiClient([
        {'ride': rideJson('waiting')},
        {'ride': rideJson('waiting')},
      ]);
      final api = RideApi(client);
      final session = RideSessionController(api);
      final prepared = CarPreparedOperationController(
        rideApi: api,
        sessionController: session,
        store: MemoryCarPreparedOperationStore(),
        currentUserId: () => 'user-1',
        newId: () => 'qr-handoff',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: JoinRideScreen(
            rideApi: api,
            sessionController: session,
            preparedOperationController: prepared,
            initialCode: RideJoinLink.codeFromScannedValue(
              RideJoinLink.shareUrl('ABCD1234'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('joinDisplayNameField')),
        'QR Rider',
      );
      await tester.pumpAndSettle();
      final prepare = find.byKey(const Key('prepareJoinForAndroidAutoButton'));
      await tester.ensureVisible(prepare);
      await tester.tap(prepare);
      await tester.pumpAndSettle();
      final handoff = find.text('Continue on Android Auto');
      await tester.ensureVisible(handoff);
      await tester.tap(handoff);
      await tester.pumpAndSettle();
      expect(prepared.record?.handoff?.state, CarHandoffState.carReady);
      expect(prepared.record?.draft?.payload['code'], 'ABCD-1234');
      expect(client.bodies.map((body) => body['action']), [
        'preview',
        'preview',
      ]);
      await tester.pumpWidget(const SizedBox());
      prepared.dispose();
      session.dispose();
    },
  );

  testWidgets(
    'phone along-route picker returns a stop without changing the route',
    (tester) async {
      final client = _QueueRideApiClient([
        {
          'baseRouteVersion': 3,
          'places': [
            {'placeId': 'fuel-stop', 'name': 'Fuel stop', 'lat': 12, 'lng': 77},
          ],
        },
      ]);
      RouteWaypoint? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  selected = await showModalBottomSheet<RouteWaypoint>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => RouteWaypointPickerSheet(
                      rideApi: RideApi(client),
                      rideId: 'ride-1',
                      routeVersion: 3,
                      currentLocationProvider: _StopLocationProvider(),
                      phoneSetupGate: _StopReadinessGate(),
                    ),
                  );
                },
                child: const Text('Add stop'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Add stop'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'fuel');
      await tester.tap(find.byTooltip('Search places'));
      await tester.pumpAndSettle();
      expect(find.text('Search along route'), findsOneWidget);
      expect(find.text('Fuel stop'), findsOneWidget);
      await tester.tap(find.text('Fuel stop'));
      await tester.pumpAndSettle();
      expect(selected, isNull);
      await tester.tap(find.byKey(const Key('stopCategoryField')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fuel').last);
      await tester.pumpAndSettle();
      tester
          .widget<Slider>(find.byKey(const Key('stopDwellSlider')))
          .onChanged!(5);
      await tester.enterText(
        find.byKey(const Key('stopNotesField')),
        'Meet at pump 2',
      );
      final save = find.byKey(const Key('saveStopPlanButton'));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(selected?.placeId, 'fuel-stop');
      expect(selected?.stopType, RouteStopType.alongRouteStop);
      expect(selected?.category, RouteStopCategory.fuel);
      expect(selected?.dwellS, 300);
      expect(selected?.notes, 'Meet at pump 2');
      expect(client.bodies.map((body) => body['action']), [
        'along_route_search',
      ]);
    },
  );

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

final class _StopLocationProvider implements CurrentLocationProvider {
  @override
  Future<DeviceLocation> getCurrentLocation() async =>
      const DeviceLocation(latitude: 12, longitude: 77);
}

final class _StopReadinessGate implements CarPhoneSetupReadinessGate {
  @override
  Future<CarPhoneSetupReadiness> readinessFor(
    CarPhoneSetupOperation operation, {
    bool usesCurrentLocation = false,
  }) async => const CarPhoneSetupReadiness.allowed();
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

final class _PendingPreviewClient implements RideApiClient {
  final first = Completer<Map<String, dynamic>>();
  final second = Completer<Map<String, dynamic>>();
  final List<Map<String, dynamic>> bodies = [];

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) {
    bodies.add(body);
    return bodies.length == 1 ? first.future : second.future;
  }
}
