import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../domain/live_rider_state.dart';
import '../../ride_events/domain/ride_event.dart';

typedef PeriodicTimerFactory = Timer Function(
  Duration interval,
  void Function(Timer timer) callback,
);

typedef RealtimeChannelAdapterFactory = RealtimeChannelAdapter Function({
  required String topic,
  required bool isPrivate,
  required bool ack,
  required bool self,
});

enum RideChannelConnectionState { connecting, subscribed, disconnected, error }

enum RealtimeAdapterStatus { subscribed, error, closed, timedOut }

abstract interface class RealtimeRideChannel {
  Stream<LiveRiderState> get states;
  Stream<RideEvent> get events;
  Stream<RideEventAcknowledgement> get acknowledgements;

  /// Fires (with no payload) whenever a member joins or leaves the ride, so a
  /// listener can trigger one immediate authoritative `state` refresh.
  Stream<void> get membershipChanges;
  Stream<RideChannelConnectionState> get connectionStates;
  Future<void> connect();
  Future<void> send(LiveRiderState state);
  Future<void> dispose();
}

abstract interface class RealtimeChannelAdapter {
  Stream<Map<String, dynamic>> get broadcasts;
  Stream<Map<String, dynamic>> get eventBroadcasts;
  Stream<Map<String, dynamic>> get acknowledgementBroadcasts;
  Stream<Map<String, dynamic>> get membershipBroadcasts;
  Future<void> subscribe(void Function(RealtimeAdapterStatus status) onStatus);
  Future<void> send(Map<String, dynamic> payload);
  Future<void> dispose();
}

/// Owns a private ride channel and periodically recreates it for fresh RLS checks.
class SupabaseRealtimeRideChannel implements RealtimeRideChannel {
  factory SupabaseRealtimeRideChannel({
    required String rideId,
    required String memberId,
    required RealtimeChannelAdapterFactory adapterFactory,
    PeriodicTimerFactory timerFactory = Timer.periodic,
    DateTime Function()? now,
    Duration authorizationRefreshInterval = const Duration(minutes: 5),
  }) => SupabaseRealtimeRideChannel._(
    rideId,
    memberId,
    adapterFactory,
    timerFactory,
    now,
    authorizationRefreshInterval,
  );

  SupabaseRealtimeRideChannel._(
    this.rideId,
    this.memberId,
    this._adapterFactory,
    this._timerFactory,
    DateTime Function()? now,
    this._authorizationRefreshInterval,
  ) : _now = now ?? DateTime.now;

  factory SupabaseRealtimeRideChannel.fromSupabase({
    required SupabaseClient client,
    required String rideId,
    required String memberId,
    required Future<void> Function(LiveRiderState state) publishPosition,
    PeriodicTimerFactory timerFactory = Timer.periodic,
    DateTime Function()? now,
    Duration authorizationRefreshInterval = const Duration(minutes: 5),
  }) => SupabaseRealtimeRideChannel(
    rideId: rideId,
    memberId: memberId,
    adapterFactory:
        ({
          required String topic,
          required bool isPrivate,
          required bool ack,
          required bool self,
        }) => SupabaseRealtimeChannelAdapter(
          client: client,
          topic: topic,
          isPrivate: isPrivate,
          ack: ack,
          self: self,
          publishPosition: (payload) => publishPosition(
            LiveRiderState.fromJson(payload, now: (now ?? DateTime.now)()),
          ),
        ),
    timerFactory: timerFactory,
    now: now,
    authorizationRefreshInterval: authorizationRefreshInterval,
  );

  final String rideId;
  final String memberId;
  final RealtimeChannelAdapterFactory _adapterFactory;
  final PeriodicTimerFactory _timerFactory;
  final DateTime Function() _now;
  final Duration _authorizationRefreshInterval;
  final _states = StreamController<LiveRiderState>.broadcast();
  final _events = StreamController<RideEvent>.broadcast();
  final _acknowledgements =
      StreamController<RideEventAcknowledgement>.broadcast();
  final _membershipChanges = StreamController<void>.broadcast();
  final _connectionStates =
      StreamController<RideChannelConnectionState>.broadcast();
  RealtimeChannelAdapter? _adapter;
  Timer? _authorizationTimer;
  Future<void>? _pendingReconnect;
  bool _disposed = false;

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
      _connectionStates.stream;

