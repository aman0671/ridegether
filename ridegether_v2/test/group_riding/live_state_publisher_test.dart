import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/group_riding/application/live_state_publisher.dart';
import 'package:ridegether_v2/features/group_riding/data/realtime_ride_channel.dart';
import 'package:ridegether_v2/features/group_riding/domain/live_rider_state.dart';
import 'package:ridegether_v2/features/ride_events/domain/ride_event.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_location.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_progress_sample.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_status.dart';

void main() {
  final now = DateTime.utc(2026, 9, 18, 12);

  test('each clock publishes the newest valid navigation sample at its own cadence', () async {
    final progress = StreamController<NavigationProgressSample>();
    final timers = FakePeriodicTimers();
    final channel = FakeRideChannel();
    final snapshots = FakeSnapshotPublisher();
    final publisher = LiveStatePublisher(
      rideId: 'ride-1',
      memberId: 'member-1',
      channel: channel,
      snapshots: snapshots,
      timerFactory: timers.create,
      now: () => now,
    );

    publisher.start(progress.stream);
    progress.add(sample(1));
    progress.add(sample(2));
    progress.add(sample(3));
    await Future<void>.delayed(Duration.zero);

    timers.timer(const Duration(milliseconds: 2500)).fire();
    await Future<void>.delayed(Duration.zero);
    timers.timer(const Duration(seconds: 12)).fire();
    await Future<void>.delayed(Duration.zero);

    expect(channel.sent.single.latitude, 3);
    expect(snapshots.states.single.latitude, 3);
    expect(channel.sent.single.memberId, 'member-1');
    expect(snapshots.rideIds, ['ride-1']);

    await publisher.stop();
    await progress.close();
  });

  test(
    'a snapshot failure reports an error and later broadcasts still run',
    () async {
      final progress = StreamController<NavigationProgressSample>();
      final timers = FakePeriodicTimers();
      final channel = FakeRideChannel();
      final snapshots = FakeSnapshotPublisher(failFirst: true);
      final publisher = LiveStatePublisher(
        rideId: 'ride-1',
        memberId: 'member-1',
        channel: channel,
        snapshots: snapshots,
        timerFactory: timers.create,
        now: () => now,
      );
      final errors = <Object>[];
      final errorsSubscription = publisher.errors.listen(errors.add);

      publisher.start(progress.stream);
      progress.add(sample(3));
      await Future<void>.delayed(Duration.zero);
      timers.timer(const Duration(seconds: 12)).fire();
      await Future<void>.delayed(Duration.zero);
      timers.timer(const Duration(milliseconds: 2500)).fire();
      await Future<void>.delayed(Duration.zero);

      expect(errors, hasLength(1));
      expect(channel.sent, hasLength(1));
      expect(channel.sent.single.latitude, 3);

      await errorsSubscription.cancel();
      await publisher.stop();
      await progress.close();
    },
  );

  test(
    'a broadcast failure reports an error and later snapshots still run',
    () async {
      final progress = StreamController<NavigationProgressSample>();
      final timers = FakePeriodicTimers();
      final channel = FakeRideChannel(failFirst: true);
      final snapshots = FakeSnapshotPublisher();
      final publisher = LiveStatePublisher(
        rideId: 'ride-1',
        memberId: 'member-1',
        channel: channel,
        snapshots: snapshots,
        timerFactory: timers.create,
        now: () => now,
      );
      final errors = <Object>[];
      final errorsSubscription = publisher.errors.listen(errors.add);

      publisher.start(progress.stream);
      progress.add(sample(3));
      await Future<void>.delayed(Duration.zero);
      timers.timer(const Duration(milliseconds: 2500)).fire();
      await Future<void>.delayed(Duration.zero);
      timers.timer(const Duration(seconds: 12)).fire();
      await Future<void>.delayed(Duration.zero);

      expect(errors, hasLength(1));
      expect(snapshots.states, hasLength(1));
      expect(snapshots.states.single.latitude, 3);

      await errorsSubscription.cancel();
      await publisher.stop();
      await progress.close();
    },
  );

  test(
    'pause suppresses both outputs and resume uses the newest sample',
    () async {
      final progress = StreamController<NavigationProgressSample>();
      final timers = FakePeriodicTimers();
      final channel = FakeRideChannel();
      final snapshots = FakeSnapshotPublisher();
      final publisher = LiveStatePublisher(
        rideId: 'ride-1',
        memberId: 'member-1',
        channel: channel,
        snapshots: snapshots,
        timerFactory: timers.create,
        now: () => now,
      );

      publisher.start(progress.stream);
      progress.add(sample(1));
      await Future<void>.delayed(Duration.zero);
      publisher.pause();
      timers.fireAll();
      progress.add(sample(2));
      await Future<void>.delayed(Duration.zero);
      publisher.resume();
      timers.timer(const Duration(milliseconds: 2500)).fire();
      timers.timer(const Duration(seconds: 12)).fire();
      await Future<void>.delayed(Duration.zero);

      expect(channel.sent.single.latitude, 2);
      expect(snapshots.states.single.latitude, 2);

      await publisher.stop();
      await progress.close();
    },
  );

  test('stop prevents all later clock outputs', () async {
    final progress = StreamController<NavigationProgressSample>();
    final timers = FakePeriodicTimers();
    final channel = FakeRideChannel();
    final snapshots = FakeSnapshotPublisher();
    final publisher = LiveStatePublisher(
      rideId: 'ride-1',
      memberId: 'member-1',
      channel: channel,
      snapshots: snapshots,
      timerFactory: timers.create,
      now: () => now,
    );

    publisher.start(progress.stream);
    progress.add(sample(1));
    await Future<void>.delayed(Duration.zero);
    await publisher.stop();
    timers.fireAll();
    await Future<void>.delayed(Duration.zero);

    expect(channel.sent, isEmpty);
    expect(snapshots.states, isEmpty);
    await progress.close();
  });

  test('dispose closes errors and prevents all later work', () async {
    final progress = StreamController<NavigationProgressSample>();
    final timers = FakePeriodicTimers();
    final channel = FakeRideChannel(failFirst: true);
    final snapshots = FakeSnapshotPublisher();
    final publisher = LiveStatePublisher(
      rideId: 'ride-1',
      memberId: 'member-1',
      channel: channel,
      snapshots: snapshots,
      timerFactory: timers.create,
      now: () => now,
    );
    final errorsDone = expectLater(publisher.errors, emitsDone);

    publisher.start(progress.stream);
    progress.add(sample(1));
    await Future<void>.delayed(Duration.zero);
    await publisher.dispose();
    await publisher.dispose();
    publisher.resume();
    publisher.start(progress.stream);
    progress.add(sample(2));
    timers.fireAll();
    await Future<void>.delayed(Duration.zero);

    await errorsDone;
    expect(timers.timers.every((timer) => !timer.isActive), isTrue);
    expect(channel.sent, isEmpty);
    expect(snapshots.states, isEmpty);
    await progress.close();
  });
}

