import '../../ride_events/domain/ride_event.dart';
import '../../ride_events/domain/sos_route_summary.dart';
import '../../rides/domain/ride_location_snapshot.dart';
import '../domain/pending_sos_acknowledgement.dart';

sealed class RideAlertAction {
  const RideAlertAction();
}

class AcknowledgeSos extends RideAlertAction {
  const AcknowledgeSos(this.eventId);
  final String eventId;
}

class ShowSosRider extends RideAlertAction {
  const ShowSosRider(this.eventId);
  final String eventId;
}

/// The car already ran its own accidental-activation confirmation; only the
/// phone can reach [RideApi] and the latest location/route progress.
class RequestSos extends RideAlertAction {
  const RequestSos();
}

class SelectMessagePreset extends RideAlertAction {
  const SelectMessagePreset(this.presetCode);
  final String presetCode;
}

class SubmitVoiceText extends RideAlertAction {
  const SubmitVoiceText(this.text);
  final String text;
}

class SetNavigationAudioMuted extends RideAlertAction {
  const SetNavigationAudioMuted(this.muted);

  final bool muted;
}

class EndNavigation extends RideAlertAction {
  const EndNavigation();
}

class SosAlertPresentation {
  const SosAlertPresentation({
    required this.eventId,
    required this.senderMemberId,
    required this.senderName,
    required this.isOwn,
    required this.acknowledged,
    required this.pendingSync,
    required this.resolved,
    this.offline = false,
    required this.location,
    required this.locationAge,
    required this.routeSummary,
    required this.routeAge,
    this.syncError,
    this.routeError,
  });
  final String eventId;
  final String senderMemberId;
  final String senderName;
  final bool isOwn;
  final bool acknowledged;
  final bool pendingSync;
  final bool resolved;
  final bool offline;
  final RideLocationSnapshot? location;
  final Duration? locationAge;
  final SosRouteSummary? routeSummary;
  final Duration? routeAge;
  final String? syncError;
  final String? routeError;
  bool get shouldAlarm => !isOwn && !acknowledged && !resolved;
  String get locationLabel => location == null
      ? 'Rider location unavailable'
      : 'Location ${locationAge!.inSeconds} seconds ago';
  String get routeLabel => routeSummary == null
      ? (routeError != null
            ? 'Route unavailable'
            : offline
            ? 'Route distance unavailable offline'
            : 'Route distance unavailable')
      : '${routeSummary!.distanceM} m, ${routeSummary!.durationS} seconds'
            ' • calculated ${(routeAge ?? Duration.zero).inMinutes} min ago'
            '${offline ? ' • offline' : ''}';
}

/// Only server road-route results are exposed as distance and duration.
class CachedSosRoute {
  const CachedSosRoute({
    required this.summary,
    required this.receiver,
    required this.sender,
    required this.requestedAt,
  });
  final SosRouteSummary summary;
  final RideLocationSnapshot receiver;
  final RideLocationSnapshot? sender;
  final DateTime requestedAt;
}

/// Scoped recovery data; native pending storage remains independently durable.
class RideAlertSnapshot {
  RideAlertSnapshot({
    required this.rideId,
    required this.memberId,
    Iterable<RideEvent> events = const [],
    Iterable<String> handledMessageIds = const [],
    Iterable<String> acknowledgedEventIds = const [],
    Iterable<PendingSosAcknowledgement> pendingAcknowledgements = const [],
    Map<String, CachedSosRoute> routes = const {},
    Map<String, RideLocationSnapshot> locations = const {},
    Map<String, String> memberNames = const {},
  }) : events = List.unmodifiable(events),
       handledMessageIds = Set.unmodifiable(handledMessageIds),
       acknowledgedEventIds = Set.unmodifiable(acknowledgedEventIds),
       pendingAcknowledgements = List.unmodifiable(pendingAcknowledgements),
       routes = Map.unmodifiable(routes),
       locations = Map.unmodifiable(locations),
       memberNames = Map.unmodifiable(memberNames);
  final String rideId;
  final String memberId;
  final List<RideEvent> events;
  final Set<String> handledMessageIds;
  final Set<String> acknowledgedEventIds;
  final List<PendingSosAcknowledgement> pendingAcknowledgements;
  final Map<String, CachedSosRoute> routes;
  final Map<String, RideLocationSnapshot> locations;
  final Map<String, String> memberNames;
}

abstract interface class RideAlertPlatform {
  Stream<RideAlertAction> get actions;
  Future<void> prepareRideRecovery({
    required String rideId,
    required String memberId,
  });
  Future<void> startRide({required String rideId, required String memberId});

  /// Stops resources; pending durable intent and recovery data survive disposal.
  Future<void> stopRide();

  /// Explicit leave/end: stop resources and clear all current scoped storage.
  Future<void> endRide();
  Future<void> playMessage({
    required String eventId,
    required String sender,
    required String text,
  });
  Future<void> activateSos(SosAlertPresentation alert);

  /// Updates presentation and removes acknowledged IDs from the alarm set.
  Future<void> updateSos(SosAlertPresentation alert);

  /// Atomically commits pending intent before removing this ID from audio.
  Future<void> acknowledgeSosLocally(PendingSosAcknowledgement acknowledgement);
  Future<void> resolveSos(String eventId);
  Future<List<PendingSosAcknowledgement>> pendingAcknowledgements();
  Future<void> completeAcknowledgement(
    PendingSosAcknowledgement acknowledgement,
  );
  Future<RideAlertSnapshot?> loadSnapshot();
  Future<void> saveSnapshot(RideAlertSnapshot snapshot);
}
