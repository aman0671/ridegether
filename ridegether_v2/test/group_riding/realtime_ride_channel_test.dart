import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:ridegether_v2/features/group_riding/data/realtime_ride_channel.dart';
import 'package:ridegether_v2/features/group_riding/domain/live_rider_state.dart';
import 'package:ridegether_v2/features/ride_events/domain/ride_event.dart';

void main() {
  final now = DateTime.utc(2026, 9, 18, 12);
  final remoteState = LiveRiderState(
    memberId: 'member-2',
    latitude: 12.9716,
    longitude: 77.5946,
    routeProgressM: 321.5,
    navigationState: 'onRoute',
    routeVersion: 1,
    recordedAt: DateTime.utc(2026, 9, 18, 11, 59, 55),
  );

  test(
    'connects to the private position topic and emits only valid remote states',
    () async {
      final timers = FakePeriodicTimers();
      final adapters = FakeAdapters();
      final channel = SupabaseRealtimeRideChannel(
        rideId: 'ride-1',
        memberId: 'member-1',
        adapterFactory: adapters.create,
        timerFactory: timers.create,
        now: () => now,
      );
      final received = <LiveRiderState>[];
      final subscription = channel.states.listen(received.add);

      await channel.connect();
      adapters.adapters.single.emit({
        'type': 'broadcast',
        'event': 'position',
        'payload': remoteState.toJson(),
      });
      adapters.adapters.single.emit({
        ...remoteState.toJson(),
        'memberId': 'member-1',
      });
      adapters.adapters.single.emit({...remoteState.toJson(), 'latitude': 91});
      await Future<void>.delayed(Duration.zero);

      expect(adapters.requests, [
        const AdapterRequest(
          topic: 'ride:ride-1:member:member-1:live',
          isPrivate: true,
          ack: true,
          self: false,
        ),
      ]);
      expect(adapters.adapters.single.subscribed, isTrue);
      expect(timers.timers.single.interval, const Duration(minutes: 5));
      expect(received, [remoteState]);

      await subscription.cancel();
      await channel.dispose();
    },
  );

  test(
    'actual adapter publishes positions through the authenticated delegate',
    () async {
      final client = SupabaseClient(
        'https://example.supabase.co',
        'public-fixture',
      );
      final published = <Map<String, dynamic>>[];
      final adapter = SupabaseRealtimeChannelAdapter(
        client: client,
        topic: 'ride:ride-1:member:member-1:live',
        isPrivate: true,
        ack: true,
        self: false,
        publishPosition: (payload) async => published.add(payload),
      );
      await adapter.send(remoteState.toJson());
      expect(published, [remoteState.toJson()]);
      await adapter.dispose();
      await client.dispose();
    },
  );

  test('authorization renewal disposes before creating a fresh serialized subscription', () async {
    final timers = FakePeriodicTimers();
    final adapters = FakeAdapters(delayFirstDispose: true);
    final channel = SupabaseRealtimeRideChannel(
      rideId: 'ride-1',
      memberId: 'member-1',
      adapterFactory: adapters.create,
      timerFactory: timers.create,
      now: () => now,
    );

    await channel.connect();
    timers.timers.single.fire();
    await Future<void>.delayed(Duration.zero);

    expect(adapters.adapters, hasLength(1));
    expect(adapters.adapters.single.disposeCalls, 1);
    expect(adapters.maxActiveSubscriptions, 1);

    adapters.adapters.single.finishDispose();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(adapters.adapters, hasLength(2));
    expect(adapters.adapters.first.disposed, isTrue);
    expect(adapters.adapters.last.subscribed, isTrue);
    expect(adapters.maxActiveSubscriptions, 1);
    expect(
      adapters.requests.last,
      const AdapterRequest(
        topic: 'ride:ride-1:member:member-1:live',
        isPrivate: true,
        ack: true,
        self: false,
      ),
    );

    await channel.dispose();
  });

  test(
    'disposing cancels authorization renewal and ignores late status events',
    () async {
      final timers = FakePeriodicTimers();
      final adapters = FakeAdapters();
      final channel = SupabaseRealtimeRideChannel(
        rideId: 'ride-1',
        memberId: 'member-1',
        adapterFactory: adapters.create,
        timerFactory: timers.create,
        now: () => now,
      );
      final states = <RideChannelConnectionState>[];
      final subscription = channel.connectionStates.listen(states.add);

      await channel.connect();
      await channel.dispose();
      timers.timers.single.fire();
      adapters.adapters.single.status(RealtimeAdapterStatus.error);
      await Future<void>.delayed(Duration.zero);

      expect(timers.timers.single.isActive, isFalse);
      expect(adapters.adapters, hasLength(1));
      expect(states, contains(RideChannelConnectionState.subscribed));
      expect(states, isNot(contains(RideChannelConnectionState.error)));

      await subscription.cancel();
    },
  );

  test('emits validated ride events on the distinct event stream', () async {
    final adapters = FakeAdapters();
    final channel = SupabaseRealtimeRideChannel(
      rideId: 'ride-1',
      memberId: 'member-1',
      adapterFactory: adapters.create,
      timerFactory: FakePeriodicTimers().create,
      now: () => now,
    );
    final received = <RideEvent>[];
    final subscription = channel.events.listen(received.add);

    await channel.connect();
    adapters.adapters.single.emitEvent({
      'id': 'event-1',
      'rideId': 'ride-1',
      'memberId': 'member-2',
      'type': 'sos',
      'status': 'open',
      'payload': {'severity': 'urgent'},
      'createdAt': '2026-09-18T12:00:00Z',
      'updatedAt': '2026-09-18T12:00:00Z',
    });
    adapters.adapters.single.emitEvent({
      'id': 'wrong-ride',
      'rideId': 'ride-2',
      'memberId': 'member-2',
      'type': 'sos',
      'status': 'open',
      'createdAt': '2026-09-18T12:00:00Z',
    });
    await Future<void>.delayed(Duration.zero);

    expect(received, hasLength(1));
    expect(received.single.id, 'event-1');
    expect(received.single.isSos, isTrue);

    await subscription.cancel();
    await channel.dispose();
  });

  test(
    'ignores malformed events and still receives the next valid event',
    () async {
      final adapters = FakeAdapters();
      final channel = SupabaseRealtimeRideChannel(
        rideId: 'ride-1',
        memberId: 'member-1',
        adapterFactory: adapters.create,
        timerFactory: FakePeriodicTimers().create,
        now: () => now,
      );
      final received = <RideEvent>[];
      final subscription = channel.events.listen(received.add);
      await channel.connect();

      adapters.adapters.single.emitEvent({
        'id': 'bad-event',
        'rideId': 'ride-1',
        'memberId': 'member-2',
        'type': 'sos',
        'status': 'open',
        'createdAt': 123,
      });
      adapters.adapters.single.emitEvent({
        'id': 'bad-message',
        'rideId': 'ride-1',
        'memberId': 'member-2',
        'type': 'talk',
        'status': 'open',
        'createdAt': '2026-09-18T12:00:00Z',
        'payload': {'text': 123},
      });
      adapters.adapters.single.emitEvent({
        'id': 'valid-event',
        'rideId': 'ride-1',
        'memberId': 'member-2',
        'type': 'sos',
        'status': 'open',
        'createdAt': '2026-09-18T12:00:00Z',
      });
      await Future<void>.delayed(Duration.zero);

      expect(received.map((event) => event.id), ['valid-event']);
      await subscription.cancel();
      await channel.dispose();
    },
  );

  test(
    'unwraps the SDK broadcast envelope before parsing ride events',
    () async {
      final adapters = FakeAdapters();
      final channel = SupabaseRealtimeRideChannel(
        rideId: 'ride-1',
        memberId: 'member-1',
        adapterFactory: adapters.create,
        timerFactory: FakePeriodicTimers().create,
        now: () => now,
      );
      final received = <RideEvent>[];
      final subscription = channel.events.listen(received.add);

      await channel.connect();
      adapters.adapters.single.emitEvent({
        'type': 'broadcast',
        'event': 'ride_event',
        'payload': {
          'id': 'event-1',
          'rideId': 'ride-1',
          'memberId': 'member-2',
          'type': 'talk',
          'status': 'open',
          'payload': {'text': 'Group update'},
          'createdAt': '2026-09-18T12:00:00Z',
          'updatedAt': '2026-09-18T12:00:00Z',
        },
      });
      await Future<void>.delayed(Duration.zero);

      expect(received, hasLength(1));
      expect(received.single.id, 'event-1');
      expect(received.single.isGroupMessage, isTrue);

      await subscription.cancel();
      await channel.dispose();
    },
  );

  test('unwraps the SDK broadcast envelope for membership changes', () async {
    final adapters = FakeAdapters();
    final channel = SupabaseRealtimeRideChannel(
      rideId: 'ride-1',
      memberId: 'member-1',
      adapterFactory: adapters.create,
      timerFactory: FakePeriodicTimers().create,
      now: () => now,
    );
    var changeCount = 0;
    final subscription = channel.membershipChanges.listen((_) {
      changeCount++;
    });

    await channel.connect();
    adapters.adapters.single.emitMembershipChange({
      'type': 'broadcast',
      'event': 'member_joined',
      'payload': {'rideId': 'ride-1', 'id': 'member-2'},
    });
    await Future<void>.delayed(Duration.zero);

    expect(changeCount, 1);

    await subscription.cancel();
    await channel.dispose();
  });

  test('emits acknowledgements for this ride on the distinct acknowledgement stream', () async {
    final adapters = FakeAdapters();
    final channel = SupabaseRealtimeRideChannel(
      rideId: 'ride-1',
      memberId: 'member-1',
      adapterFactory: adapters.create,
      timerFactory: FakePeriodicTimers().create,
      now: () => now,
    );
    final received = <RideEventAcknowledgement>[];
    final subscription = channel.acknowledgements.listen(received.add);

    await channel.connect();
    adapters.adapters.single.emitAcknowledgement({
      'type': 'broadcast',
      'event': 'ride_event_acknowledgement',
      'payload': {
        'rideId': 'ride-1',
        'eventId': 'event-1',
        'memberId': 'member-2',
        'acknowledgedAt': '2026-09-21T03:00:00Z',
      },
    });
    adapters.adapters.single.emitAcknowledgement({
      'rideId': 'ride-2',
      'eventId': 'wrong-ride-event',
      'memberId': 'member-3',
      'acknowledgedAt': '2026-09-21T03:00:01Z',
    });
    await Future<void>.delayed(Duration.zero);

    expect(received, hasLength(1));
    expect(received.single.eventId, 'event-1');
    expect(received.single.memberId, 'member-2');
    expect(received.single.acknowledgedAt, DateTime.utc(2026, 9, 21, 3));

    await subscription.cancel();
    await channel.dispose();
  });
}

