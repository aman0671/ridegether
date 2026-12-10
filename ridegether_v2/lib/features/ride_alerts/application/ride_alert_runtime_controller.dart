import 'dart:async';
import 'dart:math';

import '../../group_riding/data/realtime_ride_channel.dart';
import '../../ride_events/domain/ride_event.dart';
import '../../rides/application/ride_session_controller.dart';
import '../../rides/data/ride_api.dart';
import '../../rides/domain/ride_location_snapshot.dart';
import 'ride_alert_coordinator.dart';
import 'ride_alert_platform.dart';

typedef RuntimeRideChannelFactory = RealtimeRideChannel Function({
  required String rideId,
  required String memberId,
});

/// Owns ride-alert delivery at application-runtime scope, independently of
/// whether a phone navigation widget is mounted.
final class RideAlertRuntimeController {
  factory RideAlertRuntimeController({
    required RideSessionController sessionController,
    required RideApi rideApi,
    required RideAlertPlatform platform,
    required RuntimeRideChannelFactory channelFactory,
  }) => RideAlertRuntimeController._(
    sessionController,
    rideApi,
    platform,
    channelFactory,
  );

  RideAlertRuntimeController._(
    this._sessionController,
    this._rideApi,
    this._platform,
    this._channelFactory,
  );

  final RideSessionController _sessionController;
  final RideApi _rideApi;
  final RideAlertPlatform _platform;
  final RuntimeRideChannelFactory _channelFactory;
  final _states = StreamController<RideAlertState>.broadcast();
  final _actions = StreamController<RideAlertAction>.broadcast();
  final _subscriptions = <StreamSubscription<Object?>>[];

  Future<void> _tail = Future.value();
  RideAlertCoordinator? _coordinator;
  RealtimeRideChannel? _channel;
  String? _identity;
  bool _started = false;
  bool _disposed = false;

  RideAlertCoordinator? get coordinator => _coordinator;
  RealtimeRideChannel? get channel => _channel;
  Stream<RideAlertState> get states => _states.stream;
  Stream<RideAlertAction> get actions => _actions.stream;
  Future<void> get settled => _tail;

  Future<void> start() {
    if (_disposed) return Future.value();
    if (!_started) {
      _started = true;
      _sessionController.addListener(_onSessionChanged);
    }
    return _enqueue(_synchronizeSession);
  }

  void _onSessionChanged() {
    _background(_enqueue(_synchronizeSession));
  }

  Future<void> _enqueue(Future<void> Function() operation) {
    final result = _tail.then((_) async {
      if (!_disposed) await operation();
    });
    _tail = result.catchError((Object _) {});
    return result;
  }

  void _background(Future<void> future) {
    unawaited(future.catchError((Object _) {}));
  }

  Future<void> _synchronizeSession() async {
    final state = _sessionController.state;
    final rideId = state.ride?.id;
    final memberId = state.myMemberId;
    final terminal =
        state.status == RideSessionStatus.idle ||
        state.status == RideSessionStatus.ended;
    if (terminal) {
      if (_coordinator != null) await _teardown(terminal: true);
      return;
    }
    if (state.status == RideSessionStatus.waitingRoom) {
      if (_coordinator != null) await _teardown(terminal: true);
      return;
    }
    // Authentication/ride restoration can temporarily expose a loading state
    // without identity. Preserve the known pipeline until a terminal state or
    // a definitive replacement identity arrives.
    if (rideId == null || memberId == null) {
      return;
    }
    if (_coordinator == null && state.status != RideSessionStatus.activeRide) {
      return;
    }

    final identity = '$rideId:$memberId';
    if (_identity != identity) {
      if (_coordinator != null) await _teardown(terminal: true);
      await _startIdentity(rideId: rideId, memberId: memberId);
    }
    await _mergeAuthoritativeState();
  }

