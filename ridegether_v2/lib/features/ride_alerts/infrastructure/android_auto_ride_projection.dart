import 'dart:async';
import 'dart:typed_data';

import 'package:google_navigation_flutter/google_navigation_flutter.dart';

import '../../group_riding/domain/rider_marker_state.dart';
import '../../group_riding/presentation/google_group_overlay_controller.dart';
import '../../ride_events/domain/ride_event.dart';
import '../application/ride_alert_coordinator.dart';
import '../application/ride_alert_platform.dart';

/// The car-surface operations the projection needs; kept minimal and
/// independent of [GoogleMapsAutoViewController] so it can be faked in tests.
abstract interface class AndroidAutoCarSurface {
  Future<void> sendCustomNavigationAutoEvent(String event, Object data);
  Future<void> animateCamera(CameraUpdate update);
}

class GoogleMapsAndroidAutoCarSurface implements AndroidAutoCarSurface {
  GoogleMapsAndroidAutoCarSurface(this._controller);

  final GoogleMapsAutoViewController _controller;

  @override
  Future<void> sendCustomNavigationAutoEvent(String event, Object data) =>
      _controller.sendCustomNavigationAutoEvent(event, data);

  @override
  Future<void> animateCamera(CameraUpdate update) =>
      _controller.animateCamera(update);
}

/// Display/control-only projection of ride alerts and rider markers onto the
/// Android Auto surface. Never calls [RideAlertPlatform] and never owns audio;
/// see docs/superpowers/specs/2026-09-21-android-auto-ride-alerts-design.md.
class AndroidAutoRideProjection {
  static const _markerImagePixelRatio = 8.0;

  AndroidAutoRideProjection({
    required this.coordinator,
    required this.carSurface,
    required this.markerMap,
    required this.render,
    this.myMemberId,
    this.navigationAudioMuted = false,
  });

  final RideAlertCoordinator coordinator;
  final AndroidAutoCarSurface carSurface;
  final GroupMarkerMap markerMap;
  final Future<ByteData> Function(RiderMarkerState state) render;
  final String? myMemberId;
  GoogleGroupOverlayController? _overlay;
  List<RiderMarkerState> _desiredMarkers = const [];
  final _projectedMessageIds = <String>{};
  bool _messageBaselinePending = true;
  final _names = <String, String>{};
  StreamSubscription<RideAlertState>? _statesSubscription;
  bool _attached = false;
  int _attachmentGeneration = 0;
  bool navigationAudioMuted;
  String? _activeAlertId;

  bool get isAttached => _attached;

  /// Idempotent. Immediately projects the current snapshot, then forwards
  /// future state changes while attached.
  Future<void> attach() async {
    if (_attached) return;
    _attached = true;
    _messageBaselinePending = true;
    final generation = ++_attachmentGeneration;
    final overlay = GoogleGroupOverlayController(
      map: markerMap,
      myMemberId: myMemberId,
      render: render,
      markerImagePixelRatio: _markerImagePixelRatio,
    );
    _overlay = overlay;
    await _applyDesiredMarkers(generation, overlay);
    if (!_isCurrentAttachment(generation, overlay)) return;
    await _sendForAttachment(
      'navigationAudioState',
      {'muted': navigationAudioMuted},
      generation,
      overlay,
    );
    if (!_isCurrentAttachment(generation, overlay)) return;
    await _project(coordinator.state, generation, overlay);
    if (!_isCurrentAttachment(generation, overlay)) return;
    _statesSubscription = coordinator.states.listen(
      (state) => unawaited(_project(state, generation, overlay)),
    );
  }

  /// Stops forwarding to the car; the coordinator/platform and phone
  /// presentation are entirely unaffected.
  Future<void> detach() async {
    _attached = false;
    _attachmentGeneration++;
    final subscription = _statesSubscription;
    _statesSubscription = null;
    final overlay = _overlay;
    _overlay = null;
    await subscription?.cancel();
    if (overlay != null) {
      try {
        await overlay.clear();
      } on Object {
        // The host can remove the map before sending its availability event.
      }
    }
  }

  Future<void> updateMarkers(List<RiderMarkerState> states) async {
    _desiredMarkers = List.unmodifiable(states);
    final overlay = _overlay;
    final generation = _attachmentGeneration;
    if (overlay != null && _isCurrentAttachment(generation, overlay)) {
      await _applyDesiredMarkers(generation, overlay);
    }
  }

  Future<void> _applyDesiredMarkers(
    int generation,
    GoogleGroupOverlayController overlay,
  ) async {
    if (!_isCurrentAttachment(generation, overlay)) return;
    try {
      await overlay.apply(_desiredMarkers);
    } on Object {
      // Desired state remains cached and is replayed for the next map surface.
    }
    if (!_isCurrentAttachment(generation, overlay)) {
      try {
        await overlay.clear();
      } on Object {
        // The detached host can remove the map before marker cleanup finishes.
      }
    }
  }

