import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_navigation_flutter/google_navigation_flutter.dart';
import 'package:ridegether_v2/features/group_riding/domain/rider_marker_state.dart';
import 'package:ridegether_v2/features/group_riding/presentation/google_group_overlay_controller.dart';

void main() {
  RiderMarkerState marker(String memberId, double latitude) => RiderMarkerState(
    memberId: memberId,
    displayName: 'Rider $memberId',
    avatarPath: null,
    latitude: latitude,
    longitude: 77,
    recordedAt: DateTime.utc(2026, 9, 18, 12),
    freshness: RiderFreshness.live,
  );

  test(
    'keeps one native marker per remote member and removes departed members',
    () async {
      var now = DateTime.utc(2026, 9, 18, 12);
      final timers = _FakeTimers();
      final map = _FakeMap();
      final overlay = GoogleGroupOverlayController(
        map: map,
        render: (state) async =>
            ByteData.sublistView(Uint8List.fromList([1, 2, 3])),
        now: () => now,
        timerFactory: timers.create,
      );

      await overlay.apply([marker('other', 12)]);
      await overlay.apply([marker('other', 13)]);

      expect(map.added, hasLength(1));
      expect(map.updated, hasLength(1));
      expect(map.updated.single.markerId, map.added.single.markerId);
      expect(map.updated.single.options.position.latitude, 12);

      now = now.add(const Duration(milliseconds: 375));
      timers.timer.fire();
      await Future<void>.delayed(Duration.zero);
      expect(map.updated.last.markerId, map.added.single.markerId);
      expect(map.updated.last.options.position.latitude, 12.5);

      now = now.add(const Duration(seconds: 2));
      timers.timer.fire();
      await Future<void>.delayed(Duration.zero);
      expect(map.updated.last.options.position.latitude, 13);
      expect(timers.timer.isActive, isFalse);

      await overlay.apply([]);
      expect(map.removed.single.markerId, map.added.single.markerId);
      expect(map.unregistered, hasLength(1));
    },
  );

  test(
    'removing an animating rider cancels the unused animation timer',
    () async {
      final timers = _FakeTimers();
      final map = _FakeMap();
      final overlay = GoogleGroupOverlayController(
        map: map,
        render: (state) async =>
            ByteData.sublistView(Uint8List.fromList([1, 2, 3])),
        now: () => DateTime.utc(2026, 9, 18, 12),
        timerFactory: timers.create,
      );

      await overlay.apply([marker('other', 12)]);
      await overlay.apply([marker('other', 13)]);
      expect(timers.timer.isActive, isTrue);

      await overlay.apply([]);

      expect(timers.timer.isActive, isFalse);
    },
  );

  test('clear prevents an in-flight render from adding a marker', () async {
    final renderStarted = Completer<void>();
    final renderResult = Completer<ByteData>();
    final map = _FakeMap();
    final overlay = GoogleGroupOverlayController(
      map: map,
      render: (state) {
        renderStarted.complete();
        return renderResult.future;
      },
    );

    final apply = overlay.apply([marker('other', 12)]);
    await renderStarted.future;
    await overlay.clear();
    renderResult.complete(ByteData.sublistView(Uint8List.fromList([1, 2, 3])));
    await apply;

    expect(map.added, isEmpty);
  });

  test(
    'never sends current member markers and clear unregisters all images',
    () async {
      final map = _FakeMap();
      final overlay = GoogleGroupOverlayController(
        map: map,
        myMemberId: 'me',
        render: (state) async =>
            ByteData.sublistView(Uint8List.fromList([1, 2, 3])),
      );

      await overlay.apply([marker('me', 12), marker('other', 13)]);
      await overlay.clear();

      expect(map.added, hasLength(1));
      expect(map.removed, hasLength(1));
      expect(map.unregistered, hasLength(1));
    },
  );
}

class _FakeMap implements GroupMarkerMap {
  final added = <Marker>[];
  final updated = <Marker>[];
  final removed = <Marker>[];
  final unregistered = <ImageDescriptor>[];
  var _nextId = 0;

  @override
  Future<List<Marker>> addMarkers(List<MarkerOptions> options) async {
    final markers = options
        .map(
          (option) => Marker(markerId: 'native-${_nextId++}', options: option),
        )
        .toList();
    added.addAll(markers);
    return markers;
  }

  @override
  Future<ImageDescriptor> registerImage(ByteData image) async =>
      ImageDescriptor(registeredImageId: 'image-${_nextId++}');

  @override
  Future<void> removeMarkers(List<Marker> markers) async =>
      removed.addAll(markers);

  @override
  Future<void> unregisterImage(ImageDescriptor image) async =>
      unregistered.add(image);

  @override
  Future<List<Marker>> updateMarkers(List<Marker> markers) async {
    updated.addAll(markers);
    return markers;
  }
}

class _FakeTimers {
  late final _FakeTimer timer;

  Timer create(Duration interval, void Function(Timer) callback) {
    timer = _FakeTimer(interval, callback);
    return timer;
  }
}

class _FakeTimer implements Timer {
  _FakeTimer(this.interval, this._callback);

  final Duration interval;
  final void Function(Timer) _callback;
  var _isActive = true;

  @override
  bool get isActive => _isActive;

  @override
  int get tick => 0;

  @override
  void cancel() => _isActive = false;

  void fire() {
    if (_isActive) _callback(this);
  }
}
