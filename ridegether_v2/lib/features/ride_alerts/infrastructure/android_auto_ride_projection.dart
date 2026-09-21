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
  AndroidAutoRideProjection({
    required this.coordinator,
    required this.carSurface,
    required GroupMarkerMap markerMap,
    required Future<ByteData> Function(RiderMarkerState state) render,
    String? myMemberId,
  }) : _overlay = GoogleGroupOverlayController(
         map: markerMap,
         myMemberId: myMemberId,
         render: render,
       );

  final RideAlertCoordinator coordinator;
  final AndroidAutoCarSurface carSurface;
  final GoogleGroupOverlayController _overlay;
  final _projectedMessageIds = <String>{};
  final _names = <String, String>{};
  StreamSubscription<RideAlertState>? _statesSubscription;
  bool _attached = false;

  bool get isAttached => _attached;

  /// Idempotent. Immediately projects the current snapshot, then forwards
  /// future state changes while attached.
  Future<void> attach() async {
    if (_attached) return;
    _attached = true;
    await _project(coordinator.state);
    _statesSubscription = coordinator.states.listen(
      (state) => unawaited(_project(state)),
    );
  }

  /// Stops forwarding to the car; the coordinator/platform and phone
  /// presentation are entirely unaffected.
  Future<void> detach() async {
    _attached = false;
    await _statesSubscription?.cancel();
    _statesSubscription = null;
  }

  Future<void> updateMarkers(List<RiderMarkerState> states) =>
      _overlay.apply(states);

  Future<void> updateMemberNames(Map<String, String> names) async {
    _names
      ..clear()
      ..addAll(names);
  }

  /// Matches the phone's own "View rider" camera move (zoom 16); never
  /// touches the group route or navigation destination.
  Future<void> focusRider(double latitude, double longitude) => carSurface
      .animateCamera(
        CameraUpdate.newLatLngZoom(
          LatLng(latitude: latitude, longitude: longitude),
          16,
        ),
      )
      .catchError((Object error) {});

  Future<void> _project(RideAlertState state) async {
    for (final alert in state.sos.values) {
      if (alert.resolved) {
        await _send('resolveSos', {'eventId': alert.eventId});
      } else {
        await _send('showSos', _encodeSos(alert));
      }
    }
    for (final message in state.messages) {
      if (message.memberId == coordinator.memberId) continue;
      if (!_projectedMessageIds.add(message.id)) continue;
      await _send('showMessage', {
        'eventId': message.id,
        'sender': _names[message.memberId] ?? 'Rider',
        'text': rideEventDisplayText(message),
      });
    }
  }

  Future<void> _send(String event, Object data) async {
    try {
      await carSurface.sendCustomNavigationAutoEvent(event, data);
    } on Object {
      // Best-effort: the car surface may have just detached mid-send.
    }
  }

  Map<String, Object?> _encodeSos(SosAlertPresentation alert) => {
    'eventId': alert.eventId,
    'senderName': alert.senderName,
    'acknowledged': alert.acknowledged,
    'pendingSync': alert.pendingSync,
    'locationLabel': alert.locationLabel,
    'routeLabel': alert.routeLabel,
  };

  Future<void> dispose() async {
    await detach();
    await _overlay.clear();
  }
}
