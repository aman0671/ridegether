class CanonicalRoute {
  const CanonicalRoute({
    required this.version,
    required this.routeToken,
    required this.encodedPolyline,
    required this.distanceM,
    required this.durationS,
    required this.originLat,
    required this.originLng,
    required this.destinationLat,
    required this.destinationLng,
    this.travelMode = 'DRIVE',
  });

  final int version;
  final String routeToken;
  final String encodedPolyline;
  final int distanceM;
  final int durationS;
  final double originLat;
  final double originLng;
  final double destinationLat;
  final double destinationLng;
  final String travelMode;

  factory CanonicalRoute.fromJson(Map<String, dynamic> json) => CanonicalRoute(
    version: json['version'] as int,
    routeToken: json['routeToken'] as String,
    encodedPolyline: json['encodedPolyline'] as String,
    distanceM: json['distanceM'] as int,
    durationS: json['durationS'] as int,
    originLat: (json['originLat'] as num).toDouble(),
    originLng: (json['originLng'] as num).toDouble(),
    destinationLat: (json['destinationLat'] as num).toDouble(),
    destinationLng: (json['destinationLng'] as num).toDouble(),
    travelMode: json['travelMode'] as String? ?? 'DRIVE',
  );
}
