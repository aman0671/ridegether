import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_navigation_flutter/google_navigation_flutter.dart';
import 'package:ridegether_v2/features/navigation/application/location_permission_service.dart';
import 'package:ridegether_v2/features/navigation/application/navigation_service.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_location.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_status.dart';
import 'package:ridegether_v2/features/navigation/presentation/live_navigation_screen.dart';
import 'package:ridegether_v2/features/rides/domain/canonical_route.dart';
import 'package:ridegether_v2/features/rides/application/ride_session_controller.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';
import 'package:ridegether_v2/features/group_riding/application/live_state_publisher.dart';
import 'package:ridegether_v2/features/group_riding/application/group_ride_controller.dart';
import 'package:ridegether_v2/features/group_riding/data/realtime_ride_channel.dart';
import 'package:ridegether_v2/features/group_riding/domain/live_rider_state.dart';
import 'package:ridegether_v2/features/group_riding/presentation/google_group_overlay_controller.dart';

import '../rides/ride_session_controller_test.dart' as ride_fixtures;

class _GrantedPermissions implements LocationPermissionAdapter {
  @override
  Future<LocationPermissionState> requestForeground() async =>
      LocationPermissionState.granted;

  @override
  Future<LocationPermissionState> requestBackground() async =>
      LocationPermissionState.granted;
}

class _TermsRequiredNavigationService implements NavigationService {
  final locations = StreamController<NavigationLocation>.broadcast();
  final statuses = StreamController<NavigationStatus>.broadcast();

  @override
  Stream<NavigationLocation> get snappedLocations => locations.stream;

  @override
  Stream<NavigationStatus> get status => statuses.stream;

  @override
  Future<void> initialize() async {
    throw const NavigationException(
      NavigationErrorCode.termsNotAccepted,
      'Review and accept the navigation terms to continue.',
    );
  }

  @override
  Future<void> loadCanonicalRoute(CanonicalRoute route) async {}

  @override
  Future<void> loadRejoinRoute({
    required RoutePoint rejoinPoint,
    required CanonicalRoute canonicalRoute,
  }) async {}

  @override
  Future<void> startGuidance() async {}

  @override
  Future<void> stopGuidance() async {}

  @override
  Future<void> dispose() async {
    await locations.close();
    await statuses.close();
  }
}

class _DiagnosticNavigationService extends _TermsRequiredNavigationService {
  @override
  Future<void> initialize() async {
    throw const NavigationException(
      NavigationErrorCode.initializationFailed,
      'Navigation SDK initialization failed. Raw diagnostics are shown below.',
      diagnostics: NavigationDiagnostics(
        stage: 'NAVIGATION_SESSION_INITIALIZATION',
        sdkStatus: 'NETWORK_ERROR',
        exceptionType: 'PlatformException',
        exceptionMessage: 'PlatformException(networkError, offline)',
        packageName: 'app.ridegether.mobile',
        fineLocationGranted: true,
        coarseLocationGranted: true,
        backgroundLocationGranted: false,
        termsCheckCompleted: true,
        termsAcceptedBeforePrompt: true,
        termsDialogCompleted: false,
        termsDialogResult: null,
        termsAcceptedAfterPrompt: true,
        sessionInitializationCompleted: false,
      ),
    );
  }
}

class _ControllableChannel implements RealtimeRideChannel {
  final statesController = StreamController<LiveRiderState>.broadcast();
  final connectionController =
      StreamController<RideChannelConnectionState>.broadcast();
  final events = <String>[];

  @override
  Stream<LiveRiderState> get states => statesController.stream;

  @override
  Stream<RideChannelConnectionState> get connectionStates =>
      connectionController.stream;

  @override
  Future<void> connect() async => events.add('channel.connect');

  void emit(RideChannelConnectionState state) {
    events.add('channel.$state');
    connectionController.add(state);
  }

  @override
  Future<void> send(LiveRiderState state) async => events.add('channel.send');

  @override
  Future<void> dispose() async {
    events.add('channel.dispose');
    await statesController.close();
    await connectionController.close();
  }
}

class _NoopSnapshots implements LiveStateSnapshotPublisher {
  @override
  Future<void> publishLocation(String rideId, LiveRiderState state) async {}
}

class _ActiveNavigationService implements NavigationService {
  final locations = StreamController<NavigationLocation>.broadcast();
  final statuses = StreamController<NavigationStatus>.broadcast();

  @override
  Stream<NavigationLocation> get snappedLocations => locations.stream;

  @override
  Stream<NavigationStatus> get status => statuses.stream;

  @override
  Future<void> initialize() async {
    scheduleMicrotask(() => emitLocation());
  }

  void emitLocation() => locations.add(
    NavigationLocation(
      latitude: 12.97,
      longitude: 77.59,
      recordedAt: DateTime.utc(2026, 9, 18),
    ),
  );

  @override
  Future<void> loadCanonicalRoute(CanonicalRoute route) async {}

  @override
  Future<void> loadRejoinRoute({
    required RoutePoint rejoinPoint,
    required CanonicalRoute canonicalRoute,
  }) async {}

  @override
  Future<void> startGuidance() async {}

  @override
  Future<void> stopGuidance() async {}

  @override
  Future<void> dispose() async {
    await locations.close();
    await statuses.close();
  }
}

const _route = CanonicalRoute(
  version: 1,
  routeToken: 'route-token',
  encodedPolyline: '???_pR',
  distanceM: 1112,
  durationS: 120,
  originLat: 0,
  originLng: 0,
  destinationLat: 0,
  destinationLng: 0.01,
);

