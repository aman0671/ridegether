class RouteCandidate {
  const RouteCandidate({
    required this.routeToken,
    required this.encodedPolyline,
    required this.distanceM,
    required this.durationS,
    this.candidateProof,
  });

  final String routeToken;
  final String encodedPolyline;
  final int distanceM;
  final int durationS;
  final String? candidateProof;

  factory RouteCandidate.fromJson(Map<String, dynamic> json) => RouteCandidate(
    routeToken: json['routeToken'] as String,
    encodedPolyline: json['encodedPolyline'] as String,
    distanceM: json['distanceM'] as int,
    durationS: json['durationS'] as int,
    candidateProof: json['candidateProof'] as String?,
  );

  Map<String, dynamic> toJson() => {
    'routeToken': routeToken,
    'encodedPolyline': encodedPolyline,
    'distanceM': distanceM,
    'durationS': durationS,
    'candidateProof': ?candidateProof,
  };
}
