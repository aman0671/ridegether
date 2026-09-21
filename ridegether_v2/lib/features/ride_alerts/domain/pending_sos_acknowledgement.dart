/// Durable local intent. The native write must commit before silencing audio.
class PendingSosAcknowledgement {
  const PendingSosAcknowledgement({
    required this.rideId,
    required this.eventId,
    required this.memberId,
    required this.acknowledgedAt,
    this.syncError,
  });
  final String rideId;
  final String eventId;
  final String memberId;
  final DateTime acknowledgedAt;
  final String? syncError;
  PendingSosAcknowledgement withError(String? error) =>
      PendingSosAcknowledgement(
        rideId: rideId,
        eventId: eventId,
        memberId: memberId,
        acknowledgedAt: acknowledgedAt,
        syncError: error,
      );
}
