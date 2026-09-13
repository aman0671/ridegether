class Ride {
  const Ride({
    required this.id,
    required this.code,
    required this.name,
    required this.leaderUserId,
    required this.status,
    required this.originName,
    required this.destinationName,
    required this.travelMode,
    required this.behindThresholdM,
    required this.activeRouteVersion,
  });

  final String id;
  final String code;
  final String? name;
  final String leaderUserId;
  final String status;
  final String originName;
  final String destinationName;
  final String travelMode;
  final int behindThresholdM;
  final int? activeRouteVersion;

  factory Ride.fromJson(Map<String, dynamic> json) => Ride(
        id: json['id'] as String,
        code: json['code'] as String,
        name: json['name'] as String?,
        leaderUserId: json['leaderUserId'] as String,
        status: json['status'] as String,
        originName: json['originName'] as String,
        destinationName: json['destinationName'] as String,
        travelMode: json['travelMode'] as String,
        behindThresholdM: json['behindThresholdM'] as int,
        activeRouteVersion: json['activeRouteVersion'] as int?,
      );

  bool get isWaiting => status == 'waiting';
  bool get isActive => status == 'active';
  bool get isEnded => status == 'ended';
}
