import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/ride_alerts/application/ride_alert_coordinator.dart';
import 'package:ridegether_v2/features/ride_alerts/application/ride_alert_platform.dart';
import 'package:ridegether_v2/features/ride_alerts/domain/pending_sos_acknowledgement.dart';
import 'package:ridegether_v2/features/ride_events/domain/ride_event.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';
import 'package:ridegether_v2/features/rides/domain/ride_location_snapshot.dart';

final epoch = DateTime.utc(2026, 9, 21, 10);
Map<String, dynamic> eventJson(
  String id, {
  String sender = 'other',
  bool message = false,
  bool resolved = false,
  int version = 0,
}) => {
  'id': id,
  'rideId': 'ride-1',
  'memberId': sender,
  'type': message ? 'groupMessage' : 'sos',
  'status': resolved ? 'resolved' : 'open',
  'createdAt': epoch.toIso8601String(),
  'updatedAt': epoch.add(Duration(seconds: version)).toIso8601String(),
  'payload': {'text': 'Slow down'},
  'latitude': 0.0,
  'longitude': 0.0,
};
RideEvent sos(
  String id, {
  String sender = 'other',
  bool resolved = false,
  int version = 0,
}) => RideEvent.fromJson(
  eventJson(id, sender: sender, resolved: resolved, version: version),
);
RideLocationSnapshot location(String member, double latitude, DateTime time) =>
    RideLocationSnapshot(
      rideId: 'ride-1',
      memberId: member,
      latitude: latitude,
      longitude: 0,
      recordedAt: time,
    );

class FakeClock {
  DateTime now = epoch;
  final timers = <FakeTimer>[];
  Timer schedule(Duration duration, void Function() callback) {
    final timer = FakeTimer(now.add(duration), callback);
    timers.add(timer);
    return timer;
  }

  Future<void> advance(Duration duration) async {
    now = now.add(duration);
    for (final timer in timers.toList()) {
      if (timer.isActive && !timer.due.isAfter(now)) timer.fire();
    }
    await flush();
  }
}

class FakeTimer implements Timer {
  FakeTimer(this.due, this.callback);
  final DateTime due;
  final void Function() callback;
  bool _active = true;
  @override
  bool get isActive => _active;
  @override
  int get tick => _active ? 0 : 1;
  @override
  void cancel() => _active = false;
  void fire() {
    _active = false;
    callback();
  }
}

Future<void> flush() async {
  for (var i = 0; i < 50; i++) {
    await Future<void>.value();
  }
}

class FakeClient implements RideApiClient {
  FakeClient(this.clock);
  final FakeClock clock;
  final calls = <Map<String, dynamic>>[];
  bool offline = false;
  bool unauthorized = false;
  bool resolvedOnAck = false;
  bool routeUnavailable = false;
  Completer<Map<String, dynamic>>? routeGate;
  Completer<Map<String, dynamic>>? ackGate;
  List<Map<String, dynamic>> events = [];
  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    calls.add(body);
    if (unauthorized) return {'error': 'not_a_member'};
    if (offline) throw StateError('offline');
    if (body['action'] == 'acknowledge_event') {
      if (ackGate != null) return ackGate!.future;
      final id = body['eventId'] as String;
      return {
        'event': eventJson(id, resolved: resolvedOnAck, version: 1),
        'acknowledgement': resolvedOnAck
            ? null
            : {
                'eventId': id,
                'memberId': 'me',
                'acknowledgedAt': body['acknowledgedAt'],
              },
      };
    }
    if (body['action'] == 'sos_route_summary') {
      if (routeGate != null) return routeGate!.future;
      if (routeUnavailable) return {'routeSummary': null};
      return routeResponse(body['eventId'] as String);
    }
    return {
      'ride': {
        'id': 'ride-1',
        'code': 'ABC',
        'leaderUserId': 'u',
        'status': 'active',
        'originName': 'A',
        'destinationName': 'B',
        'travelMode': 'DRIVE',
        'behindThresholdM': 800,
      },
      'activeRoute': null,
      'members': [],
      'locations': [],
      'events': events,
      'myMemberId': 'me',
    };
  }

  Map<String, dynamic> routeResponse(String id) => {
    'routeSummary': {
      'eventId': id,
      'distanceM': 4500,
      'durationS': 500,
      'sosLocationRecordedAt': epoch.toIso8601String(),
      'receiverLocationRecordedAt': clock.now.toIso8601String(),
      'calculatedAt': clock.now.toIso8601String(),
    },
  };
  int count(String action) => calls.where((c) => c['action'] == action).length;
}

