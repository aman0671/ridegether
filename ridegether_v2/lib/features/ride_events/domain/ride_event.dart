enum RideEventType { sos, groupMessage }

enum RideEventStatus { open, acknowledged, resolved }

class RideEventAcknowledgement {
  const RideEventAcknowledgement({
    required this.eventId,
    required this.memberId,
    required this.acknowledgedAt,
  });

  final String eventId;
  final String memberId;
  final DateTime acknowledgedAt;

  factory RideEventAcknowledgement.fromJson(
    Map<String, dynamic> json, {
    String? defaultEventId,
  }) {
    final eventId = json['eventId'] ?? defaultEventId;
    final memberId = json['memberId'];
    final rawAcknowledgedAt = json['acknowledgedAt'];
    final acknowledgedAt = rawAcknowledgedAt is String
        ? DateTime.tryParse(rawAcknowledgedAt)
        : null;
    if (eventId is! String ||
        eventId.isEmpty ||
        memberId is! String ||
        memberId.isEmpty ||
        acknowledgedAt == null) {
      throw const FormatException('Invalid ride event acknowledgement.');
    }
    return RideEventAcknowledgement(
      eventId: eventId,
      memberId: memberId,
      acknowledgedAt: acknowledgedAt.toUtc(),
    );
  }
}

class RideEvent {
  RideEvent({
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
    List<RideEventAcknowledgement> acknowledgements = const [],
    this.acknowledgedByMemberId,
    this.resolvedByMemberId,
  }) : acknowledgements = List.unmodifiable(acknowledgements);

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
  final List<RideEventAcknowledgement> acknowledgements;
  final String? acknowledgedByMemberId;
  final String? resolvedByMemberId;

  bool get isOpen => status != RideEventStatus.resolved;
  bool get isSos => type == RideEventType.sos;
  bool get isGroupMessage => type == RideEventType.groupMessage;
  String? get message => payload['text'] as String?;
  String? get senderName => payload['senderName'] as String?;
  String? get presetCode => payload['presetCode'] as String?;
  bool get isBreakMessage => payload['category'] == 'break';
  bool isAcknowledgedBy(String memberId) =>
      acknowledgements.any((item) => item.memberId == memberId);

  factory RideEvent.fromJson(Map<String, dynamic> json) {
    try {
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
      final eventId = json['id'] as String;
      final acknowledgements = (json['acknowledgements'] as List? ?? const [])
          .map(
            (item) => RideEventAcknowledgement.fromJson(
              item as Map<String, dynamic>,
              defaultEventId: eventId,
            ),
          )
          .toList(growable: false);
      final payload = Map<String, dynamic>.from(
        json['payload'] as Map? ?? const {},
      );
      for (final field in ['text', 'senderName', 'presetCode']) {
        if (payload[field] != null && payload[field] is! String) {
          throw const FormatException('Invalid ride event payload.');
        }
      }
      return RideEvent(
        id: eventId,
        rideId: json['rideId'] as String,
        memberId: json['memberId'] as String,
        type: type,
        status: status,
        payload: payload,
        createdAt: createdAt,
        updatedAt: updatedAt,
        latitude: (json['latitude'] as num?)?.toDouble(),
        longitude: (json['longitude'] as num?)?.toDouble(),
        accuracyM: (json['accuracyM'] as num?)?.toDouble(),
        acknowledgements: acknowledgements,
        acknowledgedByMemberId: json['acknowledgedByMemberId'] as String?,
        resolvedByMemberId: json['resolvedByMemberId'] as String?,
      );
    } on TypeError {
      throw const FormatException('Invalid ride event payload.');
    }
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
  RideMessagePreset('break_5', 'Break - 5 minutes', isBreak: true),
  RideMessagePreset('break_10', 'Break - 10 minutes', isBreak: true),
  RideMessagePreset('fuel_stop', 'Fuel stop', isBreak: true),
  RideMessagePreset('restroom_stop', 'Restroom stop', isBreak: true),
  RideMessagePreset('food_water', 'Food/water stop', isBreak: true),
  RideMessagePreset('mechanical_issue', 'Mechanical issue'),
  RideMessagePreset('all_good', 'All good'),
  RideMessagePreset('call_when_safe', 'Call me when safe'),
];

String rideEventDisplayText(RideEvent event) {
  final code = event.presetCode;
  for (final preset in rideMessagePresets) {
    if (preset.code == code) return preset.label;
  }
  final text = event.message?.trim();
  if (text != null && text.isNotEmpty) return text;
  return event.isSos ? 'SOS' : 'Group update';
}