void main() {
  testWidgets(
    'active startup waits for subscribed before refreshing and publishing',
    (tester) async {
      final client = ride_fixtures.FakeRideApiClient([
        {
          'ride': {...ride_fixtures.rideJson, 'status': 'active'},
          'activeRoute': ride_fixtures.canonicalRouteJson,
          'members': [ride_fixtures.memberJson],
          'locations': const [],
          'myMemberId': 'member-1',
        },
        {
          'ride': {...ride_fixtures.rideJson, 'status': 'active'},
          'activeRoute': ride_fixtures.canonicalRouteJson,
          'members': [ride_fixtures.memberJson],
          'locations': const [],
          'myMemberId': 'member-1',
        },
        {
          'ride': {...ride_fixtures.rideJson, 'status': 'active'},
          'activeRoute': ride_fixtures.canonicalRouteJson,
          'members': [ride_fixtures.memberJson],
          'locations': const [],
          'myMemberId': 'member-1',
        },
      ]);
      final api = RideApi(client);
      final session = RideSessionController(api);
      await session.join('ABCD-1234', 'Leader');
      final channel = _ControllableChannel();
      final navigation = _ActiveNavigationService();
      var overlayCalls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: LiveNavigationScreen(
            route: _route,
            sessionController: session,
            rideApi: api,
            channelFactory: ({required rideId, required memberId}) => channel,
            navigationService: navigation,
            permissionService: LocationPermissionService(_GrantedPermissions()),
            publisherFactory:
                ({
                  required rideId,
                  required memberId,
                  required channel,
                  required snapshots,
                }) => LiveStatePublisher(
                  rideId: rideId,
                  memberId: memberId,
                  channel: channel,
                  snapshots: _NoopSnapshots(),
                  timerFactory: (duration, callback) {
                    return Timer.periodic(
                      const Duration(milliseconds: 1),
                      callback,
                    );
                  },
                ),
            groupControllerFactory:
                ({
                  required myMemberId,
                  required members,
                  required snapshots,
                  required remoteStates,
                  required connectionStates,
                }) => GroupRideController(
                  myMemberId: myMemberId,
                  members: members,
                  snapshots: snapshots,
                  remoteStates: remoteStates,
                  connectionStates: connectionStates,
                  timerFactory: (duration, callback) {
                    late final Timer timer;
                    timer = Timer.periodic(Duration.zero, (tick) {
                      timer.cancel();
                      callback(tick);
                    });
                    return timer;
                  },
                ),
            navigationHostBuilder: (mapId, onViewCreated) {
              onViewCreated(GoogleNavigationViewController(1));
              return const SizedBox();
            },
            overlayFactory:
                ({required map, required render, required myMemberId}) {
                  overlayCalls++;
                  return GoogleGroupOverlayController(
                    map: map,
                    render: render,
                    myMemberId: myMemberId,
                  );
                },
          ),
        ),
      );
      await tester.pump();
      expect(channel.events, isNot(contains('channel.send')));
      expect(client.bodies.where((body) => body['action'] == 'state'), isEmpty);

      channel.emit(RideChannelConnectionState.subscribed);
      await tester.pump();
      await tester.pump();
      navigation.emitLocation();
      await tester.pump(const Duration(milliseconds: 10));
      expect(channel.events, contains('channel.send'));
      expect(overlayCalls, 1);
      expect(
        client.bodies.where((body) => body['action'] == 'state'),
        isNotEmpty,
      );
      expect(
        client.bodies.where((body) => body['action'] == 'state').length,
        1,
      );
      channel.emit(RideChannelConnectionState.subscribed);
      await tester.pump();
      await tester.pump();
      expect(
        client.bodies.where((body) => body['action'] == 'state').length,
        2,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await tester.pump();
      await tester.pump();
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
    },
  );

  testWidgets('waiting rides do not start live sharing', (tester) async {
    final session = RideSessionController(
      RideApi(
        ride_fixtures.FakeRideApiClient([
          {
            'ride': ride_fixtures.rideJson,
            'activeRoute': ride_fixtures.canonicalRouteJson,
            'members': [ride_fixtures.memberJson],
            'locations': const [],
            'myMemberId': 'member-1',
          },
        ]),
      ),
    );
    await session.join('ABCD-1234', 'Leader');
    expect(session.state.status, RideSessionStatus.waitingRoom);
    expect(session.state.ride, isNotNull);
    var channelCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: LiveNavigationScreen(
          route: _route,
          sessionController: session,
          navigationService: _TermsRequiredNavigationService(),
          permissionService: LocationPermissionService(_GrantedPermissions()),
          channelFactory: ({required rideId, required memberId}) {
            channelCalls++;
            throw StateError('waiting rides must not connect');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Review navigation terms'), findsOneWidget);
    expect(channelCalls, 0);
  });

  testWidgets('terms failure offers a clear action to reopen the dialog', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LiveNavigationScreen(
          route: _route,
          navigationService: _TermsRequiredNavigationService(),
          permissionService: LocationPermissionService(_GrantedPermissions()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('Review and accept the navigation terms to continue.'),
      findsOneWidget,
    );
    expect(find.text('Review navigation terms'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('raw initialization diagnostics remain visible with retry', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LiveNavigationScreen(
          route: _route,
          navigationService: _DiagnosticNavigationService(),
          permissionService: LocationPermissionService(_GrantedPermissions()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Navigation diagnostics'), findsOneWidget);
    expect(find.textContaining('SDK status: NETWORK_ERROR'), findsOneWidget);
    expect(
      find.textContaining('Package detected: app.ridegether.mobile'),
      findsOneWidget,
    );
    expect(find.textContaining('Fine location granted: true'), findsOneWidget);
    expect(find.textContaining('Terms check completed: true'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });
}
