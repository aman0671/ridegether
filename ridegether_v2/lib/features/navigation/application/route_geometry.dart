import 'dart:math' as math;

import 'package:ridegether_v2/features/navigation/domain/navigation_location.dart';

const double _earthRadiusM = 6371008.8;

class RouteProjection {
  const RouteProjection({
    required this.progressM,
    required this.distanceFromRouteM,
    required this.nearestSegmentIndex,
  });

  final double progressM;
  final double distanceFromRouteM;
  final int nearestSegmentIndex;
}

RouteProjection projectOntoRoute({
  required NavigationLocation location,
  required List<RoutePoint> polyline,
}) {
  if (!location.isValid) {
    throw ArgumentError.value(location, 'location', 'must be finite and valid');
  }
  if (polyline.length < 2 || polyline.any((point) => !point.isValid)) {
    throw ArgumentError.value(
      polyline,
      'polyline',
      'must contain at least two valid points',
    );
  }

  var cumulativeM = 0.0;
  var bestDistanceM = double.infinity;
  var bestProgressM = 0.0;
  var bestSegment = 0;
  var totalLengthM = 0.0;

  for (var index = 0; index < polyline.length - 1; index++) {
    final start = polyline[index];
    final end = polyline[index + 1];
    final segmentLengthM = distanceBetweenRoutePoints(start, end);
    totalLengthM += segmentLengthM;

    if (segmentLengthM == 0) {
      cumulativeM += segmentLengthM;
      continue;
    }

    final referenceLatitude =
        (start.latitude + end.latitude + location.latitude) / 3;
    final metresPerDegreeLongitude =
        _earthRadiusM * math.pi / 180 * math.cos(_radians(referenceLatitude));
    const metresPerDegreeLatitude = _earthRadiusM * math.pi / 180;

    final segmentX =
        (end.longitude - start.longitude) * metresPerDegreeLongitude;
    final segmentY = (end.latitude - start.latitude) * metresPerDegreeLatitude;
    final pointX =
        (location.longitude - start.longitude) * metresPerDegreeLongitude;
    final pointY =
        (location.latitude - start.latitude) * metresPerDegreeLatitude;
    final denominator = segmentX * segmentX + segmentY * segmentY;
    final fraction = denominator == 0
        ? 0.0
        : ((pointX * segmentX + pointY * segmentY) / denominator).clamp(
            0.0,
            1.0,
          );

    final nearest = RoutePoint(
      latitude: start.latitude + (end.latitude - start.latitude) * fraction,
      longitude: start.longitude + (end.longitude - start.longitude) * fraction,
    );
    final distanceM = distanceBetweenRoutePoints(
      RoutePoint(latitude: location.latitude, longitude: location.longitude),
      nearest,
    );

    if (distanceM < bestDistanceM) {
      bestDistanceM = distanceM;
      bestProgressM = cumulativeM + segmentLengthM * fraction;
      bestSegment = index;
    }
    cumulativeM += segmentLengthM;
  }

  if (!bestDistanceM.isFinite ||
      !bestProgressM.isFinite ||
      !totalLengthM.isFinite) {
    throw StateError('Route projection did not produce finite values.');
  }

  return RouteProjection(
    progressM: bestProgressM.clamp(0.0, totalLengthM),
    distanceFromRouteM: bestDistanceM,
    nearestSegmentIndex: bestSegment,
  );
}

double distanceBetweenRoutePoints(RoutePoint a, RoutePoint b) {
  final latitudeDelta = _radians(b.latitude - a.latitude);
  final longitudeDelta = _radians(b.longitude - a.longitude);
  final latitudeA = _radians(a.latitude);
  final latitudeB = _radians(b.latitude);
  final haversine =
      math.pow(math.sin(latitudeDelta / 2), 2) +
      math.cos(latitudeA) *
          math.cos(latitudeB) *
          math.pow(math.sin(longitudeDelta / 2), 2);
  return 2 * _earthRadiusM * math.asin(math.sqrt(haversine.clamp(0.0, 1.0)));
}

List<RoutePoint> decodeEncodedPolyline(String encoded) {
  if (encoded.isEmpty) {
    throw ArgumentError.value(encoded, 'encoded', 'must not be empty');
  }

  final points = <RoutePoint>[];
  var latitude = 0;
  var longitude = 0;
  var index = 0;

  int decodeValue() {
    var result = 0;
    var shift = 0;
    while (true) {
      if (index >= encoded.length) {
        throw const FormatException('Truncated encoded polyline.');
      }
      final value = encoded.codeUnitAt(index++) - 63;
      if (value < 0 || value > 63) {
        throw const FormatException('Invalid encoded polyline character.');
      }
      result |= (value & 0x1f) << shift;
      if (value < 0x20) {
        break;
      }
      shift += 5;
      if (shift > 30) {
        throw const FormatException('Invalid encoded polyline value.');
      }
    }
    return (result & 1) == 1 ? ~(result >> 1) : result >> 1;
  }

  while (index < encoded.length) {
    latitude += decodeValue();
    longitude += decodeValue();
    points.add(
      RoutePoint(latitude: latitude / 1e5, longitude: longitude / 1e5),
    );
  }

  if (points.length < 2) {
    throw const FormatException(
      'Encoded polyline must contain at least two points.',
    );
  }
  return List<RoutePoint>.unmodifiable(points);
}

RoutePoint pointAtProgress(
  List<RoutePoint> polyline,
  double requestedProgressM,
) {
  if (polyline.length < 2 || polyline.any((point) => !point.isValid)) {
    throw ArgumentError.value(
      polyline,
      'polyline',
      'must contain at least two valid points',
    );
  }

  final targetM = math.max(0, requestedProgressM);
  var cumulativeM = 0.0;
  for (var index = 0; index < polyline.length - 1; index++) {
    final start = polyline[index];
    final end = polyline[index + 1];
    final segmentM = distanceBetweenRoutePoints(start, end);
    if (targetM <= cumulativeM + segmentM && segmentM > 0) {
      final fraction = ((targetM - cumulativeM) / segmentM).clamp(0.0, 1.0);
      return RoutePoint(
        latitude: start.latitude + (end.latitude - start.latitude) * fraction,
        longitude:
            start.longitude + (end.longitude - start.longitude) * fraction,
      );
    }
    cumulativeM += segmentM;
  }
  return polyline.last;
}

double _radians(double degrees) => degrees * math.pi / 180;