class FakePlatform implements RideAlertPlatform {
  final actionController = StreamController<RideAlertAction>.broadcast(
    sync: true,
  );
  final activeSosIds = <String>{};
  final played = <String>[];
  final commands = <String>[];
  final pending = <String, PendingSosAcknowledgement>{};
  Completer<void>? persistGate;
  bool failPersistence = false;
  bool failAudio = false;
  int saveCalls = 0;
  RideAlertSnapshot? snapshot;
  @override
  Future<RideAlertSnapshot?> loadSnapshot() async => snapshot;
  @override
  Future<void> saveSnapshot(RideAlertSnapshot value) async {
    saveCalls++;
    snapshot = value;
  }

  @override
  Future<void> completeAcknowledgement(PendingSosAcknowledgement value) async {
    pending.remove(value.eventId);
    commands.add('complete:${value.eventId}');
  }

  @override
  Stream<RideAlertAction> get actions => actionController.stream;
  @override
  Future<void> prepareRideRecovery({
    required String rideId,
    required String memberId,
  }) async {}
  @override
  Future<void> startRide({
    required String rideId,
    required String memberId,
  }) async {
    commands.add('start');
  }

  @override
  Future<void> endRide() async {
    await stopRide();
    pending.clear();
    snapshot = null;
  }

  @override
  Future<void> stopRide() async {
    commands.add('stop');
    activeSosIds.clear();
  }

  @override
  Future<void> playMessage({
    required String eventId,
    required String sender,
    required String text,
  }) async {
    if (failAudio) throw StateError('audio unavailable');
    played.add(eventId);
  }

  @override
  Future<void> activateSos(SosAlertPresentation alert) async {
    commands.add('activate:${alert.eventId}');
    activeSosIds.add(alert.eventId);
  }

  @override
  Future<void> updateSos(SosAlertPresentation alert) async {
    commands.add('update:${alert.eventId}');
    if (alert.acknowledged) activeSosIds.remove(alert.eventId);
  }

  @override
  Future<void> acknowledgeSosLocally(
    PendingSosAcknowledgement acknowledgement,
  ) async {
    if (persistGate != null) await persistGate!.future;
    if (failPersistence) throw StateError('disk full');
    pending[acknowledgement.eventId] = acknowledgement;
    commands.add('persist:${acknowledgement.eventId}');
    activeSosIds.remove(acknowledgement.eventId);
  }

  @override
  Future<void> resolveSos(String eventId) async {
    commands.add('resolve:$eventId');
    activeSosIds.remove(eventId);
  }

  @override
  Future<List<PendingSosAcknowledgement>> pendingAcknowledgements() async =>
      pending.values.toList();
}

