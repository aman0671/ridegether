import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import '../../ride_events/domain/ride_event.dart';
import '../../ride_events/domain/sos_route_summary.dart';
import '../../rides/domain/ride_location_snapshot.dart';
import '../application/ride_alert_platform.dart';
import '../domain/pending_sos_acknowledgement.dart';

const _methodChannelName = 'app.ridegether.mobile/ride_alerts';
const _actionChannelName = 'app.ridegether.mobile/ride_alert_actions';

/// Bridges [RideAlertPlatform] to the native Android ride alert service over one
/// method channel (commands/queries) and one broadcast event channel (native actions).
class AndroidRideAlertPlatform implements RideAlertPlatform {
  AndroidRideAlertPlatform({
    MethodChannel? channel,
    EventChannel? actionChannel,
  }) : _channel = channel ?? const MethodChannel(_methodChannelName),
       _actionChannel =
           actionChannel ?? const EventChannel(_actionChannelName) {
    _actions = _actionChannel
        .receiveBroadcastStream()
        .map(_decodeAction)
        .where((action) => action != null)
        .cast<RideAlertAction>();
  }

  final MethodChannel _channel;
  final EventChannel _actionChannel;
  late final Stream<RideAlertAction> _actions;

  @override
  Stream<RideAlertAction> get actions => _actions;