class AdapterRequest {
  const AdapterRequest({
    required this.topic,
    required this.isPrivate,
    required this.ack,
    required this.self,
  });

  final String topic;
  final bool isPrivate;
  final bool ack;
  final bool self;

  @override
  bool operator ==(Object other) =>
      other is AdapterRequest &&
      topic == other.topic &&
      isPrivate == other.isPrivate &&
      ack == other.ack &&
      self == other.self;

  @override
  int get hashCode => Object.hash(topic, isPrivate, ack, self);
}

class FakeAdapters {
  FakeAdapters({this.delayFirstDispose = false});

  final bool delayFirstDispose;
  final adapters = <FakeAdapter>[];
  final requests = <AdapterRequest>[];
  int maxActiveSubscriptions = 0;

  RealtimeChannelAdapter create({
    required String topic,
    required bool isPrivate,
    required bool ack,
    required bool self,
  }) {
    requests.add(
      AdapterRequest(topic: topic, isPrivate: isPrivate, ack: ack, self: self),
    );
    final adapter = FakeAdapter(
      delayDispose: delayFirstDispose && adapters.isEmpty,
      onSubscribed: () {
        final active = adapters
            .where((adapter) => adapter.subscribed && !adapter.disposed)
            .length;
        if (active > maxActiveSubscriptions) maxActiveSubscriptions = active;
      },
    );
    adapters.add(adapter);
    return adapter;
  }
}

