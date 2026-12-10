import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/group_riding/data/realtime_ride_channel.dart';
import 'package:ridegether_v2/features/group_riding/domain/live_rider_state.dart';
import 'package:ridegether_v2/features/ride_alerts/application/ride_alert_platform.dart';
import 'package:ridegether_v2/features/ride_alerts/application/ride_alert_runtime_controller.dart';
import 'package:ridegether_v2/features/ride_alerts/domain/pending_sos_acknowledgement.dart';
import 'package:ridegether_v2/features/ride_events/domain/ride_event.dart';
import 'package:ridegether_v2/features/rides/application/ride_session_controller.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';

import '../rides/ride_session_controller_test.dart' as fixtures;

void main() {
  test('presents remote messages and SOS without a phone widget', () async {
    final client = _StateClient();
    final api = RideApi(client);
    final session = RideSessionController(api);
    await session.restoreActiveRide('ride-1', 'me');
    final platform = _RecordingPlatform();
    final channel = _FakeChannel();
    final runtime = RideAlertRuntimeController(
      sessionController: session,
      rideApi: api,
      platform: platform,
      channelFactory: ({required rideId, required memberId}) => channel,
    );
    addTearDown(() async {
      await runtime.dispose();
      session.dispose();
      await platform.close();
    });

    await runtime.start();
    channel.emitEvent(_event(id: 'message-1', type: 'talk'));
    channel.emitEvent(_event(id: 'sos-1', type: 'sos'));
    await Future<void>.delayed(Duration.zero);
    await runtime.settled;

    expect(platform.playedMessageIds, ['message-1']);
    expect(platform.activeSosIds, {'sos-1'});
    expect(channel.disposeCalls, 0);
  });

  test('failed alert startup is retried with a working pipeline', () async {
    final api = RideApi(_StateClient());
    final session = RideSessionController(api);
    await session.restoreActiveRide('ride-1', 'me');
    final platform = _RecordingPlatform()..failNextStart = true;
    final channels = <_FakeChannel>[];
    final runtime = RideAlertRuntimeController(
      sessionController: session,
      rideApi: api,
      platform: platform,
      channelFactory: ({required rideId, required memberId}) {
        final channel = _FakeChannel();
        channels.add(channel);
        return channel;
      },
    );
    addTearDown(() async {
      await runtime.dispose();
      session.dispose();
      await platform.close();
    });

    await expectLater(runtime.start(), throwsStateError);
    expect(runtime.coordinator, isNull);
    expect(channels.single.disposeCalls, 1);
    expect(platform.endRideCalls, 0);

    await runtime.start();
    expect(platform.startRideCalls, 2);
    expect(channels, hasLength(2));
    channels.last.emitEvent(_event(id: 'message-retry', type: 'talk'));
    await Future<void>.delayed(Duration.zero);
    await runtime.settled;
    expect(platform.playedMessageIds, ['message-retry']);
  });

  test(
    'same identity refresh and duplicate delivery reuse one pipeline',
    () async {
      final client = _StateClient();
      final api = RideApi(client);
      final session = RideSessionController(api);
      await session.restoreActiveRide('ride-1', 'me');
      final platform = _RecordingPlatform();
      final channel = _FakeChannel();
      var channelCreations = 0;
      final runtime = RideAlertRuntimeController(
        sessionController: session,
        rideApi: api,
        platform: platform,
        channelFactory: ({required rideId, required memberId}) {
          channelCreations++;
          return channel;
        },
      );
      addTearDown(() async {
        await runtime.dispose();
        session.dispose();
        await platform.close();
      });

      await runtime.start();
      await session.refresh();
      channel.emitConnection(RideChannelConnectionState.subscribed);
      final message = _event(id: 'message-1', type: 'talk');
      channel.emitEvent(message);
      channel.emitEvent(message);
      await Future<void>.delayed(Duration.zero);
      await runtime.settled;

      expect(channelCreations, 1);
      expect(platform.startRideCalls, 1);
      expect(platform.playedMessageIds, ['message-1']);
      expect(client.stateCalls, greaterThanOrEqualTo(3));
    },
  );

  test(
    'identity replacement disposes old channel and starts one new pipeline',
    () async {
      final client = _StateClient();
      final api = RideApi(client);
      final session = RideSessionController(api);
      await session.restoreActiveRide('ride-1', 'me');
      final platform = _RecordingPlatform();
      final channels = <_FakeChannel>[];
      final runtime = RideAlertRuntimeController(
        sessionController: session,
        rideApi: api,
        platform: platform,
        channelFactory: ({required rideId, required memberId}) {
          final channel = _FakeChannel();
          channels.add(channel);
          return channel;
        },
      );
      addTearDown(() async {
        await runtime.dispose();
        session.dispose();
        await platform.close();
      });

      await runtime.start();
      client
        ..rideId = 'ride-2'
        ..memberId = 'me-2';
      await session.restoreActiveRide('ride-2', 'me-2');
      await Future<void>.delayed(Duration.zero);
      await runtime.settled;

      expect(channels, hasLength(2));
      expect(channels.first.disposeCalls, 1);
      expect(platform.startedIdentities, ['ride-1:me', 'ride-2:me-2']);
      expect(platform.endRideCalls, 1);
    },
  );

  test('terminal session clears the runtime-owned alert pipeline', () async {
    final client = _StateClient();
    final api = RideApi(client);
    final session = RideSessionController(api);
    await session.restoreActiveRide('ride-1', 'me');
    final platform = _RecordingPlatform();
    final channel = _FakeChannel();
    final runtime = RideAlertRuntimeController(
      sessionController: session,
      rideApi: api,
      platform: platform,
      channelFactory: ({required rideId, required memberId}) => channel,
    );
    addTearDown(() async {
      await runtime.dispose();
      session.dispose();
      await platform.close();
    });

    await runtime.start();
    session.resetForAuthChange();
    await Future<void>.delayed(Duration.zero);
    await runtime.settled;

    expect(runtime.coordinator, isNull);
    expect(channel.disposeCalls, 1);
    expect(platform.endRideCalls, 1);
  });

  test('waiting room does not start the native alert pipeline', () async {
    final client = _StateClient()..status = 'waiting';
    final api = RideApi(client);
    final session = RideSessionController(api);
    await session.restoreActiveRide('ride-1', 'me');
    final platform = _RecordingPlatform();
    var channelCreations = 0;
    final runtime = RideAlertRuntimeController(
      sessionController: session,
      rideApi: api,
      platform: platform,
      channelFactory: ({required rideId, required memberId}) {
        channelCreations++;
        return _FakeChannel();
      },
    );
    addTearDown(() async {
      await runtime.dispose();
      session.dispose();
      await platform.close();
    });

    await runtime.start();

    expect(session.state.status, RideSessionStatus.waitingRoom);
    expect(channelCreations, 0);
    expect(platform.startRideCalls, 0);
  });

  test('handles car SOS and message actions without a phone widget', () async {
    final client = _StateClient();
    final api = RideApi(client);
    final session = RideSessionController(api);
    await session.restoreActiveRide('ride-1', 'me');
    final platform = _RecordingPlatform();
    final runtime = RideAlertRuntimeController(
      sessionController: session,
      rideApi: api,
      platform: platform,
      channelFactory: ({required rideId, required memberId}) => _FakeChannel(),
    );
    addTearDown(() async {
      await runtime.dispose();
      session.dispose();
      await platform.close();
    });
    await runtime.start();

    platform.emitAction(const RequestSos());
    platform.emitAction(const SelectMessagePreset('stopping'));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await runtime.settled;

    final creates = client.calls
        .where((call) => call['action'] == 'create_event')
        .toList();
    expect(creates, hasLength(2));
    expect(
      creates.map((call) => call['type']),
      containsAll(['sos', 'groupMessage']),
    );
  });

  test(
    'delegates car actions once when the phone handler is attached',
    () async {
      final client = _StateClient();
      final api = RideApi(client);
      final session = RideSessionController(api);
      await session.restoreActiveRide('ride-1', 'me');
      final platform = _RecordingPlatform();
      final runtime = RideAlertRuntimeController(
        sessionController: session,
        rideApi: api,
        platform: platform,
        channelFactory: ({required rideId, required memberId}) =>
            _FakeChannel(),
      );
      final received = <RideAlertAction>[];
      final subscription = runtime.actions.listen(received.add);
      await runtime.start();
      addTearDown(() async {
        await subscription.cancel();
        await runtime.dispose();
        session.dispose();
        await platform.close();
      });

      platform.emitAction(const SelectMessagePreset('stopping'));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await runtime.settled;

      expect(received, hasLength(1));
      expect(received.single, isA<SelectMessagePreset>());
      expect(
        client.calls.where((call) => call['action'] == 'create_event'),
        isEmpty,
      );
    },
  );
}

