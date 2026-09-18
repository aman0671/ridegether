class RideLocationSnapshot {
  const RideLocationSnapshot({
    required this.rideId,
    required this.memberId,
    required this.latitude,
    required this.longitude,
    required this.recordedAt,
    this.speedMps,
    this.headingDeg,
    this.accuracyM,
    this.routeProgressM,
    this.navigationState,
    this.routeVersion,
  });

  final String rideId;
  final String memberId;
  final double latitude;
  final double longitude;
  final DateTime recordedAt;
  final double? speedMps;
  final double? headingDeg;
  final double? accuracyM;
  final double? routeProgressM;
  final String? navigationState;
  final int? routeVersion;

  factory RideLocationSnapshot.fromJson(Map<String, dynamic> json) =>
      RideLocationSnapshot(
        rideId: json['rideId'] as String,
        memberId: json['memberId'] as String,
        latitude: (json['latitude'] as num).toDouble(),
        longitude: (json['longitude'] as num).toDouble(),
        recordedAt: DateTime.parse(json['recordedAt'] as String).toUtc(),
        speedMps: (json['speedMps'] as num?)?.toDouble(),
        headingDeg: (json['headingDeg'] as num?)?.toDouble(),
        accuracyM: (json['accuracyM'] as num?)?.toDouble(),
        routeProgressM: (json['routeProgressM'] as num?)?.toDouble(),
        navigationState: json['navigationState'] as String?,
        routeVersion: json['routeVersion'] as int?,
      );
}
