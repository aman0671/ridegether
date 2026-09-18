import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/navigation/application/location_permission_service.dart';
import 'package:ridegether_v2/features/navigation/application/navigation_service.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_location.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_status.dart';
import 'package:ridegether_v2/features/navigation/presentation/live_navigation_screen.dart';
import 'package:ridegether_v2/features/rides/domain/canonical_route.dart';
import 'package:ridegether_v2/features/rides/application/ride_session_controller.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';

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
