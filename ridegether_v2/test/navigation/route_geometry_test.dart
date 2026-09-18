import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/navigation/application/route_geometry.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_location.dart';

void main() {
  const straightRoute = <RoutePoint>[
    RoutePoint(latitude: 0, longitude: 0),
    RoutePoint(latitude: 0, longitude: 0.01),
  ];

  test('projects a point onto a straight route with distance and progress', () {
    final projection = projectOntoRoute(
      location: const NavigationLocation(latitude: 0.001, longitude: 0.005),
      polyline: straightRoute,
    );

    expect(projection.progressM, closeTo(556, 2));
    expect(projection.distanceFromRouteM, closeTo(111.2, 1));
    expect(projection.nearestSegmentIndex, 0);
  });

  test('accumulates progress across a curved polyline', () {
    final projection = projectOntoRoute(
      location: const NavigationLocation(latitude: 0.005, longitude: 0.011),
      polyline: const <RoutePoint>[
        RoutePoint(latitude: 0, longitude: 0),
        RoutePoint(latitude: 0, longitude: 0.01),
        RoutePoint(latitude: 0.01, longitude: 0.01),
      ],
    );

    expect(projection.progressM, closeTo(1668, 3));
    expect(projection.distanceFromRouteM, closeTo(111.2, 1));
    expect(projection.nearestSegmentIndex, 1);
  });

  test('clamps progress at segment boundaries', () {
    final beforeStart = projectOntoRoute(
      location: const NavigationLocation(latitude: 0, longitude: -0.001),
      polyline: straightRoute,
    );
    final afterEnd = projectOntoRoute(
      location: const NavigationLocation(latitude: 0, longitude: 0.011),
      polyline: straightRoute,
    );

    expect(beforeStart.progressM, 0);
    expect(afterEnd.progressM, closeTo(1112, 2));
  });

  test('rejects invalid locations and underspecified polylines', () {
    expect(
      () => projectOntoRoute(
        location: const NavigationLocation(latitude: double.nan, longitude: 0),
        polyline: straightRoute,
      ),
      throwsArgumentError,
    );
    expect(
      () => projectOntoRoute(
        location: const NavigationLocation(latitude: 0, longitude: 0),
        polyline: const <RoutePoint>[RoutePoint(latitude: 0, longitude: 0)],
      ),
      throwsArgumentError,
    );
  });

  test('decodes the canonical encoded polyline format', () {
    final points = decodeEncodedPolyline('_p~iF~ps|U_ulLnnqC_mqNvxq`@');

    expect(points, hasLength(3));
    expect(points.first.latitude, closeTo(38.5, 0.00001));
    expect(points.first.longitude, closeTo(-120.2, 0.00001));
    expect(points.last.latitude, closeTo(43.252, 0.00001));
    expect(points.last.longitude, closeTo(-126.453, 0.00001));
  });
}