NavigationProgressSample sample(double latitude) => NavigationProgressSample(
  location: NavigationLocation(
    latitude: latitude,
    longitude: 77.5946,
    recordedAt: DateTime.utc(2026, 9, 18, 11, 59, 55),
  ),
  routeProgressM: 321.5,
  navigationState: NavigationStatus.onRoute,
  routeVersion: 1,
);

class FakeRideChannel implements RealtimeRideChannel {
  FakeRideChannel({this.failFirst = false});

  final bool failFirst;
  final sent = <LiveRiderState>[];

  @override
  Stream<RideChannelConnectionState> get connectionStates =>
      const Stream.empty();

  @override
  Stream<LiveRiderState> get states => const Stream.empty();

  @override
  Stream<RideEvent> get events => const Stream.empty();

  @override
  Stream<RideEventAcknowledgement> get acknowledgements => const Stream.empty();

  @override
  Stream<void> get membershipChanges => const Stream.empty();

  @override
  Future<void> connect() async {}

  @override
  Future<void> dispose() async {}

  @override
  Future<void> send(LiveRiderState state) async {
    sent.add(state);
    if (failFirst && sent.length == 1) throw StateError('broadcast failed');
  }
}

class FakeSnapshotPublisher implements LiveStateSnapshotPublisher {
  FakeSnapshotPublisher({this.failFirst = false});

  final bool failFirst;
  final rideIds = <String>[];
  final states = <LiveRiderState>[];

  @override
  Future<void> publishLocation(String rideId, LiveRiderState state) async {
    rideIds.add(rideId);
    states.add(state);
    if (failFirst && states.length == 1) throw StateError('snapshot failed');
  }
}

class FakePeriodicTimers {
  final timers = <FakeTimer>[];

  Timer create(Duration interval, void Function(Timer timer) callback) {
    final timer = FakeTimer(interval, callback);
    timers.add(timer);
    return timer;
  }

  FakeTimer timer(Duration interval) =>
      timers.lastWhere((timer) => timer.interval == interval && timer.isActive);

  void fireAll() {
    for (final timer in List<FakeTimer>.from(timers)) {
      timer.fire();
    }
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
