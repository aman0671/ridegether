import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/navigation/application/rejoin_planner.dart';
import 'package:ridegether_v2/features/navigation/application/route_geometry.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_location.dart';

void main() {
  const route = <RoutePoint>[
    RoutePoint(latitude: 0, longitude: 0),
    RoutePoint(latitude: 0, longitude: 0.02),
  ];

  test('chooses a point roughly 500 metres forward of current progress', () {
    final point = chooseForwardRejoinPoint(
      lastGoodProjection: const RouteProjection(
        progressM: 100,
        distanceFromRouteM: 0,
        nearestSegmentIndex: 0,
      ),
      currentLocation: const NavigationLocation(
        latitude: 0.001,
        longitude: 0.005,
      ),
      canonicalPolyline: route,
    );

    expect(point.latitude, closeTo(0, 0.00001));
    expect(point.longitude, closeTo(0.0095, 0.0002));
  });

  test('never selects a point behind the last good progress', () {
    final point = chooseForwardRejoinPoint(
      lastGoodProjection: const RouteProjection(
        progressM: 900,
        distanceFromRouteM: 0,
        nearestSegmentIndex: 0,
      ),
      currentLocation: const NavigationLocation(
        latitude: 0.001,
        longitude: 0.001,
      ),
      canonicalPolyline: route,
      minimumForwardM: 250,
      targetForwardM: 500,
    );
    final projection = projectOntoRoute(
      location: NavigationLocation(
        latitude: point.latitude,
        longitude: point.longitude,
      ),
      polyline: route,
    );

    expect(projection.progressM, greaterThanOrEqualTo(1399));
  });

  test('clamps the rejoin point to the destination near route end', () {
    final point = chooseForwardRejoinPoint(
      lastGoodProjection: const RouteProjection(
        progressM: 2100,
        distanceFromRouteM: 0,
        nearestSegmentIndex: 0,
      ),
      currentLocation: const NavigationLocation(
        latitude: 0.001,
        longitude: 0.019,
      ),
      canonicalPolyline: route,
    );

    expect(point, route.last);
  });
}
