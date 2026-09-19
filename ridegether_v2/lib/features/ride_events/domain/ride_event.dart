enum RideEventType { sos, groupMessage }

enum RideEventStatus { open, acknowledged, resolved }

class RideEvent {
  const RideEvent({
    required this.id,
    required this.rideId,
    required this.memberId,
    required this.type,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    required this.payload,
    this.latitude,
    this.longitude,
    this.accuracyM,
    this.acknowledgedByMemberId,
    this.resolvedByMemberId,
  });

  final String id;
  final String rideId;
  final String memberId;
  final RideEventType type;
  final RideEventStatus status;
  final DateTime createdAt;
  final DateTime updatedAt;
  final Map<String, dynamic> payload;
  final double? latitude;
  final double? longitude;
  final double? accuracyM;
  final String? acknowledgedByMemberId;
  final String? resolvedByMemberId;

  bool get isOpen => status != RideEventStatus.resolved;
  bool get isSos => type == RideEventType.sos;
  bool get isGroupMessage => type == RideEventType.groupMessage;
  String? get message => payload['text'] as String?;
  String? get presetCode => payload['presetCode'] as String?;
  bool get isBreakMessage => payload['category'] == 'break';

  factory RideEvent.fromJson(Map<String, dynamic> json) {
    final rawType = json['type'];
    final type = switch (rawType) {
      'sos' => RideEventType.sos,
      'talk' || 'break' || 'groupMessage' => RideEventType.groupMessage,
      _ => throw FormatException('Unknown ride event type: $rawType'),
    };
    final rawStatus = json['status'];
    final status = switch (rawStatus) {
      'open' => RideEventStatus.open,
      'acknowledged' => RideEventStatus.acknowledged,
      'resolved' => RideEventStatus.resolved,
      _ => throw FormatException('Unknown ride event status: $rawStatus'),
    };
    final createdAt = DateTime.parse(json['createdAt'] as String).toUtc();
    final updatedAt = json['updatedAt'] == null
        ? createdAt
        : DateTime.parse(json['updatedAt'] as String).toUtc();
    return RideEvent(
      id: json['id'] as String,
      rideId: json['rideId'] as String,
      memberId: json['memberId'] as String,
      type: type,
      status: status,
      payload: Map<String, dynamic>.from(json['payload'] as Map? ?? const {}),
      createdAt: createdAt,
      updatedAt: updatedAt,
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
      accuracyM: (json['accuracyM'] as num?)?.toDouble(),
      acknowledgedByMemberId: json['acknowledgedByMemberId'] as String?,
      resolvedByMemberId: json['resolvedByMemberId'] as String?,
    );
  }
}

class RideMessagePreset {
  const RideMessagePreset(this.code, this.label, {this.isBreak = false});

  final String code;
  final String label;
  final bool isBreak;
}

const rideMessagePresets = <RideMessagePreset>[
  RideMessagePreset('slow_down', 'Slow down'),
  RideMessagePreset('stopping', 'I am stopping'),
  RideMessagePreset('break_5', 'Break — 5 minutes', isBreak: true),
  RideMessagePreset('break_10', 'Break — 10 minutes', isBreak: true),
  RideMessagePreset('fuel_stop', 'Fuel stop', isBreak: true),
  RideMessagePreset('restroom_stop', 'Restroom stop', isBreak: true),
  RideMessagePreset('food_water', 'Food/water stop', isBreak: true),
  RideMessagePreset('mechanical_issue', 'Mechanical issue'),
  RideMessagePreset('all_good', 'All good'),
  RideMessagePreset('call_when_safe', 'Call me when safe'),
];

String rideEventDisplayText(RideEvent event) {
  final text = event.message?.trim();
  if (text != null && text.isNotEmpty) return text;
  final code = event.presetCode;
  for (final preset in rideMessagePresets) {
    if (preset.code == code) return preset.label;
  }
  return event.isSos ? 'SOS' : 'Group update';
}
