import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/core/widgets/brand_gradient_button.dart';
import 'package:ridegether_v2/features/android_auto/application/car_prepared_operation_controller.dart';
import 'package:ridegether_v2/features/android_auto/data/car_prepared_operation_store.dart';
import 'package:ridegether_v2/features/android_auto/domain/car_prepared_operation.dart';
import 'package:ridegether_v2/features/rides/application/ride_session_controller.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';
import 'package:ridegether_v2/features/rides/presentation/join_ride_screen.dart';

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
  testWidgets('a stale linked-ride preview cannot enable Join', (tester) async {
    final client = _DeferredPreviewClient();
    final api = RideApi(client);
    final controller = RideSessionController(api);
    await tester.pumpWidget(
      MaterialApp(
        home: JoinRideScreen(
          sessionController: controller,
          rideApi: api,
          initialCode: 'ABCD1234',
        ),
      ),
    );
    await tester.pump();
    await tester.enterText(find.byKey(const Key('joinCodeField')), 'WXYZ5678');
    client.preview.complete({'ride': rideJson('waiting')});
    await tester.pumpAndSettle();

    expect(find.text('Origin to Destination - Waiting to start'), findsNothing);
    expect(
      tester
          .widget<BrandGradientButton>(
            find.widgetWithText(BrandGradientButton, 'Join'),
          )
          .onPressed,
      isNull,
    );
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('an ended linked ride shows an error and cannot be joined', (
    tester,
  ) async {
    final client = _DeferredPreviewClient();
    final api = RideApi(client);
    final controller = RideSessionController(api);
    await tester.pumpWidget(
      MaterialApp(
        home: JoinRideScreen(
          sessionController: controller,
          rideApi: api,
          initialCode: 'ABCD1234',
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const Key('joinDisplayNameField')),
      'Rider',
    );
    client.preview.complete({'ride': rideJson('ended')});
    await tester.pumpAndSettle();

    expect(find.text('This ride has ended.'), findsOneWidget);
    expect(find.text('Origin to Destination - Waiting to start'), findsNothing);
    expect(find.text('Origin to Destination - Ride in progress'), findsNothing);
    final joinButton = find.widgetWithText(BrandGradientButton, 'Join');
    expect(tester.widget<BrandGradientButton>(joinButton).onPressed, isNull);
    await tester.ensureVisible(joinButton);
    await tester.tap(joinButton);
    await tester.pumpAndSettle();
    expect(client.bodies, [
      {'action': 'preview', 'code': 'ABCD-1234'},
    ]);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('editing rider name preserves a valid linked-ride preview', (
    tester,
  ) async {
    final api = RideApi(FakeRideApiClient({'ride': rideJson('waiting')}));
    final controller = RideSessionController(api);
    await tester.pumpWidget(
      MaterialApp(
        home: JoinRideScreen(
          sessionController: controller,
          rideApi: api,
          initialCode: 'ABCD1234',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Origin to Destination - Waiting to start'),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const Key('joinDisplayNameField')),
      'Rider',
    );
    await tester.pump();
    expect(
      find.text('Origin to Destination - Waiting to start'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('editing code during car preparation invalidates the result', (
    tester,
  ) async {
    final client = _DeferredPreviewClient();
    final api = RideApi(client);
    final session = RideSessionController(api);
    final prepared = CarPreparedOperationController(
      rideApi: api,
      sessionController: session,
      store: MemoryCarPreparedOperationStore(),
      currentUserId: () => 'user-1',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: JoinRideScreen(
          sessionController: session,
          rideApi: api,
          preparedOperationController: prepared,
        ),
      ),
    );
    await tester.enterText(find.byKey(const Key('joinCodeField')), 'ABCD1234');
    await tester.enterText(
      find.byKey(const Key('joinDisplayNameField')),
      'Rider',
    );
    await tester.pump();
    final prepare = find.byKey(const Key('prepareJoinForAndroidAutoButton'));
    await tester.ensureVisible(prepare);
    await tester.tap(prepare);
    await tester.pump();
    expect(client.bodies.map((body) => body['action']), ['preview']);
    await tester.enterText(find.byKey(const Key('joinCodeField')), 'WXYZ5678');
    client.preview.complete({'ride': rideJson('waiting')});
    await tester.pumpAndSettle();

    expect(
      find.text('Continue on Android Auto', skipOffstage: false),
      findsNothing,
    );
    expect(prepared.record?.handoff, isNull);
    await tester.pumpWidget(const SizedBox());
    prepared.dispose();
    session.dispose();
  });

  testWidgets(
    'Android Auto Join preparation previews then requires explicit handoff',
    (tester) async {
      final client = _RecordingRideApiClient({'ride': rideJson('active')});
      final api = RideApi(client);
      final session = RideSessionController(api);
      final prepared = CarPreparedOperationController(
        rideApi: api,
        sessionController: session,
        store: MemoryCarPreparedOperationStore(),
        currentUserId: () => 'user-1',
        newId: () => 'handoff-join-1',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: JoinRideScreen(
            sessionController: session,
            rideApi: api,
            preparedOperationController: prepared,
          ),
        ),
      );
      await tester.enterText(
        find.byKey(const Key('joinCodeField')),
        'abcd1234',
      );
      await tester.enterText(
        find.byKey(const Key('joinDisplayNameField')),
        'Rider',
      );
      await tester.pump();

      final prepareButton = find.byKey(
        const Key('prepareJoinForAndroidAutoButton'),
      );
      expect(tester.widget<OutlinedButton>(prepareButton).onPressed, isNotNull);
      await tester.ensureVisible(prepareButton);
      await tester.tap(prepareButton);
      await tester.pumpAndSettle();
      expect(client.bodies, [
        {'action': 'preview', 'code': 'ABCD-1234'},
      ]);
      expect(find.text('Ride in progress'), findsOneWidget);
      expect(prepared.record!.handoff, isNull);

      await tester.tap(find.text('Continue on Android Auto'));
      await tester.pumpAndSettle();
      expect(prepared.record!.handoff!.state, CarHandoffState.carReady);
      expect(client.bodies, [
        {'action': 'preview', 'code': 'ABCD-1234'},
      ]);
      expect(client.bodies.where((body) => body['action'] == 'join'), isEmpty);
    },
  );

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

final class _DeferredPreviewClient implements RideApiClient {
  final preview = Completer<Map<String, dynamic>>();
  final List<Map<String, dynamic>> bodies = [];

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) {
    bodies.add(body);
    return preview.future;
  }
}

final class _RecordingRideApiClient implements RideApiClient {
  _RecordingRideApiClient(this.response);

  final Map<String, dynamic> response;
  final List<Map<String, dynamic>> bodies = [];

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    bodies.add(body);
    return response;
  }
}
