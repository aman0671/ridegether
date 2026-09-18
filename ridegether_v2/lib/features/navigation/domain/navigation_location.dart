class NavigationLocation {
  const NavigationLocation({
    required this.latitude,
    required this.longitude,
    this.accuracyM,
    this.headingDeg,
    this.speedMps,
    this.recordedAt,
  });

  final double latitude;
  final double longitude;
  final double? accuracyM;
  final double? headingDeg;
  final double? speedMps;
  final DateTime? recordedAt;

  bool get isValid =>
      latitude.isFinite &&
      longitude.isFinite &&
      latitude >= -90 &&
      latitude <= 90 &&
      longitude >= -180 &&
      longitude <= 180;
}

class RoutePoint {
  const RoutePoint({required this.latitude, required this.longitude});

  final double latitude;
  final double longitude;

  bool get isValid =>
      latitude.isFinite &&
      longitude.isFinite &&
      latitude >= -90 &&
      latitude <= 90 &&
      longitude >= -180 &&
      longitude <= 180;

  @override
  bool operator ==(Object other) =>
      other is RoutePoint &&
      latitude == other.latitude &&
      longitude == other.longitude;

  @override
  int get hashCode => Object.hash(latitude, longitude);
}
