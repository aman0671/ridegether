class RouteProgress {
  const RouteProgress({
    required this.progressM,
    required this.remainingDistanceM,
    this.remainingDurationS,
  });

  final double progressM;
  final double remainingDistanceM;
  final double? remainingDurationS;
}