  @override
  Future<void> connect() {
    if (_disposed) return Future.value();
    _authorizationTimer ??= _timerFactory(
      _authorizationRefreshInterval,
      (_) => unawaited(_reconnect()),
    );
    return _reconnect();
  }

  Future<void> _reconnect() {
    final pending = _pendingReconnect;
    if (pending != null) return pending;

    late final Future<void> reconnect;
    reconnect = _replaceAdapter().whenComplete(() {
      if (identical(_pendingReconnect, reconnect)) {
        _pendingReconnect = null;
      }
    });
    _pendingReconnect = reconnect;
    return reconnect;
  }

  Future<void> _replaceAdapter() async {
    if (_disposed) return;

    final oldAdapter = _adapter;
    _adapter = null;
    if (oldAdapter != null) await oldAdapter.dispose();
    if (_disposed) return;

    _addConnectionState(RideChannelConnectionState.connecting);
    final adapter = _adapterFactory(
      topic: 'ride:$rideId:member:$memberId:live',
      isPrivate: true,
      ack: true,
      self: false,
    );
    _adapter = adapter;
    adapter.broadcasts.listen(
      (payload) => _handlePayload(adapter, payload),
      onError: (_) => _handleStatus(adapter, RealtimeAdapterStatus.error),
    );
    adapter.eventBroadcasts.listen(
      (payload) => _handleEventPayload(adapter, payload),
      onError: (_) => _handleStatus(adapter, RealtimeAdapterStatus.error),
    );
    adapter.acknowledgementBroadcasts.listen(
      (payload) => _handleAcknowledgementPayload(adapter, payload),
      onError: (_) => _handleStatus(adapter, RealtimeAdapterStatus.error),
    );
    adapter.membershipBroadcasts.listen(
      (payload) => _handleMembershipPayload(adapter, payload),
      onError: (_) => _handleStatus(adapter, RealtimeAdapterStatus.error),
    );

    try {
      await adapter.subscribe((status) => _handleStatus(adapter, status));
    } on Object {
      _handleStatus(adapter, RealtimeAdapterStatus.error);
      if (identical(_adapter, adapter)) _adapter = null;
      await adapter.dispose();
    }
  }

  void _handlePayload(
    RealtimeChannelAdapter adapter,
    Map<String, dynamic> payload,
  ) {
    if (_disposed || !identical(adapter, _adapter)) return;
    try {
      final state = LiveRiderState.fromJson(
        _unwrapBroadcastPayload(payload),
        now: _now(),
      );
      if (state.memberId == memberId) return;
      _states.add(state);
    } on FormatException {
      // Malformed or future-dated payloads are intentionally ignored.
    }
  }

  void _handleEventPayload(
    RealtimeChannelAdapter adapter,
    Map<String, dynamic> payload,
  ) {
    if (_disposed || !identical(adapter, _adapter)) return;
    try {
      final event = RideEvent.fromJson(_unwrapBroadcastPayload(payload));
      if (event.rideId != rideId) return;
      _events.add(event);
    } on FormatException {
      // Invalid event broadcasts are ignored and recovered by state polling.
    }
  }

  Map<String, dynamic> _unwrapBroadcastPayload(Map<String, dynamic> message) {
    final payload = message['payload'];
    return message['type'] == 'broadcast' && payload is Map
        ? Map<String, dynamic>.from(payload)
        : message;
  }

  void _handleAcknowledgementPayload(
    RealtimeChannelAdapter adapter,
    Map<String, dynamic> payload,
  ) {
    if (_disposed || !identical(adapter, _adapter)) return;
    try {
      final acknowledgement = _unwrapBroadcastPayload(payload);
      if (acknowledgement['rideId'] != rideId) return;
      _acknowledgements.add(RideEventAcknowledgement.fromJson(acknowledgement));
    } on FormatException {
      // Invalid acknowledgement broadcasts are recovered by state polling.
    }
  }

  void _handleMembershipPayload(
    RealtimeChannelAdapter adapter,
    Map<String, dynamic> payload,
  ) {
    if (_disposed || !identical(adapter, _adapter)) return;
    if (_unwrapBroadcastPayload(payload)['rideId'] != rideId) return;
    if (!_membershipChanges.isClosed) _membershipChanges.add(null);
  }

