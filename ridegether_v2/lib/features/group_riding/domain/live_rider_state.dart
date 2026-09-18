import 'package:ridegether_v2/features/rides/domain/ride_location_snapshot.dart';

class LiveRiderState {
  const LiveRiderState({
    required this.memberId,
    required this.latitude,
    required this.longitude,
    required this.routeProgressM,
    required this.navigationState,
    required this.routeVersion,
    required this.recordedAt,
    this.speedMps,
    this.headingDeg,
    this.accuracyM,
  });

  static const _navigationStates = <String>{
    'onRoute',
    'offRoute',
    'rejoining',
    'arrived',
  };

  final String memberId;
  final double latitude;
  final double longitude;
  final double routeProgressM;
  final String navigationState;
  final int routeVersion;
  final DateTime recordedAt;
  final double? speedMps;
  final double? headingDeg;
  final double? accuracyM;

  factory LiveRiderState.fromJson(
    Map<String, dynamic> json, {
    required DateTime now,
  }) {
    try {
      final state = LiveRiderState(
        memberId: json['memberId'] as String,
        latitude: _requiredDouble(json, 'latitude'),
        longitude: _requiredDouble(json, 'longitude'),
        routeProgressM: _requiredDouble(json, 'routeProgressM'),
        navigationState: json['navigationState'] as String,
        routeVersion: json['routeVersion'] as int,
        recordedAt: DateTime.parse(json['recordedAt'] as String).toUtc(),
        speedMps: _optionalDouble(json, 'speedMps'),
        headingDeg: _optionalDouble(json, 'headingDeg'),
        accuracyM: _optionalDouble(json, 'accuracyM'),
      );
      if (!state.isValidAt(now)) {
        throw const FormatException('Invalid live rider payload.');
      }
      return state;
    } on FormatException {
      rethrow;
    } on Object {
      throw const FormatException('Invalid live rider payload.');
    }
  }

  static LiveRiderState? fromSnapshot(
    RideLocationSnapshot snapshot, {
    required DateTime now,
  }) {
    final routeProgressM = snapshot.routeProgressM;
    final navigationState = snapshot.navigationState;
    final routeVersion = snapshot.routeVersion;
    if (routeProgressM == null ||
        navigationState == null ||
        routeVersion == null) {
      return null;
    }

    final state = LiveRiderState(
      memberId: snapshot.memberId,
      latitude: snapshot.latitude,
      longitude: snapshot.longitude,
      routeProgressM: routeProgressM,
      navigationState: navigationState,
      routeVersion: routeVersion,
      recordedAt: snapshot.recordedAt.toUtc(),
      speedMps: snapshot.speedMps,
      headingDeg: snapshot.headingDeg,
      accuracyM: snapshot.accuracyM,
    );
    return state.isValidAt(now) ? state : null;
  }

  Map<String, dynamic> toJson() => {
    'memberId': memberId,
    'latitude': latitude,
    'longitude': longitude,
    'routeProgressM': routeProgressM,
    'navigationState': navigationState,
    'routeVersion': routeVersion,
    'recordedAt': recordedAt.toUtc().toIso8601String(),
    if (speedMps != null) 'speedMps': speedMps,
    if (headingDeg != null) 'headingDeg': headingDeg,
    if (accuracyM != null) 'accuracyM': accuracyM,
  };

  bool isValidAt(DateTime now) =>
      memberId.trim().isNotEmpty &&
      latitude.isFinite &&
      latitude >= -90 &&
      latitude <= 90 &&
      longitude.isFinite &&
      longitude >= -180 &&
      longitude <= 180 &&
      routeProgressM.isFinite &&
      _navigationStates.contains(navigationState) &&
      routeVersion > 0 &&
      speedMps.isFiniteOrNull &&
      headingDeg.isFiniteOrNull &&
      accuracyM.isFiniteOrNull &&
      !recordedAt.toUtc().isAfter(now.toUtc().add(const Duration(seconds: 30)));

  static double _requiredDouble(Map<String, dynamic> json, String field) {
    final value = json[field];
    if (value is! num) {
      throw const FormatException('Invalid live rider payload.');
    }
    return value.toDouble();
  }

  static double? _optionalDouble(Map<String, dynamic> json, String field) {
    final value = json[field];
    if (value == null) return null;
    if (value is! num) {
      throw const FormatException('Invalid live rider payload.');
    }
    return value.toDouble();
  }

  @override
  bool operator ==(Object other) =>
      other is LiveRiderState &&
      memberId == other.memberId &&
      latitude == other.latitude &&
      longitude == other.longitude &&
      routeProgressM == other.routeProgressM &&
      navigationState == other.navigationState &&
      routeVersion == other.routeVersion &&
      recordedAt.toUtc() == other.recordedAt.toUtc() &&
      speedMps == other.speedMps &&
      headingDeg == other.headingDeg &&
      accuracyM == other.accuracyM;

  @override
  int get hashCode => Object.hash(
    memberId,
    latitude,
    longitude,
    routeProgressM,
    navigationState,
    routeVersion,
    recordedAt.toUtc(),
    speedMps,
    headingDeg,
    accuracyM,
  );
}

extension on double? {
  bool get isFiniteOrNull => this == null || this!.isFinite;
}
