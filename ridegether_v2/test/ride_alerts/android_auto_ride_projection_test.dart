import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_navigation_flutter/google_navigation_flutter.dart';
import 'package:ridegether_v2/features/group_riding/presentation/google_group_overlay_controller.dart';
import 'package:ridegether_v2/features/group_riding/domain/rider_marker_state.dart';
import 'package:ridegether_v2/features/ride_alerts/application/ride_alert_coordinator.dart';
import 'package:ridegether_v2/features/ride_alerts/application/ride_alert_platform.dart';
import 'package:ridegether_v2/features/ride_alerts/domain/pending_sos_acknowledgement.dart';
import 'package:ridegether_v2/features/ride_alerts/infrastructure/android_auto_ride_projection.dart';
import 'package:ridegether_v2/features/ride_events/domain/ride_event.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';

final _epoch = DateTime.utc(2026, 9, 21, 10);

Map<String, dynamic> _eventJson(
  String id, {
  required String memberId,
  bool message = false,
  bool resolved = false,
  String? text,
  int version = 0,
}) => {
  'id': id,
  'rideId': 'ride-1',
  'memberId': memberId,
  'type': message ? 'groupMessage' : 'sos',
  'status': resolved ? 'resolved' : 'open',
  'createdAt': _epoch.toIso8601String(),
  'updatedAt': _epoch.add(Duration(seconds: version)).toIso8601String(),
  'payload': {'text': ?text},
};

RideEvent _sosEvent({
  String id = 'sos-1',
  String memberId = 'other',
  bool resolved = false,
  int version = 0,
}) => RideEvent.fromJson(
  _eventJson(id, memberId: memberId, resolved: resolved, version: version),
);

RideEvent _messageEvent({
  required String id,
  required String memberId,
  required String text,
  int version = 0,
  int createdOffsetSeconds = 0,
}) {
  final json = _eventJson(
    id,
    memberId: memberId,
    message: true,
    text: text,
    version: version,
  );
  json['createdAt'] = _epoch
      .add(Duration(seconds: createdOffsetSeconds))
      .toIso8601String();
  return RideEvent.fromJson(json);
}

class _NoopApiClient implements RideApiClient {
  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    throw StateError('The projection tests never expect a network call.');
  }
}

class _FakePlatform implements RideAlertPlatform {
  final commands = <String>[];
  final _actions = StreamController<RideAlertAction>.broadcast();
  @override
  Stream<RideAlertAction> get actions => _actions.stream;
  @override
  Future<void> prepareRideRecovery({
    required String rideId,
    required String memberId,
  }) async {}
  @override
  Future<void> startRide({
    required String rideId,
    required String memberId,
  }) async {}
  @override
  Future<void> stopRide() async {}
  @override
  Future<void> endRide() async {}
  @override
  Future<void> playMessage({
    required String eventId,
    required String sender,
    required String text,
  }) async {
    commands.add('playMessage:$eventId');
  }

  @override
  Future<void> activateSos(SosAlertPresentation alert) async {
    commands.add('activate:${alert.eventId}');
  }

  @override
  Future<void> updateSos(SosAlertPresentation alert) async {
    commands.add('update:${alert.eventId}');
  }

  @override
  Future<void> acknowledgeSosLocally(
    PendingSosAcknowledgement acknowledgement,
  ) async {}
  @override
  Future<void> resolveSos(String eventId) async {
    commands.add('resolve:$eventId');
  }

  @override
  Future<List<PendingSosAcknowledgement>> pendingAcknowledgements() async => [];
  @override
  Future<void> completeAcknowledgement(
    PendingSosAcknowledgement acknowledgement,
  ) async {}
  @override
  Future<RideAlertSnapshot?> loadSnapshot() async => null;
  @override
  Future<void> saveSnapshot(RideAlertSnapshot snapshot) async {}
}

class _FakeCarSurface implements AndroidAutoCarSurface {
  final sentEvents = <({String name, Object data})>[];
  final cameraUpdates = <CameraUpdate>[];
  bool failNextMessage = false;
  @override
  Future<void> sendCustomNavigationAutoEvent(String event, Object data) async {
    if (event == 'showMessage' && failNextMessage) {
      failNextMessage = false;
      throw StateError('car host was not ready');
    }
    sentEvents.add((name: event, data: data));
  }