void main() {
  late FakeClock clock;
  late FakeClient client;
  late FakePlatform platform;
  late RideAlertCoordinator coordinator;
  setUp(() {
    clock = FakeClock();
    client = FakeClient(clock);
    platform = FakePlatform();
    coordinator = RideAlertCoordinator(
      rideId: 'ride-1',
      memberId: 'me',
      api: RideApi(client),
      platform: platform,
      clock: () => clock.now,
      timerFactory: clock.schedule,
    );
  });
  tearDown(() async {
    await coordinator.dispose();
    await platform.actionController.close();
  });

  test(
    'ordinary location samples avoid durable alert snapshot writes',
    () async {
      await coordinator.updateLocations([location('me', 0.01, clock.now)]);
      await clock.advance(const Duration(seconds: 1));
      await coordinator.updateLocations([location('me', 0.02, clock.now)]);

      expect(platform.saveCalls, 0);
      expect(platform.snapshot, isNull);
    },
  );

  test('location samples remain durable while an SOS is open', () async {
    await coordinator.mergeEvents([sos('a')]);
    final before = platform.saveCalls;
    await coordinator.updateLocations([location('me', 0.01, clock.now)]);

    expect(platform.saveCalls, before + 1);
    expect(platform.snapshot?.locations['me']?.latitude, 0.01);
  });

  test(
    'continuous equivalent GPS samples do not starve a delayed road route',
    () async {
      client.routeGate = Completer<Map<String, dynamic>>();
      await coordinator.updateLocations([location('me', 0.01, clock.now)]);
      await coordinator.mergeEvents([sos('a')]);
      await flush();
      for (var i = 0; i < 5; i++) {
        await clock.advance(const Duration(seconds: 1));
        await coordinator.updateLocations([location('me', 0.01001, clock.now)]);
      }
      client.routeGate!.complete(client.routeResponse('a'));
      await flush();
      expect(coordinator.state.sos['a']!.routeSummary?.distanceM, 4500);
      expect(client.count('sos_route_summary'), 1);
    },
  );

  test('messages chime once across duplicate state, realtime and edits; own events stay silent', () async {
    final message = RideEvent.fromJson(eventJson('m', message: true));
    await coordinator.mergeEvents([
      message,
      message,
      RideEvent.fromJson(eventJson('own', message: true, sender: 'me')),
      sos('mine', sender: 'me'),
    ]);
    await coordinator.mergeAuthoritativeEvents([
      message,
      RideEvent.fromJson(eventJson('m', message: true, version: 1)),
    ]);
    expect(platform.played, ['m']);
    expect(platform.activeSosIds, isEmpty);
    expect(coordinator.state.sos['mine']!.isOwn, isTrue);
  });
  test(
    'two SOS alarms stop only after both are locally acknowledged',
    () async {
      client.offline = true;
      await coordinator.mergeEvents([sos('a'), sos('b')]);
      expect(platform.activeSosIds, {'a', 'b'});
      await coordinator.acknowledge('a');
      expect(platform.activeSosIds, {'b'});
      await coordinator.acknowledge('b');
      expect(platform.activeSosIds, isEmpty);
      expect(coordinator.state.sos['a']!.pendingSync, isTrue);
    },
  );
  test('persist completes before local alarm stops and persistence failure preserves alarm', () async {
    client.offline = true;
    await coordinator.mergeEvents([sos('a')]);
    platform.persistGate = Completer<void>();
    final ack = coordinator.acknowledge('a');
    await flush();
    expect(platform.activeSosIds, {'a'});
    platform.persistGate!.complete();
    await ack;
    expect(platform.activeSosIds, isEmpty);
    await coordinator.mergeEvents([sos('b')]);
    platform.failPersistence = true;
    await expectLater(coordinator.acknowledge('b'), throwsStateError);
    expect(platform.activeSosIds, {'b'});
  });
  test(
    'resolution is monotonic and duplicates never reactivate an SOS',
    () async {
      await coordinator.mergeEvents([sos('a'), sos('a')]);
      await coordinator.mergeEvents([sos('a', resolved: true, version: 2)]);
      await coordinator.mergeEvents([sos('a', version: 1)]);
      expect(platform.activeSosIds, isEmpty);
      expect(platform.commands.where((c) => c == 'activate:a').length, 1);
      expect(coordinator.state.sos['a']!.resolved, isTrue);
    },
  );
  test('acknowledgement stream is per member and survives equal-timestamp snapshots', () async {
    await coordinator.mergeEvents([sos('a')]);
    await coordinator.mergeAcknowledgement(
      RideEventAcknowledgement(
        eventId: 'a',
        memberId: 'someone',
        acknowledgedAt: epoch,
      ),
    );
    expect(platform.activeSosIds, {'a'});
    await coordinator.mergeAcknowledgement(
      RideEventAcknowledgement(
        eventId: 'a',
        memberId: 'me',
        acknowledgedAt: epoch,
      ),
    );
    await coordinator.mergeEvents([sos('a')]);
    expect(platform.activeSosIds, isEmpty);
  });
  test(
    'ordinary messages remain visible but silent during incoming SOS',
    () async {
      await coordinator.mergeEvents([
        RideEvent.fromJson(eventJson('m', message: true)),
        sos('a'),
      ]);
      expect(platform.played, isEmpty);
      expect(coordinator.state.messages.map((e) => e.id), ['m']);
    },
  );
  test('offline acknowledgement restores silently; subscription refresh retries and completes durable queue', () async {
    client.offline = true;
    await coordinator.mergeEvents([
      sos('a'),
      RideEvent.fromJson(eventJson('m', message: true)),
    ]);
    await coordinator.acknowledge('a');
    await flush();
    await coordinator.dispose();
    coordinator = RideAlertCoordinator(
      rideId: 'ride-1',
      memberId: 'me',
      api: RideApi(client),
      platform: platform,
      clock: () => clock.now,
      timerFactory: clock.schedule,
    );
    final before = platform.commands.where((c) => c == 'activate:a').length;
    await coordinator.mergeEvents([
      sos('a'),
      RideEvent.fromJson(eventJson('m', message: true)),
    ]);
    expect(platform.commands.where((c) => c == 'activate:a').length, before);
    expect(platform.activeSosIds, isEmpty);
    client.offline = false;
    client.events = [eventJson('a')];
    await coordinator.onSubscribed();
    await coordinator.retryPendingAcknowledgements();
    expect(platform.pending, isEmpty);
    expect(coordinator.state.sos['a']!.pendingSync, isFalse);
    expect(coordinator.state.sos['a']!.acknowledged, isTrue);
    final actions = client.calls.map((c) => c['action']).toList();
    expect(
      actions.lastIndexOf('state'),
      lessThan(actions.lastIndexOf('acknowledge_event')),
    );
  });
  test(
    'retries are serial and do not block a second local acknowledgement',
    () async {
      await coordinator.mergeEvents([sos('a'), sos('b')]);
      client.ackGate = Completer<Map<String, dynamic>>();
      await coordinator.acknowledge('a');
      await flush();
      await coordinator.acknowledge('b');
      await flush();
      expect(platform.activeSosIds, isEmpty);
      expect(client.count('acknowledge_event'), 1);
      final gate = client.ackGate!;
      client.ackGate = null;
      gate.complete({
        'event': eventJson('a'),
        'acknowledgement': {
          'eventId': 'a',
          'memberId': 'me',
          'acknowledgedAt': epoch.toIso8601String(),
        },
      });
      await coordinator.retryPendingAcknowledgements();
      expect(client.count('acknowledge_event'), 2);
      expect(platform.pending, isEmpty);
    },
  );
  test('already resolved acknowledgement response merges event and removes queue entry', () async {
    client.resolvedOnAck = true;
    await coordinator.mergeEvents([sos('a')]);
    await coordinator.acknowledge('a');
    await coordinator.retryPendingAcknowledgements();
    expect(coordinator.state.sos['a']!.resolved, isTrue);
    expect(platform.pending, isEmpty);
  });
  test('permanent authorization failure stays visible and silent after restoration', () async {
    client.unauthorized = true;
    await coordinator.mergeEvents([sos('a')]);
    await coordinator.acknowledge('a');
    await coordinator.retryPendingAcknowledgements();
    expect(coordinator.state.sos['a']!.syncError, contains('not a member'));
    await coordinator.dispose();
    coordinator = RideAlertCoordinator(
      rideId: 'ride-1',
      memberId: 'me',
      api: RideApi(client),
      platform: platform,
      clock: () => clock.now,
      timerFactory: clock.schedule,
    );
    await coordinator.start();
    expect(coordinator.state.sos['a']!.syncError, contains('not a member'));
    expect(platform.activeSosIds, isEmpty);
  });
  test('handled messages and road cache survive process recreation', () async {
    await coordinator.updateLocations([location('me', 0, epoch)]);
    final message = RideEvent.fromJson(eventJson('m', message: true));
    await coordinator.mergeEvents([message]);
    await coordinator.mergeEvents([sos('a')]);
    await flush();
    await coordinator.dispose();
    coordinator = RideAlertCoordinator(
      rideId: 'ride-1',
      memberId: 'me',
      api: RideApi(client),
      platform: platform,
      clock: () => clock.now,
      timerFactory: clock.schedule,
    );
    client.offline = true;
    await coordinator.mergeEvents([message, sos('a')]);
    await flush();
    expect(platform.played, ['m']);
    expect(platform.activeSosIds, {'a'});
    expect(coordinator.state.sos['a']!.routeSummary!.distanceM, 4500);
    expect(client.count('sos_route_summary'), 1);
  });
  test(
    'snapshot and native pending entries for other identities are rejected',
    () async {
      platform.snapshot = RideAlertSnapshot(
        rideId: 'another',
        memberId: 'me',
        events: [sos('a')],
        handledMessageIds: ['m'],
      );
      platform.pending['a'] = PendingSosAcknowledgement(
        rideId: 'ride-1',
        eventId: 'a',
        memberId: 'someone',
        acknowledgedAt: epoch,
      );
      await coordinator.mergeEvents([sos('a')]);
      expect(platform.activeSosIds, {'a'});
      expect(platform.snapshot!.rideId, 'ride-1');
    },
  );
  test('offline without a cache has the explicit offline fallback and no route request', () async {
    await coordinator.setOnline(false);
    await coordinator.updateLocations([location('me', 0, epoch)]);
    await coordinator.mergeEvents([sos('a')]);
    await flush();
    expect(
      coordinator.state.sos['a']!.routeLabel,
      'Route distance unavailable offline',
    );
    expect(client.count('sos_route_summary'), 0);
  });
  test(
    'missing rider location retains acknowledge and has no fabricated route',
    () async {
      final json = eventJson('a')
        ..remove('latitude')
        ..remove('longitude');
      await coordinator.updateLocations([location('me', 0, epoch)]);
      await coordinator.mergeEvents([RideEvent.fromJson(json)]);
      await flush();
      expect(
        coordinator.state.sos['a']!.locationLabel,
        'Rider location unavailable',
      );
      expect(client.count('sos_route_summary'), 0);
      client.offline = true;
      await coordinator.acknowledge('a');
      expect(platform.activeSosIds, isEmpty);
    },
  );
  test('newer endpoint sample discards late route result and refreshes after throttle', () async {
    client.routeGate = Completer<Map<String, dynamic>>();
    await coordinator.updateLocations([location('me', 0, epoch)]);
    await coordinator.mergeEvents([sos('a')]);
    await flush();
    await clock.advance(const Duration(seconds: 1));
    await coordinator.updateLocations([location('me', .002, clock.now)]);
    final gate = client.routeGate!;
    client.routeGate = null;
    gate.complete(client.routeResponse('a'));
    await flush();
    expect(coordinator.state.sos['a']!.routeSummary, isNull);
    await clock.advance(const Duration(seconds: 29));
    expect(client.count('sos_route_summary'), 2);
    expect(coordinator.state.sos['a']!.routeSummary!.distanceM, 4500);
  });
  test(
    'dispose discards late route response and cancels refresh timers',
    () async {
      client.routeGate = Completer<Map<String, dynamic>>();
      await coordinator.updateLocations([location('me', 0, epoch)]);
      await coordinator.mergeEvents([sos('a')]);
      await flush();
      await coordinator.dispose();
      final count = platform.commands.length;
      client.routeGate!.complete(client.routeResponse('a'));
      await clock.advance(const Duration(minutes: 5));
      expect(platform.commands.length, count);
      expect(platform.activeSosIds, isEmpty);
    },
  );
  test('native acknowledge is idempotent and other actions do not change SOS audio', () async {
    client.offline = true;
    await coordinator.mergeEvents([sos('a')]);
    final received = <RideAlertAction>[];
    final subscription = coordinator.actions.listen(received.add);
    platform.actionController.add(const SetNavigationAudioMuted(false));
    platform.actionController.add(const ShowSosRider('a'));
    await flush();
    expect(received.length, 2);
    expect(platform.activeSosIds, {'a'});
    platform.actionController.add(const AcknowledgeSos('a'));
    platform.actionController.add(const AcknowledgeSos('a'));
    await flush();
    expect(platform.activeSosIds, isEmpty);
    expect(platform.commands.where((c) => c == 'persist:a').length, 1);
    await subscription.cancel();
  });
  test('explicit end clears durable recovery and late network work cannot restore it', () async {
    client.ackGate = Completer<Map<String, dynamic>>();
    await coordinator.mergeEvents([sos('a')]);
    await coordinator.acknowledge('a');
    await flush();
    await coordinator.endRide();
    expect(platform.pending, isEmpty);
    expect(platform.snapshot, isNull);
    expect(coordinator.state.sos, isEmpty);
    client.ackGate!.complete({
      'event': eventJson('a'),
      'acknowledgement': {
        'eventId': 'a',
        'memberId': 'me',
        'acknowledgedAt': epoch.toIso8601String(),
      },
    });
    await flush();
    expect(platform.snapshot, isNull);
  });
  test(
    'duplicate SOS deliveries do not repeat platform presentation commands',
    () async {
      await coordinator.mergeEvents([sos('a')]);
      final count = platform.commands.length;
      await coordinator.mergeEvents([sos('a')]);
      await coordinator.mergeAuthoritativeEvents([sos('a')]);
      expect(platform.commands.length, count);
    },
  );
  test(
    'elapsed display age alone does not repeat SOS presentation commands',
    () async {
      await coordinator.mergeEvents([sos('a')]);
      final count = platform.commands.length;

      await clock.advance(const Duration(seconds: 1));
      await coordinator.mergeEvents([sos('a')]);

      expect(
        coordinator.state.sos['a']!.locationAge,
        const Duration(seconds: 1),
      );
      expect(platform.commands.length, count);
    },
  );
  test('legacy acknowledged status remains active; embedded member acknowledgement silences it', () async {
    final json = eventJson('a')
      ..['status'] = 'acknowledged'
      ..['acknowledgedByMemberId'] = 'someone';
    await coordinator.mergeEvents([RideEvent.fromJson(json)]);
    expect(platform.activeSosIds, {'a'});
    json['acknowledgements'] = [
      {
        'eventId': 'a',
        'memberId': 'me',
        'acknowledgedAt': epoch.toIso8601String(),
      },
    ];
    await coordinator.mergeEvents([RideEvent.fromJson(json)]);
    expect(platform.activeSosIds, isEmpty);
  });
  test(
    'message sound failure preserves visible message and deduplication',
    () async {
      platform.failAudio = true;
      final message = RideEvent.fromJson(eventJson('m', message: true));
      await coordinator.mergeEvents([message]);
      expect(coordinator.state.messages.single.id, 'm');
      expect(
        coordinator.state.diagnostics.single,
        contains('audio unavailable'),
      );
      platform.failAudio = false;
      await coordinator.mergeEvents([message]);
      expect(platform.played, isEmpty);
    },
  );
  test('subscription refresh restores connectivity before draining pending acknowledgements', () async {
    await coordinator.setOnline(false);
    await coordinator.mergeEvents([sos('a')]);
    await coordinator.acknowledge('a');
    expect(client.count('acknowledge_event'), 0);
    client.events = [eventJson('a')];
    await coordinator.onSubscribed();
    expect(platform.pending, isEmpty);
    expect(coordinator.state.sos['a']!.pendingSync, isFalse);
  });

  test('subscription refresh failure is contained and can retry', () async {
    client.offline = true;

    await coordinator.onSubscribed();

    expect(coordinator.state.diagnostics, contains(contains('offline')));
    client.offline = false;
    await coordinator.onSubscribed();
    expect(client.count('state'), 2);
  });
  test('authoritative reconnect resolution is merged before restoring cached SOS audio', () async {
    platform.snapshot = RideAlertSnapshot(
      rideId: 'ride-1',
      memberId: 'me',
      events: [sos('a')],
    );
    client.events = [eventJson('a', resolved: true, version: 2)];
    await coordinator.onSubscribed();
    expect(platform.commands, isNot(contains('activate:a')));
    expect(coordinator.state.sos['a']!.resolved, isTrue);
  });
  test('route immediately uses server road distance and retains stale cache on failure', () async {
    await coordinator.updateLocations([location('me', 0, epoch)]);
    await coordinator.mergeEvents([sos('a')]);
    await flush();
    expect(coordinator.state.sos['a']!.routeSummary!.distanceM, 4500);
    client.offline = true;
    await clock.advance(const Duration(minutes: 3));
    await coordinator.openAlert('a');
    await flush();
    expect(coordinator.state.sos['a']!.routeSummary!.distanceM, 4500);
    expect(coordinator.state.sos['a']!.routeAge, const Duration(minutes: 3));
    expect(coordinator.state.sos['a']!.routeError, isNotNull);
  });
  test('movement requires 100 metres and 30 seconds; timer refreshes deferred movement', () async {
    await coordinator.updateLocations([location('me', 0, epoch)]);
    await coordinator.mergeEvents([sos('a')]);
    await flush();
    await clock.advance(const Duration(seconds: 20));
    await coordinator.updateLocations([location('me', .0008, clock.now)]);
    await flush();
    expect(client.count('sos_route_summary'), 1);
    await clock.advance(const Duration(seconds: 1));
    await coordinator.updateLocations([location('me', .001, clock.now)]);
    await flush();
    expect(client.count('sos_route_summary'), 1);
    await clock.advance(const Duration(seconds: 9));
    expect(client.count('sos_route_summary'), 2);
    await clock.advance(const Duration(seconds: 30));
    await coordinator.updateLocations([location('other', .001, clock.now)]);
    await flush();
    expect(client.count('sos_route_summary'), 3);
  });
  test('opening at two minutes keeps cache; older cache refreshes with requests coalesced', () async {
    await coordinator.updateLocations([location('me', 0, epoch)]);
    await coordinator.mergeEvents([sos('a')]);
    await flush();
    await clock.advance(const Duration(minutes: 2));
    await coordinator.openAlert('a');
    expect(client.count('sos_route_summary'), 1);
    await clock.advance(const Duration(seconds: 1));
    client.routeGate = Completer<Map<String, dynamic>>();
    await coordinator.openAlert('a');
    await coordinator.openAlert('a');
    await flush();
    expect(client.count('sos_route_summary'), 2);
    client.routeGate!.complete(client.routeResponse('a'));
    await flush();
  });
  test(
    'route failure without cache never substitutes geometric distance',
    () async {
      client.offline = true;
      await coordinator.updateLocations([location('me', 1, epoch)]);
      await coordinator.mergeEvents([sos('a')]);
      await flush();
      expect(coordinator.state.sos['a']!.routeSummary, isNull);
      expect(coordinator.state.sos['a']!.routeLabel, contains('unavailable'));
      expect(platform.activeSosIds, {'a'});
    },
  );
  test('unavailable Google route stays secondary to the active SOS', () async {
    client.routeUnavailable = true;
    await coordinator.updateLocations([location('me', 1, epoch)]);
    await coordinator.mergeEvents([sos('a')]);
    await flush();

    expect(coordinator.state.sos['a']!.routeLabel, 'Route unavailable');
    expect(coordinator.state.sos['a']!.resolved, isFalse);
    expect(platform.activeSosIds, {'a'});
  });
  test('a hung route request does not delay local acknowledgement or resurrect a resolved alert', () async {
    client.routeGate = Completer<Map<String, dynamic>>();
    await coordinator.updateLocations([location('me', 0, epoch)]);
    await coordinator.mergeEvents([sos('a')]);
    await flush();
    client.offline = true;
    await coordinator.acknowledge('a');
    await coordinator.mergeEvents([sos('a', resolved: true, version: 2)]);
    client.routeGate!.complete(client.routeResponse('a'));
    await flush();
    expect(platform.activeSosIds, isEmpty);
    expect(coordinator.state.sos['a']!.resolved, isTrue);
  });
}