  Future<void> _startIdentity({
    required String rideId,
    required String memberId,
  }) async {
    final coordinator = RideAlertCoordinator(
      rideId: rideId,
      memberId: memberId,
      api: _rideApi,
      platform: _platform,
    );
    final channel = _channelFactory(rideId: rideId, memberId: memberId);
    _identity = '$rideId:$memberId';
    _coordinator = coordinator;
    _channel = channel;

    _subscriptions.addAll([
      coordinator.states.listen((state) {
        if (!_states.isClosed) _states.add(state);
      }),
      coordinator.actions.listen((action) {
        if (_actions.hasListener) {
          if (!_actions.isClosed) _actions.add(action);
        } else if (action is RequestSos ||
            action is SelectMessagePreset ||
            action is SubmitVoiceText) {
          _background(_enqueue(() => _handleHeadlessAction(action)));
        }
      }),
      channel.events.listen((event) {
        if (identical(_coordinator, coordinator)) {
          _background(_enqueue(() => coordinator.mergeEvents([event])));
        }
      }),
      channel.acknowledgements.listen((acknowledgement) {
        if (identical(_coordinator, coordinator)) {
          _background(
            _enqueue(() => coordinator.mergeAcknowledgement(acknowledgement)),
          );
        }
      }),
      channel.states.listen((state) {
        if (identical(_coordinator, coordinator)) {
          _background(
            _enqueue(
              () => coordinator.updateLocations([
                RideLocationSnapshot(
                  rideId: rideId,
                  memberId: state.memberId,
                  latitude: state.latitude,
                  longitude: state.longitude,
                  recordedAt: state.recordedAt,
                  speedMps: state.speedMps,
                  headingDeg: state.headingDeg,
                  accuracyM: state.accuracyM,
                  routeProgressM: state.routeProgressM,
                  navigationState: state.navigationState,
                  routeVersion: state.routeVersion,
                ),
              ]),
            ),
          );
        }
      }),
      channel.membershipChanges.listen((_) {
        if (identical(_coordinator, coordinator)) {
          _background(_sessionController.refresh());
        }
      }),
      channel.connectionStates.listen((connection) {
        if (!identical(_coordinator, coordinator)) return;
        _background(
          _enqueue(() async {
            final online = connection == RideChannelConnectionState.subscribed;
            await coordinator.setOnline(online);
            if (online) {
              await coordinator.onSubscribed();
              await _sessionController.refresh();
            }
          }),
        );
      }),
    ]);

    try {
      await coordinator.start();
      await channel.connect();
    } on Object {
      await _teardown(terminal: false);
      rethrow;
    }
  }

  Future<void> _mergeAuthoritativeState() async {
    final coordinator = _coordinator;
    if (coordinator == null) return;
    final state = _sessionController.state;
    await coordinator.updateMemberNames({
      for (final member in state.members) member.id: member.displayName,
    });
    await coordinator.updateLocations(state.locations);
    await coordinator.mergeAuthoritativeEvents(state.events);
  }

  Future<void> _handleHeadlessAction(RideAlertAction action) async {
    final state = _sessionController.state;
    final rideId = state.ride?.id;
    final coordinator = _coordinator;
    if (state.status != RideSessionStatus.activeRide ||
        rideId == null ||
        coordinator == null) {
      return;
    }

    RideEvent? event;
    if (action is RequestSos) {
      event = await _rideApi.createSos(rideId: rideId, eventId: _newEventId());
    } else if (action is SelectMessagePreset) {
      event = await _rideApi.createMessage(
        rideId: rideId,
        eventId: _newEventId(),
        presetCode: action.presetCode,
      );
    } else if (action is SubmitVoiceText) {
      final text = action.text.trim();
      if (text.isEmpty || text.length > 120) return;
      event = await _rideApi.createMessage(
        rideId: rideId,
        eventId: _newEventId(),
        text: text,
      );
    }
    if (event == null) return;
    await coordinator.mergeEvents([event]);
    await _sessionController.refresh();
  }

  Future<void> _teardown({required bool terminal}) async {
    final subscriptions = List<StreamSubscription<Object?>>.from(
      _subscriptions,
    );
    _subscriptions.clear();
    final channel = _channel;
    final coordinator = _coordinator;
    _channel = null;
    _coordinator = null;
    _identity = null;
    for (final subscription in subscriptions) {
      await subscription.cancel();
    }
    await channel?.dispose();
    if (terminal) {
      await coordinator?.endRide();
    } else {
      await coordinator?.dispose();
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _sessionController.removeListener(_onSessionChanged);
    await _tail;
    await _teardown(terminal: false);
    await _states.close();
    await _actions.close();
  }
}

String _newEventId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes
      .map((value) => value.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
      '${hex.substring(20)}';
}
