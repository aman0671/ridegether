import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart' show PlatformException;
import 'package:google_navigation_flutter/google_navigation_flutter.dart';
import 'package:google_navigation_flutter/google_navigation_flutter.dart'
    as navigation;

import '../data/realtime_ride_channel.dart';
import '../domain/rider_marker_state.dart';

abstract interface class GroupMarkerMap {
  Future<List<Marker>> addMarkers(List<MarkerOptions> options);
  Future<List<Marker>> updateMarkers(List<Marker> markers);
  Future<void> removeMarkers(List<Marker> markers);
  Future<ImageDescriptor> registerImage(
    ByteData image, {
    required double imagePixelRatio,
  });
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
  Future<void> removeMarkers(List<Marker> markers) async {
    try {
      await _controller.removeMarkers(markers);
    } on PlatformException catch (error) {
      if (error.code != 'viewNotFound') rethrow;
    }
  }

  @override
  Future<ImageDescriptor> registerImage(
    ByteData image, {
    required double imagePixelRatio,
  }) => registerBitmapImage(bitmap: image, imagePixelRatio: imagePixelRatio);

  @override
  Future<void> unregisterImage(ImageDescriptor image) =>
      navigation.unregisterImage(image);
}

/// Projects rider markers onto the Android Auto/CarPlay map. Image registration is
/// global to the plugin, so it reuses the same `registerBitmapImage`/`unregisterImage`
/// calls as the phone map; only marker add/update/remove target the auto surface.
class GoogleAutoGroupMarkerMap implements GroupMarkerMap {
  GoogleAutoGroupMarkerMap(this._controller);

