import 'dart:async';

import '../../rides/domain/ride_location_snapshot.dart';
import '../../rides/domain/ride_member.dart';
import '../data/realtime_ride_channel.dart';
import '../domain/live_rider_state.dart';
import '../domain/rider_marker_state.dart';

/// Merges membership-approved live locations into display-ready map markers.
class GroupRideController {
  GroupRideController({
    required this.myMemberId,
    required List<RideMember> members,
    List<RideLocationSnapshot> snapshots = const [],
    Stream<LiveRiderState>? remoteStates,
    Stream<RideChannelConnectionState>? connectionStates,
    DateTime Function()? now,
    PeriodicTimerFactory? timerFactory,
  }) : _now = now ?? DateTime.now,
       _timerFactory = timerFactory ?? Timer.periodic {
    replaceAuthoritativeState(members: members, snapshots: snapshots);
    _remoteSubscription = remoteStates?.listen(_acceptState);
    _connectionSubscription = connectionStates?.listen(_acceptConnection);
    _refreshTimer = _timerFactory(
      const Duration(seconds: 1),
      (_) => _rebuild(),
    );
    scheduleMicrotask(_rebuild);
  }

  static const _freshnessDebounce = Duration(seconds: 3);

  final String myMemberId;
  final DateTime Function() _now;
  final PeriodicTimerFactory _timerFactory;
  final _markers = StreamController<List<RiderMarkerState>>.broadcast();
  final _connectionMessage = StreamController<String?>.broadcast();
  final _states = <String, LiveRiderState>{};
  final _members = <String, RideMember>{};

  StreamSubscription<LiveRiderState>? _remoteSubscription;
  StreamSubscription<RideChannelConnectionState>? _connectionSubscription;
  Timer? _refreshTimer;
  List<RiderMarkerState>? _lastMarkers;
  bool _disposed = false;

  Stream<List<RiderMarkerState>> get markers => _markers.stream;
  Stream<String?> get connectionMessage => _connectionMessage.stream;

  void replaceAuthoritativeState({
    required List<RideMember> members,
    required List<RideLocationSnapshot> snapshots,
  }) {
    if (_disposed) return;
    _members
      ..clear()
      ..addEntries(members.map((member) => MapEntry(member.id, member)));
    _states.removeWhere((memberId, _) => !_members.containsKey(memberId));
    for (final snapshot in snapshots) {
      final state = LiveRiderState.fromSnapshot(snapshot, now: _utcNow());
      if (state != null) _acceptState(state, rebuild: false);
    }
    _rebuild();
  }

  void _acceptState(LiveRiderState state, {bool rebuild = true}) {
    if (_disposed ||
        state.memberId == myMemberId ||
        !_members.containsKey(state.memberId) ||
        !state.isValidAt(_utcNow())) {
      return;
    }
    final previous = _states[state.memberId];
    if (previous != null && !state.recordedAt.isAfter(previous.recordedAt)) {
      return;
    }
    _states[state.memberId] = state;
    if (rebuild) _rebuild();
  }

  void _acceptConnection(RideChannelConnectionState state) {
    if (_disposed || _connectionMessage.isClosed) return;
    _connectionMessage.add(switch (state) {
      RideChannelConnectionState.subscribed => null,
      RideChannelConnectionState.connecting =>
        'Connecting to live rider updates…',
      RideChannelConnectionState.disconnected =>
        'Live rider updates are disconnected.',
      RideChannelConnectionState.error => 'Live rider updates are unavailable.',
    });
  }

  void _rebuild() {
    if (_disposed || _markers.isClosed) return;
    final now = _utcNow();
    final candidate = _freshnessFor(now);
    final freshness = _debouncedFreshness(candidate, now);
    final markers = <RiderMarkerState>[
      for (final member in _members.values)
        if (member.id != myMemberId)
          if (_states[member.id] case final state?)
            RiderMarkerState(
              memberId: member.id,
              displayName: member.displayName,
              avatarPath: member.avatarPath,
              latitude: state.latitude,
              longitude: state.longitude,
              headingDeg: state.headingDeg,
              recordedAt: state.recordedAt,
              freshness: freshness[member.id] ?? RiderFreshness.stale,
            ),
    ];
    if (!_markers.hasListener) {
      _lastMarkers = null;
      return;
    }
    final previous = _lastMarkers;
    if (previous != null && _sameMarkers(previous, markers)) return;
    _lastMarkers = List.unmodifiable(markers);
    _markers.add(markers);
  }

  bool _sameMarkers(
    List<RiderMarkerState> previous,
    List<RiderMarkerState> current,
  ) {
    if (previous.length != current.length) return false;
    for (var index = 0; index < current.length; index++) {
      if (previous[index] != current[index]) return false;
    }
    return true;
  }

  Map<String, RiderFreshness> _freshnessFor(DateTime now) => {
    for (final entry in _states.entries)
      entry.key: switch (now.difference(entry.value.recordedAt.toUtc())) {
        final age when age <= const Duration(seconds: 10) =>
          RiderFreshness.live,
        final age when age <= const Duration(seconds: 30) =>
          RiderFreshness.delayed,
        _ => RiderFreshness.stale,
      },
  };

  Map<String, RiderFreshness> _debouncedFreshness(
    Map<String, RiderFreshness> candidate,
    DateTime now,
  ) {
    // Freshness is per marker. The compact state maps below keep a candidate
    // only while the candidate freshness remains unchanged.
    final result = <String, RiderFreshness>{};
    for (final entry in candidate.entries) {
      final key = entry.key;
      final current = _displayedFreshnessByMember[key] ?? entry.value;
      if (current == entry.value) {
        _pendingFreshnessByMember.remove(key);
        _pendingSinceByMember.remove(key);
      } else if (_pendingFreshnessByMember[key] != entry.value) {
        _pendingFreshnessByMember[key] = entry.value;
        _pendingSinceByMember[key] = now;
      } else if (!now.isBefore(
        _pendingSinceByMember[key]!.add(_freshnessDebounce),
      )) {
        _displayedFreshnessByMember[key] = entry.value;
        _pendingFreshnessByMember.remove(key);
        _pendingSinceByMember.remove(key);
      }
      _displayedFreshnessByMember.putIfAbsent(key, () => entry.value);
      result[key] = _displayedFreshnessByMember[key]!;
    }
    _displayedFreshnessByMember.removeWhere(
      (key, _) => !candidate.containsKey(key),
    );
    _pendingFreshnessByMember.removeWhere(
      (key, _) => !candidate.containsKey(key),
    );
    _pendingSinceByMember.removeWhere((key, _) => !candidate.containsKey(key));
    return result;
  }

  final _displayedFreshnessByMember = <String, RiderFreshness>{};
  final _pendingFreshnessByMember = <String, RiderFreshness>{};
  final _pendingSinceByMember = <String, DateTime>{};

  DateTime _utcNow() => _now().toUtc();

  void stopRefreshTimer() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    stopRefreshTimer();
    await _remoteSubscription?.cancel();
    await _connectionSubscription?.cancel();
    await _markers.close();
    await _connectionMessage.close();
  }
}