RideEvent _event({required String id, required String type}) =>
    RideEvent.fromJson({
      'id': id,
      'rideId': 'ride-1',
      'memberId': 'other',
      'type': type,
      'status': 'open',
      'payload': type == 'sos' ? const {} : const {'message': 'Regroup here'},
      'createdAt': '2026-11-20T10:00:00.000Z',
      'updatedAt': '2026-11-20T10:00:00.000Z',
    });

final class _StateClient implements RideApiClient {
  String rideId = 'ride-1';
  String memberId = 'me';
  String status = 'active';
  int stateCalls = 0;
  final calls = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    calls.add(body);
    if (body['action'] == 'create_event') {
      final type = body['type'] as String;
      return {
        'event': {
          'id': body['eventId'],
          'rideId': rideId,
          'memberId': memberId,
          'type': type == 'sos' ? 'sos' : 'talk',
          'status': 'open',
          'payload': body['payload'],
          'createdAt': '2026-11-20T10:00:00.000Z',
          'updatedAt': '2026-11-20T10:00:00.000Z',
        },
      };
    }
    if (body['action'] != 'state') return const {'ok': true};
    stateCalls++;
    return {
      'ride': {...fixtures.rideJson, 'id': rideId, 'status': status},
      'activeRoute': fixtures.canonicalRouteJson,
      'members': [
        {...fixtures.memberJson, 'id': memberId, 'userId': 'user-me'},
        {
          ...fixtures.memberJson,
          'id': 'other',
          'userId': 'user-other',
          'displayName': 'Other Rider',
          'role': 'member',
        },
      ],
      'locations': const [],
      'events': const [],
      'myMemberId': memberId,
    };
  }
}