  Future<({String rideId, String memberId})?> recoveryIdentity() async {
    final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
      'recoveryIdentity',
    );
    final rideId = raw?['rideId'];
    final memberId = raw?['memberId'];
    if (rideId is! String || memberId is! String) return null;
    return (rideId: rideId, memberId: memberId);
  }

  @override
  Future<void> prepareRideRecovery({
    required String rideId,
    required String memberId,
  }) => _channel.invokeMethod<void>('prepareRideRecovery', {
    'rideId': rideId,
    'memberId': memberId,
  });

  @override
  Future<void> startRide({required String rideId, required String memberId}) =>
      _channel.invokeMethod<void>('startRide', {
        'rideId': rideId,
        'memberId': memberId,
      });

  @override
  Future<void> stopRide() => _channel.invokeMethod<void>('stopRide');

  @override
  Future<void> endRide() => _channel.invokeMethod<void>('endRide');

  @override
  Future<void> playMessage({
    required String eventId,
    required String sender,
    required String text,
  }) => _channel.invokeMethod<void>('playMessage', {
    'eventId': eventId,
    'sender': sender,
    'text': text,
  });

  @override
  Future<void> activateSos(SosAlertPresentation alert) =>
      _channel.invokeMethod<void>('activateSos', _encodeAlert(alert));

  @override
  Future<void> updateSos(SosAlertPresentation alert) =>
      _channel.invokeMethod<void>('updateSos', _encodeAlert(alert));

  @override
  Future<void> acknowledgeSosLocally(
    PendingSosAcknowledgement acknowledgement,
  ) => _channel.invokeMethod<void>('acknowledgeSosLocally', {
    'rideId': acknowledgement.rideId,
    'eventId': acknowledgement.eventId,
    'memberId': acknowledgement.memberId,
    'acknowledgedAtEpochMs':
        acknowledgement.acknowledgedAt.millisecondsSinceEpoch,
  });

  @override
  Future<void> resolveSos(String eventId) =>
      _channel.invokeMethod<void>('resolveSos', {'eventId': eventId});

  @override
  Future<List<PendingSosAcknowledgement>> pendingAcknowledgements() async {
    final raw = await _channel.invokeMethod<List<Object?>>(
      'pendingAcknowledgements',
    );
    return [
      for (final item in raw ?? const [])
        _decodePendingWire(Map<String, dynamic>.from(item! as Map)),
    ];
  }

  @override
  Future<void> completeAcknowledgement(
    PendingSosAcknowledgement acknowledgement,
  ) => _channel.invokeMethod<void>('completeAcknowledgement', {
    'eventId': acknowledgement.eventId,
    'memberId': acknowledgement.memberId,
  });

  @override
  Future<RideAlertSnapshot?> loadSnapshot() async {
    final raw = await _channel.invokeMethod<String>('loadSnapshot');
    if (raw == null || raw.isEmpty) return null;
    return _decodeSnapshot(raw);
  }

  @override
  Future<void> saveSnapshot(RideAlertSnapshot snapshot) =>
      _channel.invokeMethod<void>('saveSnapshot', {
        'json': jsonEncode(_encodeSnapshot(snapshot)),
      });

  Map<String, dynamic> _encodeAlert(SosAlertPresentation alert) => {
    'eventId': alert.eventId,
    'senderName': alert.senderName,
    'isOwn': alert.isOwn,
    'acknowledged': alert.acknowledged,
    'pendingSync': alert.pendingSync,
    'locationLabel': alert.locationLabel,
    'routeLabel': alert.routeLabel,
    if (alert.syncError != null) 'syncError': alert.syncError,
  };

  RideAlertAction? _decodeAction(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    return switch (map['type']) {
      'acknowledge' =>
        map['eventId'] is String
            ? AcknowledgeSos(map['eventId'] as String)
            : null,
      'showRider' =>
        map['eventId'] is String
            ? ShowSosRider(map['eventId'] as String)
            : null,
      'requestSos' => const RequestSos(),
      'selectPreset' =>
        map['presetCode'] is String
            ? SelectMessagePreset(map['presetCode'] as String)
            : null,
      'submitVoiceText' =>
        map['text'] is String ? SubmitVoiceText(map['text'] as String) : null,
      'setNavigationAudioMuted' =>
        map['muted'] is bool
            ? SetNavigationAudioMuted(map['muted'] as bool)
            : null,
      'endNavigation' => const EndNavigation(),
      _ => null,
    };
  }

  PendingSosAcknowledgement _decodePendingWire(Map<String, dynamic> json) =>
      PendingSosAcknowledgement(
        rideId: json['rideId'] as String,
        eventId: json['eventId'] as String,
        memberId: json['memberId'] as String,
        acknowledgedAt: DateTime.fromMillisecondsSinceEpoch(
          json['acknowledgedAtEpochMs'] as int,
          isUtc: true,
        ),
      );

  Map<String, dynamic> _encodeSnapshot(RideAlertSnapshot snapshot) => {
    'rideId': snapshot.rideId,
    'memberId': snapshot.memberId,
    'events': [for (final event in snapshot.events) _encodeEvent(event)],
    'handledMessageIds': snapshot.handledMessageIds.toList(),
    'acknowledgedEventIds': snapshot.acknowledgedEventIds.toList(),
    'pendingAcknowledgements': [
      for (final item in snapshot.pendingAcknowledgements) _encodePending(item),
    ],
    'routes': {
      for (final entry in snapshot.routes.entries)
        entry.key: _encodeCachedRoute(entry.value),
    },
    'locations': {
      for (final entry in snapshot.locations.entries)
        entry.key: _encodeLocation(entry.value),
    },
    'memberNames': snapshot.memberNames,
  };

  RideAlertSnapshot _decodeSnapshot(String raw) {
    final json = jsonDecode(raw) as Map<String, dynamic>;
    return RideAlertSnapshot(
      rideId: json['rideId'] as String,
      memberId: json['memberId'] as String,
      events: [
        for (final item in (json['events'] as List? ?? const []))
          RideEvent.fromJson(item as Map<String, dynamic>),
      ],
      handledMessageIds: [
        for (final id in (json['handledMessageIds'] as List? ?? const []))
          id as String,
      ],
      acknowledgedEventIds: [
        for (final id in (json['acknowledgedEventIds'] as List? ?? const []))
          id as String,
      ],
      pendingAcknowledgements: [
        for (final item
            in (json['pendingAcknowledgements'] as List? ?? const []))
          _decodePending(item as Map<String, dynamic>),
      ],
      routes: {
        for (final entry
            in (json['routes'] as Map<String, dynamic>? ?? const {}).entries)
          entry.key: _decodeCachedRoute(entry.value as Map<String, dynamic>),
      },
      locations: {
        for (final entry
            in (json['locations'] as Map<String, dynamic>? ?? const {}).entries)
          entry.key: RideLocationSnapshot.fromJson(
            entry.value as Map<String, dynamic>,
          ),
      },
      memberNames: {
        for (final entry
            in (json['memberNames'] as Map<String, dynamic>? ?? const {})
                .entries)
          entry.key: entry.value as String,
      },
    );
  }

  Map<String, dynamic> _encodeEvent(RideEvent event) => {
    'id': event.id,
    'rideId': event.rideId,
    'memberId': event.memberId,
    'type': event.isSos ? 'sos' : 'groupMessage',
    'status': switch (event.status) {
      RideEventStatus.open => 'open',
      RideEventStatus.acknowledged => 'acknowledged',
      RideEventStatus.resolved => 'resolved',
    },
    'createdAt': event.createdAt.toIso8601String(),
    'updatedAt': event.updatedAt.toIso8601String(),
    'payload': event.payload,
    if (event.latitude != null) 'latitude': event.latitude,
    if (event.longitude != null) 'longitude': event.longitude,
    if (event.accuracyM != null) 'accuracyM': event.accuracyM,
    'acknowledgements': [
      for (final ack in event.acknowledgements) _encodeAcknowledgement(ack),
    ],
    if (event.acknowledgedByMemberId != null)
      'acknowledgedByMemberId': event.acknowledgedByMemberId,
    if (event.resolvedByMemberId != null)
      'resolvedByMemberId': event.resolvedByMemberId,
  };

  Map<String, dynamic> _encodeAcknowledgement(RideEventAcknowledgement ack) => {
    'eventId': ack.eventId,
    'memberId': ack.memberId,
    'acknowledgedAt': ack.acknowledgedAt.toIso8601String(),
  };

  Map<String, dynamic> _encodeLocation(RideLocationSnapshot location) => {
    'rideId': location.rideId,
    'memberId': location.memberId,
    'latitude': location.latitude,
    'longitude': location.longitude,
    'recordedAt': location.recordedAt.toIso8601String(),
    if (location.speedMps != null) 'speedMps': location.speedMps,
    if (location.headingDeg != null) 'headingDeg': location.headingDeg,
    if (location.accuracyM != null) 'accuracyM': location.accuracyM,
    if (location.routeProgressM != null)
      'routeProgressM': location.routeProgressM,
    if (location.navigationState != null)
      'navigationState': location.navigationState,
    if (location.routeVersion != null) 'routeVersion': location.routeVersion,
  };

  Map<String, dynamic> _encodeRouteSummary(SosRouteSummary summary) => {
    'eventId': summary.eventId,
    'distanceM': summary.distanceM,
    'durationS': summary.durationS,
    'sosLocationRecordedAt': summary.sosLocationRecordedAt.toIso8601String(),
    'receiverLocationRecordedAt': summary.receiverLocationRecordedAt
        .toIso8601String(),
    'calculatedAt': summary.calculatedAt.toIso8601String(),
  };

  Map<String, dynamic> _encodeCachedRoute(CachedSosRoute route) => {
    'summary': _encodeRouteSummary(route.summary),
    'receiver': _encodeLocation(route.receiver),
    if (route.sender != null) 'sender': _encodeLocation(route.sender!),
    'requestedAt': route.requestedAt.toIso8601String(),
  };

  PendingSosAcknowledgement _decodePending(Map<String, dynamic> json) =>
      PendingSosAcknowledgement(
        rideId: json['rideId'] as String,
        eventId: json['eventId'] as String,
        memberId: json['memberId'] as String,
        acknowledgedAt: DateTime.parse(json['acknowledgedAt'] as String)
            .toUtc(),
        syncError: json['syncError'] as String?,
      );

  Map<String, dynamic> _encodePending(PendingSosAcknowledgement item) => {
    'rideId': item.rideId,
    'eventId': item.eventId,
    'memberId': item.memberId,
    'acknowledgedAt': item.acknowledgedAt.toIso8601String(),
    if (item.syncError != null) 'syncError': item.syncError,
  };

  CachedSosRoute _decodeCachedRoute(
    Map<String, dynamic> json,
  ) => CachedSosRoute(
    summary: SosRouteSummary.fromJson(json['summary'] as Map<String, dynamic>),
    receiver: RideLocationSnapshot.fromJson(
      json['receiver'] as Map<String, dynamic>,
    ),
    sender: json['sender'] == null
        ? null
        : RideLocationSnapshot.fromJson(json['sender'] as Map<String, dynamic>),
    requestedAt: DateTime.parse(json['requestedAt'] as String).toUtc(),
  );
}
