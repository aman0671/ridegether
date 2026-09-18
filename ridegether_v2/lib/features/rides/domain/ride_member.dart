class RideMember {
  const RideMember({
    required this.id,
    required this.rideId,
    required this.userId,
    required this.displayName,
    required this.role,
    required this.joinedAt,
    this.avatarPath,
  });

  final String id;
  final String rideId;
  final String userId;
  final String displayName;
  final String role;
  final DateTime joinedAt;
  final String? avatarPath;

  factory RideMember.fromJson(Map<String, dynamic> json) => RideMember(
        id: json['id'] as String,
        rideId: json['rideId'] as String,
        userId: json['userId'] as String,
        displayName: json['displayName'] as String,
        role: json['role'] as String,
        joinedAt: DateTime.parse(json['joinedAt'] as String),
        avatarPath: json['avatarPath'] as String?,
      );

  bool get isLeader => role == 'leader';
}