final class _FakeChannel implements RealtimeRideChannel {
  final _states = StreamController<LiveRiderState>.broadcast();
  final _events = StreamController<RideEvent>.broadcast();
  final _acknowledgements =
      StreamController<RideEventAcknowledgement>.broadcast();
  final _membershipChanges = StreamController<void>.broadcast();
  final _connections = StreamController<RideChannelConnectionState>.broadcast();
  int disposeCalls = 0;

  @override
  Stream<LiveRiderState> get states => _states.stream;
  @override
  Stream<RideEvent> get events => _events.stream;
  @override
  Stream<RideEventAcknowledgement> get acknowledgements =>
      _acknowledgements.stream;
  @override
  Stream<void> get membershipChanges => _membershipChanges.stream;
  @override
  Stream<RideChannelConnectionState> get connectionStates =>
      _connections.stream;

  @override
  Future<void> connect() async {
    _connections.add(RideChannelConnectionState.subscribed);
  }

  void emitEvent(RideEvent event) => _events.add(event);
  void emitConnection(RideChannelConnectionState state) =>
      _connections.add(state);

  @override
  Future<void> send(LiveRiderState state) async {}

  @override
  Future<void> dispose() async {
    disposeCalls++;
    await _states.close();
    await _events.close();
    await _acknowledgements.close();
    await _membershipChanges.close();
    await _connections.close();
  }
}

final class _RecordingPlatform implements RideAlertPlatform {
  final _actions = StreamController<RideAlertAction>.broadcast();
  final playedMessageIds = <String>[];
  final activeSosIds = <String>{};
  final startedIdentities = <String>[];
  bool failNextStart = false;
  int startRideCalls = 0;
  int endRideCalls = 0;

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
  }) async {
    startRideCalls++;
    if (failNextStart) {
      failNextStart = false;
      throw StateError('alert start failed');
    }
    startedIdentities.add('$rideId:$memberId');
  }

  @override
  Future<void> stopRide() async {}
  @override
  Future<void> endRide() async {
    endRideCalls++;
  }

  @override
  Future<void> playMessage({
    required String eventId,
    required String sender,
    required String text,
  }) async => playedMessageIds.add(eventId);
  @override
  Future<void> activateSos(SosAlertPresentation alert) async =>
      activeSosIds.add(alert.eventId);
  @override
  Future<void> updateSos(SosAlertPresentation alert) async {
    if (alert.resolved || alert.acknowledged) {
      activeSosIds.remove(alert.eventId);
    }
  }

  @override
  Future<void> acknowledgeSosLocally(
    PendingSosAcknowledgement acknowledgement,
  ) async => activeSosIds.remove(acknowledgement.eventId);
  @override
  Future<void> resolveSos(String eventId) async => activeSosIds.remove(eventId);
  @override
  Future<List<PendingSosAcknowledgement>> pendingAcknowledgements() async =>
      const [];
  @override
  Future<void> completeAcknowledgement(
    PendingSosAcknowledgement acknowledgement,
  ) async {}
  @override
  Future<RideAlertSnapshot?> loadSnapshot() async => null;
  @override
  Future<void> saveSnapshot(RideAlertSnapshot snapshot) async {}

  void emitAction(RideAlertAction action) => _actions.add(action);

  Future<void> close() => _actions.close();
}
