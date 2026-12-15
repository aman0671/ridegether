import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:google_navigation_flutter/google_navigation_flutter.dart';
import 'package:ridegether_v2/features/group_riding/domain/rider_marker_state.dart';
import 'package:ridegether_v2/features/group_riding/presentation/google_group_overlay_controller.dart';

void main() {
  test('phone map cleanup ignores only a disposed native view', () async {
    final disposedMap = GoogleNavigationGroupMarkerMap(
      _FailingNavigationViewController('viewNotFound'),
    );
    await disposedMap.removeMarkers([]);

    final failingMap = GoogleNavigationGroupMarkerMap(
      _FailingNavigationViewController('otherFailure'),
    );
    await expectLater(
      failingMap.removeMarkers([]),
      throwsA(isA<PlatformException>()),
    );
  });

  RiderMarkerState marker(
    String memberId,
    double latitude, {
    RiderFreshness freshness = RiderFreshness.live,
    double? headingDeg,
  }) => RiderMarkerState(
    memberId: memberId,
    displayName: 'Rider $memberId',
    avatarPath: null,
    latitude: latitude,
    longitude: 77,
    headingDeg: headingDeg,
    recordedAt: DateTime.utc(2026, 9, 18, 12),
    freshness: freshness,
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
      expect(map.registeredPixelRatios, [2.0]);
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

  test(
    'freshness changes replace the icon on the same native marker',
    () async {
      final map = _FakeMap();
      final overlay = GoogleGroupOverlayController(
        map: map,
        render: (state) async =>
            ByteData.sublistView(Uint8List.fromList([state.freshness.index])),
      );

      await overlay.apply([marker('other', 12)]);
      final nativeId = map.added.single.markerId;
      final liveIcon = map.added.single.options.icon;
      await overlay.apply([
        marker('other', 12, freshness: RiderFreshness.delayed),
      ]);

      expect(map.added, hasLength(1));
      expect(map.registered, hasLength(2));
      expect(map.updated, hasLength(1));
      expect(map.updated.single.markerId, nativeId);
      expect(map.updated.single.options.icon, isNot(liveIcon));
      expect(map.unregistered, [liveIcon]);
    },
  );

  test(
    'custom marker pixel ratio applies to initial and replacement images',
    () async {
      final map = _FakeMap();
      final overlay = GoogleGroupOverlayController(
        map: map,
        render: (state) async =>
            ByteData.sublistView(Uint8List.fromList([state.freshness.index])),
        markerImagePixelRatio: 3.0,
      );

      await overlay.apply([marker('other', 12)]);
      await overlay.apply([
        marker('other', 12, freshness: RiderFreshness.delayed),
      ]);

      expect(map.registeredPixelRatios, [3.0, 3.0]);
    },
  );

  test('rejects a non-positive marker pixel ratio', () {
    expect(
      () => GoogleGroupOverlayController(
        map: _FakeMap(),
        render: (state) async => ByteData(0),
        markerImagePixelRatio: 0,
      ),
      throwsA(isA<AssertionError>()),
    );
  });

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
    final clear = overlay.clear();
    renderResult.complete(ByteData.sublistView(Uint8List.fromList([1, 2, 3])));
    await Future.wait([apply, clear]);

    expect(map.added, isEmpty);
  });

  test('a newer empty apply cleans up an add already in flight', () async {
    final addStarted = Completer<void>();
    final releaseAdd = Completer<void>();
    final map = _FakeMap(addStarted: addStarted, addGate: releaseAdd.future);
    final overlay = GoogleGroupOverlayController(
      map: map,
      render: (state) async =>
          ByteData.sublistView(Uint8List.fromList([1, 2, 3])),
    );

    final add = overlay.apply([marker('other', 12)]);
    await addStarted.future;
    final remove = overlay.apply([]);
    releaseAdd.complete();
    await Future.wait([add, remove]);

    expect(map.activeMarkers, isEmpty);
    expect(map.activeImages, isEmpty);
  });

  test('two concurrent adds for one member create one native marker', () async {
    final renderStarted = Completer<void>();
    final releaseRender = Completer<void>();
    var renderCount = 0;
    final map = _FakeMap();
    final overlay = GoogleGroupOverlayController(
      map: map,
      render: (state) async {
        renderCount++;
        if (renderCount == 1) {
          renderStarted.complete();
          await releaseRender.future;
        }
        return ByteData.sublistView(
          Uint8List.fromList([state.freshness.index]),
        );
      },
    );

    final first = overlay.apply([marker('other', 12)]);
    await renderStarted.future;
    final second = overlay.apply([
      marker('other', 12, freshness: RiderFreshness.delayed),
    ]);
    releaseRender.complete();
    await Future.wait([first, second]);

    expect(map.added, hasLength(1));
    expect(map.registered, hasLength(1));
    expect(map.activeMarkers, hasLength(1));
    expect(map.activeImages, hasLength(1));
  });

  test('a newer empty apply supersedes an in-flight registration', () async {
    final registerStarted = Completer<void>();
    final releaseRegister = Completer<void>();
    final map = _FakeMap(
      registerStarted: registerStarted,
      registerGate: releaseRegister.future,
    );
    final overlay = GoogleGroupOverlayController(
      map: map,
      render: (state) async =>
          ByteData.sublistView(Uint8List.fromList([1, 2, 3])),
    );

    final add = overlay.apply([marker('other', 12)]);
    await registerStarted.future;
    final remove = overlay.apply([]);
    releaseRegister.complete();
    await Future.wait([add, remove]);

    expect(map.added, isEmpty);
    expect(map.activeMarkers, isEmpty);
    expect(map.activeImages, isEmpty);
  });

  test(
    'an add failure unregisters its image and permits a clean retry',
    () async {
      final map = _FakeMap(addFailures: 1);
      final overlay = GoogleGroupOverlayController(
        map: map,
        render: (state) async =>
            ByteData.sublistView(Uint8List.fromList([1, 2, 3])),
      );

      await expectLater(
        overlay.apply([marker('other', 12)]),
        throwsA(isA<StateError>()),
      );
      expect(map.activeMarkers, isEmpty);
      expect(map.activeImages, isEmpty);
      expect(map.unregistered, hasLength(1));

      await overlay.apply([marker('other', 12)]);
      expect(map.added, hasLength(1));
      expect(map.activeMarkers, hasLength(1));
    },
  );

  test(
    'a register failure leaves no ownership and permits a clean retry',
    () async {
      final map = _FakeMap(registerFailures: 1);
      final overlay = GoogleGroupOverlayController(
        map: map,
        render: (state) async =>
            ByteData.sublistView(Uint8List.fromList([1, 2, 3])),
      );

      await expectLater(
        overlay.apply([marker('other', 12)]),
        throwsA(isA<StateError>()),
      );
      expect(map.activeMarkers, isEmpty);
      expect(map.activeImages, isEmpty);

      await overlay.apply([marker('other', 12)]);
      expect(map.added, hasLength(1));
      expect(map.activeMarkers, hasLength(1));
    },
  );

  test(
    'a remove failure retains ownership for retry without duplicate add',
    () async {
      final map = _FakeMap();
      final overlay = GoogleGroupOverlayController(
        map: map,
        render: (state) async =>
            ByteData.sublistView(Uint8List.fromList([1, 2, 3])),
      );
      await overlay.apply([marker('other', 12)]);
      map.removeFailures = 1;

      await expectLater(overlay.apply([]), throwsA(isA<StateError>()));
      expect(map.activeMarkers, hasLength(1));
      expect(map.activeImages, hasLength(1));

      await overlay.apply([marker('other', 12)]);
      expect(map.added, hasLength(1));

      await overlay.apply([]);
      expect(map.activeMarkers, isEmpty);
      expect(map.activeImages, isEmpty);
    },
  );

  test(
    'an old animation generation cannot cancel or commit over a newer one',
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

      now = now.add(const Duration(seconds: 1));
      final oldUpdateStarted = Completer<void>();
      final releaseOldUpdate = Completer<void>();
      map.pauseNextUpdate(oldUpdateStarted, releaseOldUpdate.future);
      timers.timer.fire();
      await oldUpdateStarted.future;

      final newer = overlay.apply([marker('other', 14)]);
      releaseOldUpdate.complete();
      await newer;

      expect(map.maxConcurrentUpdates, 1);
      expect(timers.timers.first.isActive, isFalse);
      expect(timers.timer.isActive, isTrue);

      now = now.add(const Duration(seconds: 1));
      timers.timer.fire();
      await Future<void>.delayed(Duration.zero);
      expect(map.activeMarkers.values.single.options.position.latitude, 14);
      expect(timers.timer.isActive, isFalse);
    },
  );

  test(
    'a newer target corrects a superseded native animation update',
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
      await overlay.apply([marker('other', 12, headingDeg: 0)]);
      await overlay.apply([marker('other', 13, headingDeg: 90)]);

      now = now.add(const Duration(seconds: 1));
      final oldUpdateStarted = Completer<void>();
      final releaseOldUpdate = Completer<void>();
      map.pauseNextUpdate(oldUpdateStarted, releaseOldUpdate.future);
      timers.timer.fire();
      await oldUpdateStarted.future;

      final newer = overlay.apply([marker('other', 12, headingDeg: 90)]);
      releaseOldUpdate.complete();
      await newer;

      now = now.add(const Duration(seconds: 1));
      timers.timer.fire();
      await Future<void>.delayed(Duration.zero);

      final native = map.activeMarkers.values.single.options;
      expect(native.position.latitude, 12);
      expect(native.rotation, 90);
    },
  );

  test('a newer heading corrects a superseded native heading update', () async {
    final map = _FakeMap();
    final overlay = GoogleGroupOverlayController(
      map: map,
      render: (state) async =>
          ByteData.sublistView(Uint8List.fromList([1, 2, 3])),
    );
    await overlay.apply([marker('other', 12, headingDeg: 0)]);

    final oldUpdateStarted = Completer<void>();
    final releaseOldUpdate = Completer<void>();
    map.pauseNextUpdate(oldUpdateStarted, releaseOldUpdate.future);
    final old = overlay.apply([marker('other', 12, headingDeg: 90)]);
    await oldUpdateStarted.future;

    final newer = overlay.apply([marker('other', 12, headingDeg: 0)]);
    releaseOldUpdate.complete();
    await Future.wait([old, newer]);

    expect(map.activeMarkers.values.single.options.rotation, 0);
  });

  test(
    'clear during an awaited animation update removes exactly once',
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

      now = now.add(const Duration(milliseconds: 375));
      final updateStarted = Completer<void>();
      final releaseUpdate = Completer<void>();
      map.pauseNextUpdate(updateStarted, releaseUpdate.future);
      timers.timer.fire();
      await updateStarted.future;

      final clear = overlay.clear();
      releaseUpdate.complete();
      await clear;

      expect(map.activeMarkers, isEmpty);
      expect(map.activeImages, isEmpty);
      expect(map.removed, hasLength(1));
    },
  );

  test('clear retries retained ownership after native removal fails', () async {
    final map = _FakeMap();
    final overlay = GoogleGroupOverlayController(
      map: map,
      render: (state) async =>
          ByteData.sublistView(Uint8List.fromList([1, 2, 3])),
    );
    await overlay.apply([marker('other', 12)]);
    map.removeFailures = 1;

    await expectLater(overlay.clear(), throwsA(isA<StateError>()));
    expect(map.activeMarkers, hasLength(1));
    expect(map.activeImages, hasLength(1));

    await overlay.apply([marker('second', 13)]);
    expect(map.added, hasLength(1));

    await overlay.clear();
    expect(map.activeMarkers, isEmpty);
    expect(map.activeImages, isEmpty);
  });

  test('clear retries a retained image after unregister fails', () async {
    final map = _FakeMap();
    final overlay = GoogleGroupOverlayController(
      map: map,
      render: (state) async =>
          ByteData.sublistView(Uint8List.fromList([1, 2, 3])),
    );
    await overlay.apply([marker('other', 12)]);
    map.unregisterFailures = 1;

    await expectLater(overlay.clear(), throwsA(isA<StateError>()));
    expect(map.activeMarkers, isEmpty);
    expect(map.activeImages, hasLength(1));

    await overlay.clear();
    expect(map.activeMarkers, isEmpty);
    expect(map.activeImages, isEmpty);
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

  test('a second overlay for the Android Auto surface stays independent of the phone overlay', () async {
    final phoneMap = _FakeMap();
    final autoMap = _FakeMap();
    final phoneOverlay = GoogleGroupOverlayController(
      map: phoneMap,
      myMemberId: 'me',
      render: (state) async =>
          ByteData.sublistView(Uint8List.fromList([1, 2, 3])),
    );
    final autoOverlay = GoogleGroupOverlayController(
      map: autoMap,
      myMemberId: 'me',
      render: (state) async =>
          ByteData.sublistView(Uint8List.fromList([1, 2, 3])),
    );

    await phoneOverlay.apply([marker('me', 12), marker('other', 13)]);
    await autoOverlay.apply([marker('me', 12), marker('other', 13)]);
    expect(phoneMap.added, hasLength(1));
    expect(autoMap.added, hasLength(1));

    // Detaching (clearing) the car's overlay must never touch the phone's.
    await autoOverlay.clear();
    expect(autoMap.activeMarkers, isEmpty);
    expect(phoneMap.activeMarkers, hasLength(1));
  });
}

class _FailingNavigationViewController extends GoogleNavigationViewController {
  _FailingNavigationViewController(this.errorCode) : super(1);

  final String errorCode;

  @override
  Future<void> removeMarkers(List<Marker> markers) async {
    throw PlatformException(code: errorCode);
  }
}

class _FakeMap implements GroupMarkerMap {
  _FakeMap({
    this.addStarted,
    this.addGate,
    this.registerStarted,
    this.registerGate,
    this.addFailures = 0,
    this.registerFailures = 0,
  });

  final Completer<void>? addStarted;
  final Future<void>? addGate;
  final Completer<void>? registerStarted;
  final Future<void>? registerGate;
  int addFailures;
  int registerFailures;
  int removeFailures = 0;
  int unregisterFailures = 0;
  final added = <Marker>[];
  final updated = <Marker>[];
  final removed = <Marker>[];
  final registered = <ImageDescriptor>[];
  final registeredPixelRatios = <double>[];
  final unregistered = <ImageDescriptor>[];
  final activeMarkers = <String, Marker>{};
  final activeImages = <ImageDescriptor>{};
  var _nextId = 0;
  Completer<void>? _nextUpdateStarted;
  Future<void>? _nextUpdateGate;
  var _concurrentUpdates = 0;
  var maxConcurrentUpdates = 0;

  void pauseNextUpdate(Completer<void> started, Future<void> gate) {
    _nextUpdateStarted = started;
    _nextUpdateGate = gate;
  }

  @override
  Future<List<Marker>> addMarkers(List<MarkerOptions> options) async {
    addStarted?.complete();
    await addGate;
    if (addFailures > 0) {
      addFailures--;
      throw StateError('add failed');
    }
    final markers = options
        .map(
          (option) => Marker(markerId: 'native-${_nextId++}', options: option),
        )
        .toList();
    added.addAll(markers);
    activeMarkers.addEntries(
      markers.map((marker) => MapEntry(marker.markerId, marker)),
    );
    return markers;
  }

  @override
  Future<ImageDescriptor> registerImage(
    ByteData image, {
    required double imagePixelRatio,
  }) async {
    registerStarted?.complete();
    await registerGate;
    if (registerFailures > 0) {
      registerFailures--;
      throw StateError('register failed');
    }
    final descriptor = ImageDescriptor(registeredImageId: 'image-${_nextId++}');
    registered.add(descriptor);
    registeredPixelRatios.add(imagePixelRatio);
    activeImages.add(descriptor);
    return descriptor;
  }

  @override
  Future<void> removeMarkers(List<Marker> markers) async {
    if (removeFailures > 0) {
      removeFailures--;
      throw StateError('remove failed');
    }
    removed.addAll(markers);
    for (final marker in markers) {
      activeMarkers.remove(marker.markerId);
    }
  }

  @override
  Future<void> unregisterImage(ImageDescriptor image) async {
    if (unregisterFailures > 0) {
      unregisterFailures--;
      throw StateError('unregister failed');
    }
    unregistered.add(image);
    activeImages.remove(image);
  }

  @override
  Future<List<Marker>> updateMarkers(List<Marker> markers) async {
    _concurrentUpdates++;
    if (_concurrentUpdates > maxConcurrentUpdates) {
      maxConcurrentUpdates = _concurrentUpdates;
    }
    final started = _nextUpdateStarted;
    final gate = _nextUpdateGate;
    _nextUpdateStarted = null;
    _nextUpdateGate = null;
    started?.complete();
    try {
      await gate;
      updated.addAll(markers);
      activeMarkers.addEntries(
        markers.map((marker) => MapEntry(marker.markerId, marker)),
      );
      return markers;
    } finally {
      _concurrentUpdates--;
    }
  }
}

class _FakeTimers {
  final timers = <_FakeTimer>[];

  _FakeTimer get timer => timers.last;

  Timer create(Duration interval, void Function(Timer) callback) {
    final timer = _FakeTimer(interval, callback);
    timers.add(timer);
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
