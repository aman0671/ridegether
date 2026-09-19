enum RiderFreshness { live, delayed, stale }

class RiderMarkerState {
  const RiderMarkerState({
    required this.memberId,
    required this.displayName,
    required this.avatarPath,
    required this.latitude,
    required this.longitude,
    required this.recordedAt,
    required this.freshness,
    this.headingDeg,
    this.isSos = false,
  });

  final String memberId;
  final String displayName;
  final String? avatarPath;
  final double latitude;
  final double longitude;
  final double? headingDeg;
  final DateTime recordedAt;
  final RiderFreshness freshness;
  final bool isSos;

  RiderMarkerState copyWith({bool? isSos}) => RiderMarkerState(
    memberId: memberId,
    displayName: displayName,
    avatarPath: avatarPath,
    latitude: latitude,
    longitude: longitude,
    headingDeg: headingDeg,
    recordedAt: recordedAt,
    freshness: freshness,
    isSos: isSos ?? this.isSos,
  );

  @override
  bool operator ==(Object other) =>
      other is RiderMarkerState &&
      memberId == other.memberId &&
      displayName == other.displayName &&
      avatarPath == other.avatarPath &&
      latitude == other.latitude &&
      longitude == other.longitude &&
      headingDeg == other.headingDeg &&
      recordedAt.toUtc() == other.recordedAt.toUtc() &&
      freshness == other.freshness &&
      isSos == other.isSos;

  @override
  int get hashCode => Object.hash(
    memberId,
    displayName,
    avatarPath,
    latitude,
    longitude,
    headingDeg,
    recordedAt.toUtc(),
    freshness,
    isSos,
  );
}