  final GoogleMapsAutoViewController _controller;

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
  Future<ImageDescriptor> registerImage(
    ByteData image, {
    required double imagePixelRatio,
  }) => registerBitmapImage(bitmap: image, imagePixelRatio: imagePixelRatio);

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
    this.markerImagePixelRatio = 2.0,
    DateTime Function()? now,
    PeriodicTimerFactory? timerFactory,
  }) : assert(markerImagePixelRatio > 0),
       _now = now ?? DateTime.now,
       _timerFactory = timerFactory ?? Timer.periodic;

  static const _animationDuration = Duration(milliseconds: 750);
  static const _animationTick = Duration(milliseconds: 100);
  final GroupMarkerMap map;
  final Future<ByteData> Function(RiderMarkerState state) render;
  final String? myMemberId;
  final double markerImagePixelRatio;
  final DateTime Function() _now;
  final PeriodicTimerFactory _timerFactory;
  final _markers = <String, Marker>{};
  final _images = <String, ImageDescriptor>{};
  final _retiredImages = <ImageDescriptor>{};
  final _states = <String, RiderMarkerState>{};
  Future<void> _operations = Future.value();
  Future<void>? _clearFuture;
  int _revision = 0;
  int _animationGeneration = 0;
  Timer? _animationTimer;
  DateTime? _animationStartedAt;
  Map<String, LatLng>? _animationStarts;
  Map<String, RiderMarkerState>? _animationTargets;
  bool _cleared = false;

  Future<void> apply(List<RiderMarkerState> states) {
    if (_cleared) return Future.value();
    final revision = ++_revision;
    final desired = {
      for (final state in states)
        if (state.memberId != myMemberId) state.memberId: state,
    };
    return _schedule(() => _apply(revision, desired));
  }

  Future<void> _apply(
    int revision,
    Map<String, RiderMarkerState> desired,
  ) async {
    if (!_isCurrent(revision)) return;
    _cancelAnimation();
    await _retryRetiredImages();
    if (!_isCurrent(revision)) return;

    final ownedIds = {..._markers.keys, ..._images.keys};
    final removed = ownedIds.where((id) => !desired.containsKey(id)).toList();
    if (removed.isNotEmpty) await _remove(removed);
    if (!_isCurrent(revision)) return;

    final moved = <String, RiderMarkerState>{};

    for (final entry in desired.entries) {
      if (!_isCurrent(revision)) return;
      final existing = _markers[entry.key];
      if (existing == null) {
        await _removeOrphanImage(entry.key);
        if (!_isCurrent(revision)) return;
        await _add(revision, entry.value);
      } else if (_appearanceChanged(_states[entry.key], entry.value)) {
        await _replaceAppearance(revision, entry.value, existing);
      }
      if (!_isCurrent(revision)) return;
      final marker = _markers[entry.key];
      if (marker == null) continue;
      final position = marker.options.position;
      if (position.latitude != entry.value.latitude ||
          position.longitude != entry.value.longitude) {
        moved[entry.key] = entry.value;
      } else if (marker.options.rotation != (entry.value.headingDeg ?? 0)) {
        await _updateHeading(revision, entry.value, marker);
      }
      _states[entry.key] = entry.value;
    }
    if (!_isCurrent(revision)) return;
    if (moved.isNotEmpty) {
      await _startAnimation(revision, moved);
    }
  }

  Future<void> _add(int revision, RiderMarkerState state) async {
    final bitmap = await render(state);
    if (!_isCurrent(revision)) return;
    final image = await map.registerImage(
      bitmap,
      imagePixelRatio: markerImagePixelRatio,
    );
    if (!_isCurrent(revision)) {
      await map.unregisterImage(image);
      return;
    }
    late final List<Marker> added;
    try {
      added = await map.addMarkers([_options(state, image)]);
    } on Object {
      await map.unregisterImage(image);
      rethrow;
    }
    if (added.length != 1) {
      if (added.isNotEmpty) await map.removeMarkers(added);
      await map.unregisterImage(image);
      throw StateError('The native map did not add a rider marker.');
    }
    if (!_isCurrent(revision)) {
      await _discardAdded(state, added.single, image);
      return;
    }
    _markers[state.memberId] = added.single;
    _images[state.memberId] = image;
    _states[state.memberId] = state;
  }

  Future<void> _discardAdded(
    RiderMarkerState state,
    Marker marker,
    ImageDescriptor image,
  ) async {
    try {
      await map.removeMarkers([marker]);
    } on Object {
      _markers[state.memberId] = marker;
      _images[state.memberId] = image;
      _states[state.memberId] = state;
      rethrow;
    }
    try {
      await map.unregisterImage(image);
    } on Object {
      _images[state.memberId] = image;
      rethrow;
    }
  }

  Future<void> _replaceAppearance(
    int revision,
    RiderMarkerState state,
    Marker existing,
  ) async {
    final bitmap = await render(state);
    if (!_isCurrent(revision)) return;
    final image = await map.registerImage(
      bitmap,
      imagePixelRatio: markerImagePixelRatio,
    );
    if (!_isCurrent(revision)) {
      await map.unregisterImage(image);
      return;
    }
    late final List<Marker> updated;
    try {
      updated = await map.updateMarkers([
        existing.copyWith(
          options: existing.options.copyWith(
            icon: image,
            rotation: state.headingDeg ?? 0,
          ),
        ),
      ]);
    } on Object {
      await map.unregisterImage(image);
      rethrow;
    }
    if (updated.length != 1 || updated.single.markerId != existing.markerId) {
      await map.unregisterImage(image);
      throw StateError('The native map did not update a rider marker.');
    }
    if (!_isCurrent(revision)) {
      await map.updateMarkers([existing]);
      await map.unregisterImage(image);
      return;
    }
    final oldImage = _images[state.memberId];
    _markers[state.memberId] = updated.single;
    _images[state.memberId] = image;
    if (oldImage != null) {
      try {
        await map.unregisterImage(oldImage);
      } on Object {
        _retiredImages.add(oldImage);
      }
    }
  }

  Future<void> _updateHeading(
    int revision,
    RiderMarkerState state,
    Marker existing,
  ) async {
    final updated = await map.updateMarkers([
      existing.copyWith(
        options: existing.options.copyWith(rotation: state.headingDeg ?? 0),
      ),
    ]);
    if (updated.length != 1 || updated.single.markerId != existing.markerId) {
      throw StateError('The native map did not update a rider marker.');
    }
    _reconcileOwnedMarkers(updated);
    if (!_isCurrent(revision)) return;
  }

  MarkerOptions _options(RiderMarkerState state, ImageDescriptor image) =>
      MarkerOptions(
        position: LatLng(latitude: state.latitude, longitude: state.longitude),
        rotation: state.headingDeg ?? 0,
        icon: image,
        anchor: const MarkerAnchor(u: 0.5, v: 0.5),
        zIndex: 10,
      );

  bool _appearanceChanged(RiderMarkerState? previous, RiderMarkerState next) =>
      previous == null ||
      previous.displayName != next.displayName ||
      previous.avatarPath != next.avatarPath ||
      previous.freshness != next.freshness ||
      previous.isSos != next.isSos;

  Future<void> _startAnimation(
    int revision,
    Map<String, RiderMarkerState> targets,
  ) async {
    final generation = ++_animationGeneration;
    _animationStarts = {
      for (final id in targets.keys) id: _markers[id]!.options.position,
    };
    _animationTargets = targets;
    _animationStartedAt = _now();
    _animationTimer = _timerFactory(
      _animationTick,
      (_) => unawaited(_schedule(() => _animate(revision, generation))),
    );
    await _animate(revision, generation);
  }

  Future<void> _animate(int revision, int generation) async {
    if (!_isAnimationCurrent(revision, generation)) return;
    final startedAt = _animationStartedAt;
    final starts = _animationStarts;
    final targets = _animationTargets;
    if (startedAt == null || starts == null || targets == null) {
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
      _reconcileOwnedMarkers(updated);
      if (!_isAnimationCurrent(revision, generation)) return;
    }
    if (progress >= 1 && _isAnimationCurrent(revision, generation)) {
      _animationTimer?.cancel();
      _animationTimer = null;
      _animationStarts = null;
      _animationTargets = null;
      _animationStartedAt = null;
      _animationGeneration++;
    }
  }

  Future<void> _remove(List<String> ids) async {
    for (final id in ids) {
      final marker = _markers[id];
      if (marker != null) {
        await map.removeMarkers([marker]);
        _markers.remove(id);
        _states.remove(id);
      }
      await _removeOrphanImage(id);
    }
  }

  void _reconcileOwnedMarkers(List<Marker> markers) {
    for (final marker in markers) {
      final id = _markers.entries
          .where((entry) => entry.value.markerId == marker.markerId)
          .map((entry) => entry.key)
          .firstOrNull;
      if (id != null) _markers[id] = marker;
    }
  }

  Future<void> _removeOrphanImage(String id) async {
    final image = _images[id];
    if (image == null) return;
    await map.unregisterImage(image);
    _images.remove(id);
  }

  Future<void> _retryRetiredImages() async {
    for (final image in _retiredImages.toList()) {
      try {
        await map.unregisterImage(image);
        _retiredImages.remove(image);
      } on Object {
        // Retain ownership and retry on the next serialized operation.
      }
    }
  }

  void _cancelAnimation() {
    _animationGeneration++;
    _animationTimer?.cancel();
    _animationTimer = null;
    _animationStarts = null;
    _animationTargets = null;
    _animationStartedAt = null;
  }

  bool _isCurrent(int revision) => !_cleared && revision == _revision;

  bool _isAnimationCurrent(int revision, int generation) =>
      _isCurrent(revision) && generation == _animationGeneration;

  Future<void> _schedule(Future<void> Function() action) {
    final result = _operations.then((_) => action());
    _operations = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  Future<void> clear() {
    final pending = _clearFuture;
    if (pending != null) return pending;
    _cleared = true;
    _revision++;
    _cancelAnimation();
    late final Future<void> clear;
    clear =
        _schedule(() async {
          await _remove({..._markers.keys, ..._images.keys}.toList());
          await _retryRetiredImages();
        }).whenComplete(() {
          if (identical(_clearFuture, clear)) _clearFuture = null;
        });
    _clearFuture = clear;
    return clear;
  }
}

extension on Iterable<String> {
  String? get firstOrNull => isEmpty ? null : first;
}