  @override
  Future<void> animateCamera(CameraUpdate update) async {
    cameraUpdates.add(update);
  }
}

class _FakeMarkerMap implements GroupMarkerMap {
  final added = <Marker>[];
  final removed = <Marker>[];
  final registeredPixelRatios = <double>[];
  Completer<void>? blockNextAddMarkers;
  Completer<void>? addMarkersStarted;
  var _nextId = 0;
  @override
  Future<List<Marker>> addMarkers(List<MarkerOptions> options) async {
    final blocker = blockNextAddMarkers;
    if (blocker != null) {
      blockNextAddMarkers = null;
      addMarkersStarted?.complete();
      await blocker.future;
    }
    final markers = [
      for (final option in options)
        Marker(markerId: 'auto-${_nextId++}', options: option),
    ];
    added.addAll(markers);
    return markers;
  }

  @override
  Future<List<Marker>> updateMarkers(List<Marker> markers) async => markers;
  @override
  Future<void> removeMarkers(List<Marker> markers) async {
    removed.addAll(markers);
  }

  @override
  Future<ImageDescriptor> registerImage(
    ByteData image, {
    required double imagePixelRatio,
  }) async {
    registeredPixelRatios.add(imagePixelRatio);
    return ImageDescriptor(registeredImageId: 'img-$_nextId');
  }

  @override
  Future<void> unregisterImage(ImageDescriptor image) async {}
}

/// [RideAlertCoordinator.states] is a plain (non-sync) broadcast stream, so
/// delivery to the projection's listener happens on a later microtask than
/// the awaited `mergeEvents`/etc. call; flush a few turns before asserting.
Future<void> _flush() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.value();
  }
}

