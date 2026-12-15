import 'package:flutter_test/flutter_test.dart';
import 'package:google_navigation_flutter/google_navigation_flutter.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_location.dart';
import 'package:ridegether_v2/features/navigation/infrastructure/google_navigation_service.dart';
import 'package:ridegether_v2/features/rides/domain/canonical_route.dart';

void main() {
  test('only an unambiguous final waypoint is a final arrival', () {
    const route = CanonicalRoute(
      version: 1,
      routeToken: 'route',
      encodedPolyline: 'polyline',
      distanceM: 1000,
      durationS: 100,
      originLat: 1,
      originLng: 2,
      destinationLat: 3,
      destinationLng: 4,
      waypoints: [RouteWaypoint(placeId: 'stop', name: 'Stop', lat: 2, lng: 3)],
    );
    NavigationWaypoint waypoint(double latitude, double longitude) =>
        NavigationWaypoint.withLatLngTarget(
          title: 'Destination',
          target: LatLng(latitude: latitude, longitude: longitude),
        );

    expect(isGoogleFinalDestinationArrival(waypoint(2, 3), route), isFalse);
    expect(isGoogleFinalDestinationArrival(waypoint(3, 4), route), isTrue);
    expect(isGoogleFinalDestinationArrival(waypoint(3, 4), null), isFalse);
    expect(
      isGoogleFinalDestinationArrival(
        NavigationWaypoint.withPlaceID(title: 'Unknown', placeID: 'unknown'),
        route,
      ),
      isFalse,
    );
    const ambiguous = CanonicalRoute(
      version: 2,
      routeToken: 'route',
      encodedPolyline: 'polyline',
      distanceM: 1000,
      durationS: 100,
      originLat: 1,
      originLng: 2,
      destinationLat: 3,
      destinationLng: 4,
      waypoints: [RouteWaypoint(placeId: 'stop', name: 'Stop', lat: 3, lng: 4)],
    );
    expect(isGoogleFinalDestinationArrival(waypoint(3, 4), ambiguous), isFalse);
  });

  test('maps intermediate arrivals only to unique ordered stop indices', () {
    const route = CanonicalRoute(
      version: 3,
      routeToken: 'route',
      encodedPolyline: 'polyline',
      distanceM: 1000,
      durationS: 100,
      originLat: 1,
      originLng: 2,
      destinationLat: 5,
      destinationLng: 6,
      waypoints: [
        RouteWaypoint(placeId: 'one', name: 'One', lat: 2, lng: 3),
        RouteWaypoint(placeId: 'two', name: 'Two', lat: 4, lng: 5),
      ],
    );
    NavigationWaypoint waypoint(double latitude, double longitude) =>
        NavigationWaypoint.withLatLngTarget(
          title: 'Stop',
          target: LatLng(latitude: latitude, longitude: longitude),
        );

    expect(googleIntermediateWaypointArrivalIndex(waypoint(2, 3), route), 0);
    expect(googleIntermediateWaypointArrivalIndex(waypoint(4, 5), route), 1);
    expect(
      googleIntermediateWaypointArrivalIndex(waypoint(5, 6), route),
      isNull,
    );
    expect(
      googleIntermediateWaypointArrivalIndex(waypoint(2, 3), null),
      isNull,
    );
  });

  test('maps RideGether travel modes to Google Navigation modes', () {
    expect(
      googleNavigationTravelModeFor('TWO_WHEELER'),
      NavigationTravelMode.twoWheeler,
    );
    expect(
      googleNavigationTravelModeFor('DRIVE'),
      NavigationTravelMode.driving,
    );
  });

  test('reports route failure categories without blaming every failure on internet', () {
    expect(googleRouteStatusException(NavigationRouteStatus.statusOk), isNull);
    expect(
      googleRouteStatusException(NavigationRouteStatus.networkError)!
          .userMessage,
      contains('connection'),
    );
    expect(
      googleRouteStatusException(NavigationRouteStatus.routeNotFound)!
          .userMessage,
      contains('could not find a route'),
    );
    expect(
      googleRouteStatusException(NavigationRouteStatus.quotaExceeded)!
          .userMessage,
      contains('quota'),
    );
    expect(
      googleRouteStatusException(NavigationRouteStatus.duplicateWaypointsError)!
          .userMessage,
      contains('stops'),
    );
    expect(
      googleRouteStatusException(NavigationRouteStatus.travelModeUnsupported)!
          .userMessage,
      contains('travel mode'),
    );
    expect(
      googleRouteStatusException(NavigationRouteStatus.internalError)!
          .userMessage,
      contains('internalError'),
    );
  });

  test('waits until Android persists navigation terms acceptance', () async {
    var checks = 0;

    final accepted = await waitForAcceptedNavigationTerms(
      check: () async => ++checks == 3,
      retryDelay: Duration.zero,
    );

    expect(accepted, isTrue);
    expect(checks, 3);
  });

  test('stops checking when navigation terms remain unaccepted', () async {
    var checks = 0;

    final accepted = await waitForAcceptedNavigationTerms(
      check: () async {
        checks++;
        return false;
      },
      retryDelay: Duration.zero,
      maxChecks: 4,
    );

    expect(accepted, isFalse);
    expect(checks, 4);
  });

  test('maps Google road-snapped coordinates to a UTC location', () {
    final recordedAt = DateTime(2026, 9, 18, 12, 30);

    final location = googleRoadSnappedNavigationLocation(
      latitude: 12.9716,
      longitude: 77.5946,
      now: () => recordedAt,
    );

    expect(
      location,
      isA<NavigationLocation>()
          .having((value) => value.latitude, 'latitude', 12.9716)
          .having((value) => value.longitude, 'longitude', 77.5946)
          .having((value) => value.accuracyM, 'accuracy', isNull)
          .having((value) => value.headingDeg, 'heading', isNull)
          .having((value) => value.speedMps, 'speed', isNull)
          .having(
            (value) => value.recordedAt,
            'recordedAt',
            recordedAt.toUtc(),
          ),
    );
    expect(location.recordedAt!.isUtc, isTrue);
  });
}
