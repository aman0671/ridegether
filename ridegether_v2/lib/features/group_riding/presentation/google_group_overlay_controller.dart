import 'dart:async';
import 'dart:typed_data';

import 'package:google_navigation_flutter/google_navigation_flutter.dart';
import 'package:google_navigation_flutter/google_navigation_flutter.dart'
    as navigation;

import '../data/realtime_ride_channel.dart';
import '../domain/rider_marker_state.dart';

abstract interface class GroupMarkerMap {
  Future<List<Marker>> addMarkers(List<MarkerOptions> options);
  Future<List<Marker>> updateMarkers(List<Marker> markers);
  Future<void> removeMarkers(List<Marker> markers);
  Future<ImageDescriptor> registerImage(ByteData image);
  Future<void> unregisterImage(ImageDescriptor image);
}

class GoogleNavigationGroupMarkerMap implements GroupMarkerMap {
  GoogleNavigationGroupMarkerMap(this._controller);

  final GoogleNavigationViewController _controller;

  @override
  Future<List<Marker>> addMarkers(List<MarkerOptions> options) async =>
      (await _controller.addMarkers(options)).whereType<Marker>().toList();

  @override
  Future<List<Marker>> updateMarkers(List<Marker> markers) async =>
      (await _controller.updateMarkers(markers)).whereType<Marker>().toList();

  @override
  Future<void> removeMarkers(List<Marker> markers) =>
      _controller.removeMarkers(markers);

  @override
  Future<ImageDescriptor> registerImage(ByteData image) =>
      registerBitmapImage(bitmap: image);

  @override
  Future<void> unregisterImage(ImageDescriptor image) =>
      navigation.unregisterImage(image);
}

/// Owns registered bitmap images and exactly one native marker for each rider.
class GoogleGroupOverlayController {
  GoogleGroupOverlayController({
    required this.map,
    required this.render,
    this.myMemberId,
    DateTime Function()? now,
    PeriodicTimerFactory? timerFactory,
  }) : _now = now ?? DateTime.now,
       _timerFactory = timerFactory ?? Timer.periodic;

  static const _animationDuration = Duration(milliseconds: 750);
  static const _animationTick = Duration(milliseconds: 100);

  final GroupMarkerMap map;
  final Future<ByteData> Function(RiderMarkerState state) render;
  final String? myMemberId;
  final DateTime Function() _now;
  final PeriodicTimerFactory _timerFactory;
  final _markers = <String, Marker>{};
  final _images = <String, ImageDescriptor>{};
  final _states = <String, RiderMarkerState>{};
  Timer? _animationTimer;
  DateTime? _animationStartedAt;
  Map<String, RiderMarkerState>? _animationStarts;
  Map<String, RiderMarkerState>? _animationTargets;
  bool _cleared = false;

  Future<void> apply(List<RiderMarkerState> states) async {
    if (_cleared) return;
    final desired = {
      for (final state in states)
        if (state.memberId != myMemberId) state.memberId: state,
    };
    final removed = _markers.keys
        .where((id) => !desired.containsKey(id))
        .toList();
    if (removed.isNotEmpty) await _remove(removed);

    for (final entry in desired.entries) {
      final existing = _markers[entry.key];
      if (existing == null) {
        final bitmap = await render(entry.value);
        if (_cleared) return;
        final image = await map.registerImage(bitmap);
        if (_cleared) {
          await map.unregisterImage(image);
          return;
        }
        final added = await map.addMarkers([_options(entry.value, image)]);
        if (_cleared) {
          if (added.isNotEmpty) await map.removeMarkers(added);
          await map.unregisterImage(image);
          return;
        }
        if (added.length != 1) {
          await map.unregisterImage(image);
          throw StateError('The native map did not add a rider marker.');
        }
        _markers[entry.key] = added.single;
        _images[entry.key] = image;
        _states[entry.key] = entry.value;
      }
    }

    final moved = <String, RiderMarkerState>{
      for (final entry in desired.entries)
        if (_states[entry.key] case final previous?)
          if (previous.latitude != entry.value.latitude ||
              previous.longitude != entry.value.longitude)
            entry.key: entry.value,
    };
    if (moved.isNotEmpty) {
      _animationStarts = {for (final id in moved.keys) id: _states[id]!};
      _animationTargets = moved;
      _animationStartedAt = _now();
      _animationTimer?.cancel();
      _animationTimer = _timerFactory(
        _animationTick,
        (_) => unawaited(_animate()),
      );
      await _animate();
    }
    for (final entry in desired.entries) {
      if (!moved.containsKey(entry.key)) _states[entry.key] = entry.value;
    }
  }

  MarkerOptions _options(RiderMarkerState state, ImageDescriptor image) =>
      MarkerOptions(
        position: LatLng(latitude: state.latitude, longitude: state.longitude),
        rotation: state.headingDeg ?? 0,
        icon: image,
        anchor: const MarkerAnchor(u: 0.5, v: 0.5),
        zIndex: 10,
      );

  Future<void> _animate() async {
    final startedAt = _animationStartedAt;
    final starts = _animationStarts;
    final targets = _animationTargets;
    if (_cleared || startedAt == null || starts == null || targets == null) {
      return;
    }
    final progress =
        (_now().difference(startedAt).inMilliseconds /
                _animationDuration.inMilliseconds)
            .clamp(0.0, 1.0);
    final updates = <Marker>[];
    for (final entry in targets.entries) {
      final marker = _markers[entry.key];
      final start = starts[entry.key];
      if (marker == null || start == null) {
        continue;
      }
      final target = entry.value;
      final latitude =
          start.latitude + (target.latitude - start.latitude) * progress;
      final longitude =
          start.longitude + (target.longitude - start.longitude) * progress;
      updates.add(
        marker.copyWith(
          options: marker.options.copyWith(
            position: LatLng(latitude: latitude, longitude: longitude),
            rotation: target.headingDeg ?? marker.options.rotation,
          ),
        ),
      );
    }
    if (updates.isNotEmpty) {
      final updated = await map.updateMarkers(updates);
      if (_cleared) {
        if (updated.isNotEmpty) await map.removeMarkers(updated);
        return;
      }
      for (final marker in updated) {
        final id = _markers.entries
            .where((entry) => entry.value.markerId == marker.markerId)
            .map((entry) => entry.key)
            .firstOrNull;
        if (id != null) {
          _markers[id] = marker;
        }
      }
    }
    if (progress >= 1) {
      _animationTimer?.cancel();
      _animationTimer = null;
      _states.addAll(targets);
      _animationStarts = null;
      _animationTargets = null;
      _animationStartedAt = null;
    }
  }

  Future<void> _remove(List<String> ids) async {
    for (final id in ids) {
      _animationStarts?.remove(id);
      _animationTargets?.remove(id);
    }
    if (_animationTargets?.isEmpty ?? false) {
      _animationTimer?.cancel();
      _animationTimer = null;
      _animationStarts = null;
      _animationTargets = null;
      _animationStartedAt = null;
    }
    final markers = ids
        .map((id) => _markers.remove(id))
        .whereType<Marker>()
        .toList();
    if (markers.isNotEmpty) {
      await map.removeMarkers(markers);
    }
    for (final id in ids) {
      _states.remove(id);
      final image = _images.remove(id);
      if (image != null) await map.unregisterImage(image);
    }
  }

  Future<void> clear() async {
    if (_cleared) return;
    _cleared = true;
    _animationTimer?.cancel();
    _animationTimer = null;
    await _remove(_markers.keys.toList());
  }
}

extension on Iterable<String> {
  String? get firstOrNull => isEmpty ? null : first;
}