void main() {
  late _FakePlatform platform;
  late _FakeCarSurface carSurface;
  late RideAlertCoordinator coordinator;
  late AndroidAutoRideProjection projection;
  late _FakeMarkerMap markerMap;

  setUp(() {
    platform = _FakePlatform();
    carSurface = _FakeCarSurface();
    markerMap = _FakeMarkerMap();
    coordinator = RideAlertCoordinator(
      rideId: 'ride-1',
      memberId: 'me',
      api: RideApi(_NoopApiClient()),
      platform: platform,
    );
    projection = AndroidAutoRideProjection(
      coordinator: coordinator,
      carSurface: carSurface,
      markerMap: markerMap,
      myMemberId: 'me',
      render: (state) async => ByteData(0),
    );
  });

  tearDown(() async {
    await coordinator.dispose();
  });

  test(
    'acknowledging B leaves A actionable and messages cannot displace it',
    () async {
      await projection.attach();
      await coordinator.mergeEvents([_sosEvent(id: 'a'), _sosEvent(id: 'b')]);
      await coordinator.acknowledge('b');
      await coordinator.mergeEvents([
        _messageEvent(id: 'm', memberId: 'other', text: 'hello'),
        _sosEvent(id: 'own', memberId: 'me'),
      ]);
      await _flush();
      final shown = carSurface.sentEvents
          .where((e) => e.name.startsWith('show'))
          .last;
      expect(shown.name, 'showSos');
      expect((shown.data as Map)['eventId'], 'a');
      expect((shown.data as Map)['isOwn'], isFalse);
      expect((shown.data as Map)['acknowledged'], false);
    },
  );

  test('marks the sender own SOS for role-aware car actions', () async {
    await projection.attach();
    await coordinator.mergeEvents([_sosEvent(id: 'own', memberId: 'me')]);
    await _flush();

    final shown = carSurface.sentEvents.lastWhere((e) => e.name == 'showSos');
    expect((shown.data as Map)['isOwn'], isTrue);
  });

  test('car attachment projects alerts without replaying audio', () async {
    await projection.attach();
    await coordinator.mergeEvents([_sosEvent()]);
    await _flush();
    await projection.detach();
    await projection.attach();

    expect(
      platform.commands.where((c) => c.startsWith('activate:')),
      hasLength(1),
    );
    expect(
      carSurface.sentEvents.where((e) => e.name == 'showSos'),
      hasLength(2),
    );
  });

  test('never projects the current member\'s own messages', () async {
    await projection.attach();
    await coordinator.mergeEvents([
      _messageEvent(id: 'm-1', memberId: 'me', text: 'my own message'),
    ]);
    await _flush();

    expect(
      carSurface.sentEvents.where((e) => e.name == 'showMessage'),
      isEmpty,
    );
  });

  test(
    'projects each new message exactly once across repeated state emissions',
    () async {
      await projection.attach();
      await coordinator.mergeEvents([
        _messageEvent(id: 'm-1', memberId: 'other', text: 'Slow down'),
      ]);
      await _flush();
      // A second, unrelated state emission must not re-show the same message.
      await coordinator.updateMemberNames({'other': 'Alex'});
      await _flush();

      final shown = carSurface.sentEvents.where((e) => e.name == 'showMessage');
      expect(shown, hasLength(1));
      final data = shown.single.data as Map<String, Object?>;
      expect(data['eventId'], 'm-1');
      expect(data['text'], 'Slow down');
    },
  );

  test(
    'attachment syncs message history without replaying a stale banner',
    () async {
      await coordinator.mergeEvents([
        _messageEvent(
          id: 'history',
          memberId: 'other',
          text: 'Earlier message',
        ),
      ]);

      await projection.attach();
      await _flush();

      expect(
        carSurface.sentEvents.where((event) => event.name == 'syncMessages'),
        isNotEmpty,
      );
      expect(
        carSurface.sentEvents.where((event) => event.name == 'showMessage'),
        isEmpty,
      );
    },
  );

  test('a message batch projects only the newest remote message', () async {
    await projection.attach();
    await coordinator.mergeEvents([
      _messageEvent(id: 'm-1', memberId: 'other', text: 'First'),
      _messageEvent(
        id: 'm-2',
        memberId: 'other',
        text: 'Second',
        createdOffsetSeconds: 1,
      ),
      _messageEvent(
        id: 'm-3',
        memberId: 'other',
        text: 'Newest',
        createdOffsetSeconds: 2,
      ),
    ]);
    await _flush();

    final shown = carSurface.sentEvents
        .where((event) => event.name == 'showMessage')
        .toList();
    expect(shown, hasLength(1));
    expect((shown.single.data as Map)['eventId'], 'm-3');
  });

  test(
    'message received during SOS stays in history without appearing later',
    () async {
      await projection.attach();
      await coordinator.mergeEvents([_sosEvent()]);
      await coordinator.mergeEvents([
        _messageEvent(id: 'during-sos', memberId: 'other', text: 'Wait'),
      ]);
      await coordinator.mergeEvents([_sosEvent(resolved: true, version: 1)]);
      await _flush();

      expect(
        carSurface.sentEvents.where((event) => event.name == 'showMessage'),
        isEmpty,
      );
      final sync = carSurface.sentEvents
          .where((event) => event.name == 'syncMessages')
          .last;
      expect((sync.data as Map<String, Object?>)['messages'], hasLength(1));
    },
  );

  test('sends resolveSos once an SOS event resolves', () async {
    await projection.attach();
    await coordinator.mergeEvents([_sosEvent()]);
    await _flush();
    await coordinator.mergeEvents([_sosEvent(resolved: true, version: 1)]);
    await _flush();

    final names = carSurface.sentEvents.map((e) => e.name).toList();
    expect(names, contains('resolveSos'));
    expect(names.last, 'resolveSos');
  });

  test(
    'focusRider ignores camera requests while the car surface is detached',
    () async {
      await projection.focusRider(12.5, 77.5);

      expect(carSurface.cameraUpdates, isEmpty);
    },
  );

  test(
    'focusRider animates the attached car camera to the rider coordinates',
    () async {
      await projection.attach();
      await projection.focusRider(12.5, 77.5);

      expect(carSurface.cameraUpdates, hasLength(1));
    },
  );

  test('stops projecting once detached', () async {
    await projection.attach();
    carSurface.sentEvents.clear();
    await projection.detach();
    await coordinator.mergeEvents([_sosEvent()]);
    await _flush();

    expect(carSurface.sentEvents, isEmpty);
  });

  test(
    'caches markers while detached and recreates them for each surface',
    () async {
      final marker = RiderMarkerState(
        memberId: 'other',
        displayName: 'Rider',
        avatarPath: null,
        latitude: 12.9,
        longitude: 77.5,
        recordedAt: _epoch,
        freshness: RiderFreshness.live,
      );
      await projection.updateMarkers([marker]);
      expect(markerMap.added, isEmpty);
      await projection.attach();
      expect(markerMap.added, hasLength(1));
      await projection.detach();
      await projection.updateMarkers([
        RiderMarkerState(
          memberId: 'other',
          displayName: 'Rider',
          avatarPath: null,
          latitude: 13,
          longitude: 77.6,
          recordedAt: _epoch.add(const Duration(seconds: 1)),
          freshness: RiderFreshness.live,
        ),
      ]);
      await projection.attach();
      expect(markerMap.added, hasLength(2));
    },
  );

  test(
    'registers Android Auto rider images at the car-specific pixel ratio',
    () async {
      await projection.updateMarkers([
        RiderMarkerState(
          memberId: 'other',
          displayName: 'Rider',
          avatarPath: null,
          latitude: 12.9,
          longitude: 77.5,
          recordedAt: _epoch,
          freshness: RiderFreshness.live,
        ),
      ]);

      await projection.attach();
      await projection.detach();
      await projection.attach();

      expect(markerMap.registeredPixelRatios, [8.0, 8.0]);
    },
  );

  test(
    'reconnection receives the last confirmed muted navigation state',
    () async {
      await projection.updateNavigationAudioMuted(true);
      await projection.attach();
      final audio = carSurface.sentEvents.lastWhere(
        (event) => event.name == 'navigationAudioState',
      );
      expect(audio.data, {'muted': true});
    },
  );

  test('reconnection also replays a confirmed unmuted state', () async {
    await projection.attach();
    await projection.updateNavigationAudioMuted(true);
    await projection.detach();
    await projection.updateNavigationAudioMuted(false);
    await projection.attach();
    final audio = carSurface.sentEvents.lastWhere(
      (event) => event.name == 'navigationAudioState',
    );
    expect(audio.data, {'muted': false});
  });

  test('syncs active ride message history including own messages', () async {
    await projection.updateMemberNames({'me': 'Aman', 'other': 'Priya'});
    await projection.attach();
    await coordinator.mergeEvents([
      _messageEvent(id: 'm-1', memberId: 'other', text: 'Slow down'),
      _messageEvent(id: 'm-2', memberId: 'me', text: 'All good'),
    ]);
    await _flush();

    final sync = carSurface.sentEvents
        .where((event) => event.name == 'syncMessages')
        .last;
    final messages = (sync.data as Map<String, Object?>)['messages'] as List;
    expect(messages, hasLength(2));
    expect((messages.first as Map)['sender'], 'Priya');
    expect((messages.last as Map)['sender'], 'You');
    expect((messages.last as Map)['text'], 'All good');
  });

  test(
    'detaching during marker replay cannot leave a stale projection listener',
    () async {
      final marker = RiderMarkerState(
        memberId: 'other',
        displayName: 'Rider',
        avatarPath: null,
        latitude: 12.9,
        longitude: 77.5,
        recordedAt: _epoch,
        freshness: RiderFreshness.live,
      );
      final blocked = Completer<void>();
      markerMap
        ..blockNextAddMarkers = blocked
        ..addMarkersStarted = Completer<void>();
      await projection.updateMarkers([marker]);

      final attaching = projection.attach();
      await markerMap.addMarkersStarted!.future;
      final detaching = projection.detach();
      blocked.complete();
      await Future.wait([attaching, detaching]);

      expect(projection.isAttached, isFalse);
      expect(carSurface.sentEvents, isEmpty);
      expect(markerMap.removed, hasLength(1));

      await projection.attach();
      expect(markerMap.added, hasLength(2));
      carSurface.sentEvents.clear();
      await coordinator.mergeEvents([_sosEvent()]);
      await _flush();

      expect(
        carSurface.sentEvents.where((event) => event.name == 'showSos'),
        hasLength(1),
      );
    },
  );

  test(
    'retries an instant message when the car host rejects the first send',
    () async {
      await projection.attach();
      carSurface.failNextMessage = true;
      await coordinator.mergeEvents([
        _messageEvent(id: 'm-1', memberId: 'other', text: 'Slow down'),
      ]);
      await _flush();
      expect(
        carSurface.sentEvents.where((event) => event.name == 'showMessage'),
        isEmpty,
      );

      await coordinator.updateMemberNames({'other': 'Alex'});
      await _flush();

      expect(
        carSurface.sentEvents.where((event) => event.name == 'showMessage'),
        hasLength(1),
      );
    },
  );
}
