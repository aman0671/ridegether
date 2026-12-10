enum RouteStopType { plannedStop, alongRouteStop }

enum RouteStopCategory { fuel, food, rest, meetup, sightseeing, other }

class RouteWaypoint {
  const RouteWaypoint({
    required this.placeId,
    required this.name,
    required this.lat,
    required this.lng,
    this.stopType = RouteStopType.plannedStop,
    this.category = RouteStopCategory.other,
    this.dwellS = 0,
    this.notes = '',
    this.etaS,
  }) : assert(dwellS >= 0 && dwellS <= 7200),
       assert(notes.length <= 160),
       assert(etaS == null || (etaS >= 0 && etaS <= 604800));

  final String placeId;
  final String name;
  final double lat;
  final double lng;
  final RouteStopType stopType;
  final RouteStopCategory category;
  final int dwellS;
  final String notes;
  final int? etaS;
  String get categoryLabel =>
      '${category.name[0].toUpperCase()}${category.name.substring(1)}';

  factory RouteWaypoint.fromJson(Map<String, dynamic> json) {
    if ((json.containsKey('stopType') && json['stopType'] == null) ||
        (json.containsKey('category') && json['category'] == null) ||
        (json.containsKey('dwellS') && json['dwellS'] == null) ||
        (json.containsKey('notes') && json['notes'] == null)) {
      throw const FormatException('Invalid stop metadata');
    }
    final dwell = json['dwellS'] ?? 0;
    final notes = json['notes'] ?? '';
    final eta = json['etaS'];
    if (dwell is! int ||
        dwell < 0 ||
        dwell > 7200 ||
        notes is! String ||
        notes.length > 160 ||
        (json.containsKey('etaS') && eta == null) ||
        (eta != null && (eta is! int || eta < 0 || eta > 604800)) ||
        json.keys.any(
          (key) => !const {
            'placeId',
            'name',
            'lat',
            'lng',
            'stopType',
            'category',
            'dwellS',
            'notes',
            'etaS',
          }.contains(key),
        )) {
      throw const FormatException('Invalid stop metadata');
    }
    final type = switch (json['stopType']) {
      null || 'planned_stop' => RouteStopType.plannedStop,
      'along_route_stop' => RouteStopType.alongRouteStop,
      _ => throw const FormatException('Invalid stop type'),
    };
    final categoryName = json['category'] ?? 'other';
    if (!RouteStopCategory.values.any((value) => value.name == categoryName)) {
      throw const FormatException('Invalid stop category');
    }
    return RouteWaypoint(
      placeId: json['placeId'] as String? ?? '',
      name: json['name'] as String,
      lat: (json['lat'] as num).toDouble(),
      lng: (json['lng'] as num).toDouble(),
      stopType: type,
      category: RouteStopCategory.values.byName(categoryName as String),
      dwellS: dwell,
      notes: notes,
      etaS: eta as int?,
    );
  }

  Map<String, Object?> toJson() => {
    'placeId': placeId,
    'name': name,
    'lat': lat,
    'lng': lng,
    if (stopType == RouteStopType.alongRouteStop ||
        category != RouteStopCategory.other ||
        dwellS > 0 ||
        notes.isNotEmpty)
      'stopType': stopType == RouteStopType.alongRouteStop
          ? 'along_route_stop'
          : 'planned_stop',
    if (category != RouteStopCategory.other) 'category': category.name,
    if (dwellS > 0) 'dwellS': dwellS,
    if (notes.isNotEmpty) 'notes': notes,
    if (etaS != null) 'etaS': etaS,
  };
}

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
    this.waypoints = const [],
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
  final List<RouteWaypoint> waypoints;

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
    waypoints: (json['waypoints'] as List<Object?>? ?? const [])
        .map((value) => RouteWaypoint.fromJson(value as Map<String, dynamic>))
        .toList(growable: false),
  );
}