  void _handleStatus(
    RealtimeChannelAdapter adapter,
    RealtimeAdapterStatus status,
  ) {
    if (_disposed || !identical(adapter, _adapter)) return;
    switch (status) {
      case RealtimeAdapterStatus.subscribed:
        _addConnectionState(RideChannelConnectionState.subscribed);
      case RealtimeAdapterStatus.closed:
        _addConnectionState(RideChannelConnectionState.disconnected);
      case RealtimeAdapterStatus.error:
      case RealtimeAdapterStatus.timedOut:
        _addConnectionState(RideChannelConnectionState.error);
    }
  }

  void _addConnectionState(RideChannelConnectionState state) {
    if (!_connectionStates.isClosed) _connectionStates.add(state);
  }

  @override
  Future<void> send(LiveRiderState state) async {
    final adapter = _adapter;
    if (_disposed || adapter == null) {
      throw StateError('The ride channel is not connected.');
    }
    await adapter.send(state.toJson());
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _authorizationTimer?.cancel();
    _authorizationTimer = null;
    await _pendingReconnect;
    final adapter = _adapter;
    _adapter = null;
    if (adapter != null) await adapter.dispose();
    // Closing a broadcast controller waits for every listener to cancel. The
    // screen disposes its channel before its group controller, so awaiting
    // these closes here would deadlock that ordered teardown.
    unawaited(_states.close());
    unawaited(_events.close());
    unawaited(_acknowledgements.close());
    unawaited(_membershipChanges.close());
    unawaited(_connectionStates.close());
  }
}

class SupabaseRealtimeChannelAdapter implements RealtimeChannelAdapter {
  factory SupabaseRealtimeChannelAdapter({
    required SupabaseClient client,
    required String topic,
    required bool isPrivate,
    required bool ack,
    required bool self,
    required Future<void> Function(Map<String, dynamic> payload)
    publishPosition,
  }) => SupabaseRealtimeChannelAdapter._(
    client,
    topic,
    isPrivate,
    ack,
    self,
    publishPosition,
  );

  SupabaseRealtimeChannelAdapter._(
    this._client,
    String topic,
    bool isPrivate,
    bool ack,
    bool self,
    this._publishPosition,
  ) {
    _channel = _client
        .channel(
          topic,
          opts: RealtimeChannelConfig(private: isPrivate, ack: ack, self: self),
        )
        .onBroadcast(event: 'position', callback: _broadcasts.add)
        .onBroadcast(event: 'ride_event', callback: _eventBroadcasts.add)
        .onBroadcast(
          event: 'ride_event_acknowledgement',
          callback: _acknowledgementBroadcasts.add,
        )
        .onBroadcast(
          event: 'member_joined',
          callback: _membershipBroadcasts.add,
        )
        .onBroadcast(event: 'member_left', callback: _membershipBroadcasts.add)
        .onBroadcast(
          event: 'route_proposals_changed',
          callback: _membershipBroadcasts.add,
        )
        .onBroadcast(
          event: 'route_progress_changed',
          callback: _membershipBroadcasts.add,
        );
  }

  final SupabaseClient _client;
  final Future<void> Function(Map<String, dynamic> payload) _publishPosition;
  final _broadcasts = StreamController<Map<String, dynamic>>.broadcast();
  final _eventBroadcasts = StreamController<Map<String, dynamic>>.broadcast();
  final _acknowledgementBroadcasts =
      StreamController<Map<String, dynamic>>.broadcast();
  final _membershipBroadcasts =
      StreamController<Map<String, dynamic>>.broadcast();
  late final RealtimeChannel _channel;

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

  @override
  Future<void> subscribe(
    void Function(RealtimeAdapterStatus status) onStatus,
  ) async {
    _channel.subscribe((status, _) {
      onStatus(switch (status) {
        RealtimeSubscribeStatus.subscribed => RealtimeAdapterStatus.subscribed,
        RealtimeSubscribeStatus.channelError => RealtimeAdapterStatus.error,
        RealtimeSubscribeStatus.closed => RealtimeAdapterStatus.closed,
        RealtimeSubscribeStatus.timedOut => RealtimeAdapterStatus.timedOut,
      });
    });
  }

  @override
  Future<void> send(Map<String, dynamic> payload) async {
    await _publishPosition(payload);
  }

  @override
  Future<void> dispose() async {
    await _client.removeChannel(_channel);
    await _broadcasts.close();
    await _eventBroadcasts.close();
    await _acknowledgementBroadcasts.close();
    await _membershipBroadcasts.close();
  }
}
