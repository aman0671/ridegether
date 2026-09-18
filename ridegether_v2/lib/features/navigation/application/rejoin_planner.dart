import 'dart:math' as math;

import 'package:ridegether_v2/features/navigation/application/route_geometry.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_location.dart';

RoutePoint chooseForwardRejoinPoint({
  required RouteProjection lastGoodProjection,
  required NavigationLocation currentLocation,
  required List<RoutePoint> canonicalPolyline,
  double minimumForwardM = 250,
  double targetForwardM = 500,
}) {
  if (minimumForwardM < 0 || targetForwardM < minimumForwardM) {
    throw ArgumentError(
      'targetForwardM must be at least minimumForwardM and both must be non-negative.',
    );
  }

  final currentProjection = projectOntoRoute(
    location: currentLocation,
    polyline: canonicalPolyline,
  );
  final baseProgressM = math.max(
    lastGoodProjection.progressM,
    currentProjection.progressM,
  );
  return pointAtProgress(
    canonicalPolyline,
    baseProgressM + math.max(minimumForwardM, targetForwardM),
  );
}
