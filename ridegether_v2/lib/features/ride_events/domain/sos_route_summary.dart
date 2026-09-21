class SosRouteSummary {
  const SosRouteSummary({
    required this.eventId,
    required this.distanceM,
    required this.durationS,
    required this.sosLocationRecordedAt,
    required this.receiverLocationRecordedAt,
    required this.calculatedAt,
  });

  final String eventId;
  final int distanceM;
  final int durationS;
  final DateTime sosLocationRecordedAt;
  final DateTime receiverLocationRecordedAt;
  final DateTime calculatedAt;

  factory SosRouteSummary.fromJson(Map<String, dynamic> json) {
    return SosRouteSummary(
      eventId: json['eventId'] as String,
      distanceM: json['distanceM'] as int,
      durationS: json['durationS'] as int,
      sosLocationRecordedAt: _parseTimestamp(json['sosLocationRecordedAt']),
      receiverLocationRecordedAt: _parseTimestamp(
        json['receiverLocationRecordedAt'],
      ),
      calculatedAt: _parseTimestamp(json['calculatedAt']),
    );
  }

  static DateTime _parseTimestamp(Object? value) {
    final parsed = value is String ? DateTime.tryParse(value) : null;
    if (parsed == null) {
      throw const FormatException('Invalid SOS route summary timestamp.');
    }
    return parsed.toUtc();
  }
}
