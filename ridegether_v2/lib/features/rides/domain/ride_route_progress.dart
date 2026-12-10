enum RideRouteProgressStatus { enRoute, waiting }

enum RideRouteProgressAction { arrive, resume, skip }

enum RideStopStatus { planned, waiting, completed, skipped, cancelled }

class RideStopLifecycle {
  const RideStopLifecycle({
    required this.stopIndex,
    required this.status,
    this.waitingStartedAt,
    this.endedAt,
  });
  final int stopIndex;
  final RideStopStatus status;
  final DateTime? waitingStartedAt;
  final DateTime? endedAt;
  factory RideStopLifecycle.fromJson(Map<String, dynamic> json) =>
      RideStopLifecycle(
        stopIndex: json['stopIndex'] as int,
        status: RideStopStatus.values.byName(json['status'] as String),
        waitingStartedAt: json['waitingStartedAt'] == null
            ? null
            : DateTime.parse(json['waitingStartedAt'] as String),
        endedAt: json['endedAt'] == null
            ? null
            : DateTime.parse(json['endedAt'] as String),
      );
  Map<String, Object?> toJson() => {
    'stopIndex': stopIndex,
    'status': status.name,
    'waitingStartedAt': waitingStartedAt?.toUtc().toIso8601String(),
    'endedAt': endedAt?.toUtc().toIso8601String(),
  };
}

class RideRouteProgress {
  const RideRouteProgress({
    required this.routeVersion,
    required this.nextStopIndex,
    required this.status,
    required this.arrivedMemberIds,
    this.minimumDepartureAt,
    this.waitingSince,
    this.stopStates = const [],
  });

  final int routeVersion;
  final int nextStopIndex;
  final RideRouteProgressStatus status;
  final List<String> arrivedMemberIds;
  final DateTime? minimumDepartureAt;
  final DateTime? waitingSince;
  final List<RideStopLifecycle> stopStates;
  bool dwellCompleteAt(DateTime now) =>
      minimumDepartureAt == null || !now.isBefore(minimumDepartureAt!);

  factory RideRouteProgress.initial(int routeVersion) => RideRouteProgress(
    routeVersion: routeVersion,
    nextStopIndex: 0,
    status: RideRouteProgressStatus.enRoute,
    arrivedMemberIds: const [],
  );

  factory RideRouteProgress.fromJson(Map<String, dynamic> json) =>
      RideRouteProgress(
        routeVersion: json['routeVersion'] as int,
        nextStopIndex: json['nextStopIndex'] as int,
        status: RideRouteProgressStatus.values.byName(
          _statusName(json['status'] as String),
        ),
        arrivedMemberIds: (json['arrivedMemberIds'] as List? ?? const [])
            .cast<String>(),
        minimumDepartureAt: json['minimumDepartureAt'] == null
            ? null
            : DateTime.parse(json['minimumDepartureAt'] as String),
        waitingSince: json['waitingSince'] == null
            ? null
            : DateTime.parse(json['waitingSince'] as String),
        stopStates: (json['stopStates'] as List? ?? const [])
            .map(
              (value) => RideStopLifecycle.fromJson(
                Map<String, dynamic>.from(value as Map),
              ),
            )
            .toList(growable: false),
      );

  Map<String, Object?> toJson() => {
    'routeVersion': routeVersion,
    'nextStopIndex': nextStopIndex,
    'status': status == RideRouteProgressStatus.enRoute
        ? 'en_route'
        : 'waiting',
    'arrivedMemberIds': arrivedMemberIds,
    if (minimumDepartureAt != null)
      'minimumDepartureAt': minimumDepartureAt!.toUtc().toIso8601String(),
    if (waitingSince != null)
      'waitingSince': waitingSince!.toUtc().toIso8601String(),
    if (stopStates.isNotEmpty)
      'stopStates': stopStates.map((state) => state.toJson()).toList(),
  };

  static String _statusName(String value) => switch (value) {
    'en_route' => 'enRoute',
    'waiting' => 'waiting',
    _ => throw FormatException('Unknown route progress status: $value'),
  };
}
