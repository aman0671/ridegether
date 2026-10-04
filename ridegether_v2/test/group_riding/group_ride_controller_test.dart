import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/group_riding/application/group_ride_controller.dart';
import 'package:ridegether_v2/features/group_riding/data/realtime_ride_channel.dart';
import 'package:ridegether_v2/features/group_riding/domain/live_rider_state.dart';
import 'package:ridegether_v2/features/group_riding/domain/rider_marker_state.dart';
import 'package:ridegether_v2/features/rides/domain/ride_location_snapshot.dart';
import 'package:ridegether_v2/features/rides/domain/ride_member.dart';

void main() {
  final baseTime = DateTime.utc(2026, 9, 18, 12);

  RideMember member(String id, String name) => RideMember(
    id: id,
    rideId: 'ride-1',
    userId: 'user-$id',
    displayName: name,
    role: 'rider',
    joinedAt: baseTime,
  );

  LiveRiderState state(
    String id,
    DateTime recordedAt, {
    double latitude = 12,
  }) => LiveRiderState(
    memberId: id,
    latitude: latitude,
    longitude: 77,
    routeProgressM: 100,
    navigationState: 'onRoute',
    routeVersion: 1,
    recordedAt: recordedAt,
  );

  test(
    'merges only newer states for active riders other than the current rider',
    () async {
      var now = baseTime;
      final remote = StreamController<LiveRiderState>();
      final controller = GroupRideController(
        myMemberId: 'me',
        members: [member('me', 'Me'), member('other', 'Aman Kumar')],
        remoteStates: remote.stream,
        now: () => now,
      );
      final emitted = <List<RiderMarkerState>>[];
      final subscription = controller.markers.listen(emitted.add);

      remote.add(state('me', now));
      remote.add(state('unknown', now));
      remote.add(state('other', now, latitude: 12.5));
      remote.add(
        state('other', now.subtract(const Duration(seconds: 1)), latitude: 11),
      );
      remote.add(
        state('other', now.add(const Duration(seconds: 31)), latitude: 13),
      );
      await Future<void>.delayed(Duration.zero);

      expect(emitted.last, [
        isA<RiderMarkerState>()
            .having((marker) => marker.memberId, 'member ID', 'other')
            .having((marker) => marker.latitude, 'latest latitude', 12.5),
      ]);

      await subscription.cancel();
      await remote.close();
      await controller.dispose();
    },
  );

  test(
    'uses complete authoritative snapshots and removes departed riders',
    () async {
      final controller = GroupRideController(
        myMemberId: 'me',
        members: [member('me', 'Me'), member('other', 'Prince')],
        snapshots: [
          RideLocationSnapshot(
            rideId: 'ride-1',
            memberId: 'other',
            latitude: 12.5,
            longitude: 77,
            recordedAt: baseTime,
            routeProgressM: 100,
            navigationState: 'onRoute',
            routeVersion: 1,
          ),
        ],
        now: () => baseTime,
      );
      final emitted = <List<RiderMarkerState>>[];
      final subscription = controller.markers.listen(emitted.add);
      await Future<void>.delayed(Duration.zero);

      expect(emitted.last.single.memberId, 'other');
      controller.replaceAuthoritativeState(
        members: [member('me', 'Me')],
        snapshots: [],
      );
      await Future<void>.delayed(Duration.zero);
      expect(emitted.last, isEmpty);

      await subscription.cancel();
      await controller.dispose();
    },
  );

  test(
    'an older recovery snapshot cannot replace a newer live state',
    () async {
      var now = baseTime.add(const Duration(seconds: 2));
      final remote = StreamController<LiveRiderState>();
      final controller = GroupRideController(
        myMemberId: 'me',
        members: [member('me', 'Me'), member('other', 'Prince')],
        remoteStates: remote.stream,
        now: () => now,
      );
      final emitted = <List<RiderMarkerState>>[];
      final subscription = controller.markers.listen(emitted.add);
      remote.add(
        state('other', baseTime.add(const Duration(seconds: 1)), latitude: 13),
      );
      await Future<void>.delayed(Duration.zero);

      controller.replaceAuthoritativeState(
        members: [member('me', 'Me'), member('other', 'Prince')],
        snapshots: [
          RideLocationSnapshot(
            rideId: 'ride-1',
            memberId: 'other',
            latitude: 11,
            longitude: 77,
            recordedAt: baseTime,
            routeProgressM: 100,
            navigationState: 'onRoute',
            routeVersion: 1,
          ),
        ],
      );
      await Future<void>.delayed(Duration.zero);

      expect(emitted.last.single.latitude, 13);

      await subscription.cancel();
      await remote.close();
      await controller.dispose();
    },
  );

  test('debounces live, delayed, and stale freshness transitions for three seconds', () async {
    var now = baseTime;
    final timers = _FakeTimers();
    final remote = StreamController<LiveRiderState>();
    final controller = GroupRideController(
      myMemberId: 'me',
      members: [member('me', 'Me'), member('other', 'Q')],
      remoteStates: remote.stream,
      now: () => now,
      timerFactory: timers.create,
    );
    final emitted = <List<RiderMarkerState>>[];
    final subscription = controller.markers.listen(emitted.add);
    remote.add(state('other', baseTime));
    await Future<void>.delayed(Duration.zero);

    expect(emitted.last.single.freshness, RiderFreshness.live);
    now = baseTime.add(const Duration(seconds: 11));
    timers.fire();
    now = now.add(const Duration(seconds: 2));
    timers.fire();
    expect(emitted.last.single.freshness, RiderFreshness.live);
    now = now.add(const Duration(seconds: 1));
    timers.fire();
    await Future<void>.delayed(Duration.zero);
    expect(emitted.last.single.freshness, RiderFreshness.delayed);

    now = baseTime.add(const Duration(seconds: 31));
    timers.fire();
    now = now.add(const Duration(seconds: 3));
    timers.fire();
    await Future<void>.delayed(Duration.zero);
    expect(emitted.last.single.freshness, RiderFreshness.stale);

    await subscription.cancel();
    await remote.close();
    await controller.dispose();
    expect(timers.timer.isActive, isFalse);
  });

  test('timer ticks do not emit unchanged marker lists', () async {
    var now = baseTime;
    final timers = _FakeTimers();
    final controller = GroupRideController(
      myMemberId: 'me',
      members: [member('me', 'Me'), member('other', 'Q')],
      snapshots: [
        RideLocationSnapshot(
          rideId: 'ride-1',
          memberId: 'other',
          latitude: 12,
          longitude: 77,
          recordedAt: baseTime,
        ),
      ],
      now: () => now,
      timerFactory: timers.create,
    );
    final emitted = <List<RiderMarkerState>>[];
    final subscription = controller.markers.listen(emitted.add);
    await Future<void>.delayed(Duration.zero);
    expect(emitted, hasLength(1));

    now = now.add(const Duration(seconds: 1));
    timers.fire();
    await Future<void>.delayed(Duration.zero);

    expect(emitted, hasLength(1));
    await subscription.cancel();
    await controller.dispose();
  });

  test('reports channel status and closes marker output on disposal', () async {
    final channelStates = StreamController<RideChannelConnectionState>();
    final controller = GroupRideController(
      myMemberId: 'me',
      members: [member('me', 'Me')],
      connectionStates: channelStates.stream,
      now: () => baseTime,
    );
    final messages = <String?>[];
    final markerDone = Completer<void>();
    final messageSubscription = controller.connectionMessage.listen(
      messages.add,
    );
    final markerSubscription = controller.markers.listen(
      null,
      onDone: markerDone.complete,
    );
    channelStates.add(RideChannelConnectionState.error);
    await Future<void>.delayed(Duration.zero);
    expect(messages.last, 'Live rider updates are unavailable.');

    await controller.dispose();
    await markerDone.future;
    await markerSubscription.cancel();
    await messageSubscription.cancel();
    await channelStates.close();
  });
}

class _FakeTimers {
  late final _FakeTimer timer;

  Timer create(Duration interval, void Function(Timer) callback) {
    timer = _FakeTimer(interval, callback);
    return timer;
  }

  void fire() => timer.fire();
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