class FakeAdapter implements RealtimeChannelAdapter {
  FakeAdapter({required this.delayDispose, required this.onSubscribed});

  final bool delayDispose;
  final void Function() onSubscribed;
  final _broadcasts = StreamController<Map<String, dynamic>>.broadcast();
  final _eventBroadcasts = StreamController<Map<String, dynamic>>.broadcast();
  final _acknowledgementBroadcasts =
      StreamController<Map<String, dynamic>>.broadcast();
  final _membershipBroadcasts =
      StreamController<Map<String, dynamic>>.broadcast();
  final _disposeCompleter = Completer<void>();
  void Function(RealtimeAdapterStatus status)? _statusListener;
  bool subscribed = false;
  bool disposed = false;
  int disposeCalls = 0;

  @override
  Stream<Map<String, dynamic>> get broadcasts => _broadcasts.stream;

  @override
  Stream<Map<String, dynamic>> get eventBroadcasts => _eventBroadcasts.stream;

  @override
  Stream<Map<String, dynamic>> get acknowledgementBroadcasts =>
      _acknowledgementBroadcasts.stream;

  @override
  Stream<Map<String, dynamic>> get membershipBroadcasts =>
      _membershipBroadcasts.stream;

  void emit(Map<String, dynamic> payload) => _broadcasts.add(payload);

  void emitEvent(Map<String, dynamic> payload) => _eventBroadcasts.add(payload);

  void emitAcknowledgement(Map<String, dynamic> payload) =>
      _acknowledgementBroadcasts.add(payload);

  void emitMembershipChange(Map<String, dynamic> payload) =>
      _membershipBroadcasts.add(payload);

  void status(RealtimeAdapterStatus status) => _statusListener?.call(status);

  void finishDispose() {
    if (!_disposeCompleter.isCompleted) _disposeCompleter.complete();
  }

  @override
  Future<void> subscribe(
    void Function(RealtimeAdapterStatus status) onStatus,
  ) async {
    _statusListener = onStatus;
    subscribed = true;
    onSubscribed();
    onStatus(RealtimeAdapterStatus.subscribed);
  }

  @override
  Future<void> send(Map<String, dynamic> payload) async {}

  @override
  Future<void> dispose() async {
    disposeCalls++;
    if (delayDispose) await _disposeCompleter.future;
    disposed = true;
    await _broadcasts.close();
    await _eventBroadcasts.close();
    await _acknowledgementBroadcasts.close();
    await _membershipBroadcasts.close();
  }
}

class FakePeriodicTimers {
  final timers = <FakeTimer>[];

  Timer create(Duration interval, void Function(Timer timer) callback) {
    final timer = FakeTimer(interval, callback);
    timers.add(timer);
    return timer;
  }
}

class FakeTimer implements Timer {
  FakeTimer(this.interval, this._callback);

  final Duration interval;
  final void Function(Timer timer) _callback;
  bool _active = true;

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;

  @override
  void cancel() => _active = false;

  void fire() {
    if (_active) _callback(this);
  }
}