  Future<void> updateNavigationAudioMuted(bool muted) async {
    navigationAudioMuted = muted;
    final overlay = _overlay;
    final generation = _attachmentGeneration;
    if (overlay != null && _isCurrentAttachment(generation, overlay)) {
      await _sendForAttachment(
        'navigationAudioState',
        {'muted': muted},
        generation,
        overlay,
      );
    }
  }

  Future<void> updateMemberNames(Map<String, String> names) async {
    _names
      ..clear()
      ..addAll(names);
  }

  /// Matches the phone's own "View rider" camera move (zoom 16); never
  /// touches the group route or navigation destination.
  Future<void> focusRider(double latitude, double longitude) async {
    if (!_attached) return;
    try {
      await carSurface.animateCamera(
        CameraUpdate.newLatLngZoom(
          LatLng(latitude: latitude, longitude: longitude),
          16,
        ),
      );
    } on Object {
      // The host can remove its map before publishing the availability event.
    }
  }

  Future<void> _project(
    RideAlertState state,
    int generation,
    GoogleGroupOverlayController overlay,
  ) async {
    if (!_isCurrentAttachment(generation, overlay)) return;
    final messages = state.messages.toList(growable: false)
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final baselineOnly = _messageBaselinePending;
    _messageBaselinePending = false;
    final newRemoteMessages = <RideEvent>[];
    // Claim message IDs before the first await so overlapping state emissions
    // cannot project the same message or surface an older message last.
    for (final message in messages) {
      if (!_projectedMessageIds.add(message.id)) continue;
      if (message.memberId != coordinator.memberId) {
        newRemoteMessages.add(message);
      }
    }
    for (final alert in state.sos.values) {
      if (alert.resolved) {
        await _sendForAttachment(
          'resolveSos',
          {'eventId': alert.eventId},
          generation,
          overlay,
        );
        if (!_isCurrentAttachment(generation, overlay)) return;
      }
    }
    await _sendForAttachment(
      'syncMessages',
      {
        'messages': [
          for (final message in messages)
            {
              'eventId': message.id,
              'sender': message.memberId == coordinator.memberId
                  ? 'You'
                  : message.senderName ?? _names[message.memberId] ?? 'Rider',
              'text': rideEventDisplayText(message),
            },
        ],
      },
      generation,
      overlay,
    );
    if (!_isCurrentAttachment(generation, overlay)) return;
    final urgent = state.sos.values
        .where((alert) => alert.shouldAlarm)
        .firstOrNull;
    final current =
        urgent ??
        state.sos.values.where((alert) => !alert.resolved).firstOrNull;
    if (_activeAlertId != null && _activeAlertId != current?.eventId) {
      await _sendForAttachment(
        'resolveSos',
        {'eventId': _activeAlertId},
        generation,
        overlay,
      );
      if (!_isCurrentAttachment(generation, overlay)) return;
    }
    _activeAlertId = current?.eventId;
    if (current != null) {
      await _sendForAttachment(
        'showSos',
        _encodeSos(current),
        generation,
        overlay,
      );
      return;
    }
    if (baselineOnly || newRemoteMessages.isEmpty) return;
    final message = newRemoteMessages.last;
    final sent = await _sendForAttachment(
      'showMessage',
      {
        'eventId': message.id,
        'sender': _names[message.memberId] ?? 'Rider',
        'text': rideEventDisplayText(message),
      },
      generation,
      overlay,
    );
    if (!sent) _projectedMessageIds.remove(message.id);
  }

  bool _isCurrentAttachment(
    int generation,
    GoogleGroupOverlayController overlay,
  ) =>
      _attached &&
      generation == _attachmentGeneration &&
      identical(_overlay, overlay);

  Future<bool> _sendForAttachment(
    String event,
    Object data,
    int generation,
    GoogleGroupOverlayController overlay,
  ) async {
    if (!_isCurrentAttachment(generation, overlay)) return false;
    try {
      await carSurface.sendCustomNavigationAutoEvent(event, data);
      return true;
    } on Object {
      // Best-effort: the car surface may have just detached mid-send.
      return false;
    }
  }

  Map<String, Object?> _encodeSos(SosAlertPresentation alert) => {
    'eventId': alert.eventId,
    'senderName': alert.senderName,
    'isOwn': alert.isOwn,
    'acknowledged': alert.acknowledged,
    'pendingSync': alert.pendingSync,
    'locationLabel': alert.locationLabel,
    'routeLabel': alert.routeLabel,
    'syncError': alert.syncError,
  };

  Future<void> dispose() async {
    await detach();
  }
}
