import 'dart:async';

import '../../navigation/domain/navigation_progress_sample.dart';
import '../data/realtime_ride_channel.dart';
import '../domain/live_rider_state.dart';

abstract interface class LiveStateSnapshotPublisher {
  Future<void> publishLocation(String rideId, LiveRiderState state);
}

class LiveStatePublisher {
  factory LiveStatePublisher({
    required String rideId,
    required String memberId,
    required RealtimeRideChannel channel,
    required LiveStateSnapshotPublisher snapshots,
    PeriodicTimerFactory timerFactory = Timer.periodic,
    DateTime Function()? now,
  }) => LiveStatePublisher._(
    rideId,
    memberId,
    channel,
    snapshots,
    timerFactory,
    now,
  );

  LiveStatePublisher._(
    this.rideId,
    this.memberId,
    this._channel,
    this._snapshots,
    this._timerFactory,
    DateTime Function()? now,
  ) : _now = now ?? DateTime.now;

  static const broadcastInterval = Duration(milliseconds: 2500);
  static const snapshotInterval = Duration(seconds: 12);

  final String rideId;
  final String memberId;
  final RealtimeRideChannel _channel;
  final LiveStateSnapshotPublisher _snapshots;
  final PeriodicTimerFactory _timerFactory;
  final DateTime Function() _now;
  final _errors = StreamController<Object>.broadcast();
  StreamSubscription<NavigationProgressSample>? _progressSubscription;
  Timer? _broadcastTimer;
  Timer? _snapshotTimer;
  LiveRiderState? _latest;
  bool _running = false;
  bool _paused = false;
  bool _disposed = false;
  Future<void>? _disposeFuture;

  Stream<Object> get errors => _errors.stream;

  void start(Stream<NavigationProgressSample> progressSamples) {
    if (_disposed || _running) return;
    _running = true;
    _paused = false;
    _progressSubscription = progressSamples.listen(
      _acceptSample,
      onError: _reportError,
    );
    _startTimers();
  }

  void pause() {
    if (_disposed || !_running || _paused) return;
    _paused = true;
    _cancelTimers();
  }

  void resume() {
    if (_disposed || !_running || !_paused) return;
    _paused = false;
    _startTimers();
  }

  Future<void> stop() async {
    if (!_running) return;
    _running = false;
    _paused = true;
    _cancelTimers();
    await _progressSubscription?.cancel();
    _progressSubscription = null;
    _latest = null;
  }

  Future<void> dispose() {
    final pending = _disposeFuture;
    if (pending != null) return pending;
    _disposed = true;
    return _disposeFuture = _disposeResources();
  }

  Future<void> _disposeResources() async {
    await stop();
    await _errors.close();
  }

  void _acceptSample(NavigationProgressSample sample) {
    final recordedAt = sample.location.recordedAt;
    if (_disposed || !_running || recordedAt == null) return;
    final state = LiveRiderState(
      memberId: memberId,
      latitude: sample.location.latitude,
      longitude: sample.location.longitude,
      routeProgressM: sample.routeProgressM,
      navigationState: sample.navigationState.name,
      routeVersion: sample.routeVersion,
      recordedAt: recordedAt,
      speedMps: sample.location.speedMps,
      headingDeg: sample.location.headingDeg,
      accuracyM: sample.location.accuracyM,
    );
    if (state.isValidAt(_now())) _latest = state;
  }

  void _startTimers() {
    _broadcastTimer = _timerFactory(
      broadcastInterval,
      (_) => unawaited(_broadcastLatest()),
    );
    _snapshotTimer = _timerFactory(
      snapshotInterval,
      (_) => unawaited(_snapshotLatest()),
    );
  }

  void _cancelTimers() {
    _broadcastTimer?.cancel();
    _broadcastTimer = null;
    _snapshotTimer?.cancel();
    _snapshotTimer = null;
  }

  Future<void> _broadcastLatest() async {
    final state = _latest;
    if (!_running || _paused || state == null) return;
    try {
      await _channel.send(state);
    } on Object catch (error) {
      _reportError(error);
    }
  }

  Future<void> _snapshotLatest() async {
    final state = _latest;
    if (!_running || _paused || state == null) return;
    try {
      await _snapshots.publishLocation(rideId, state);
    } on Object catch (error) {
      _reportError(error);
    }
  }

  void _reportError(Object error) {
    if (!_disposed && !_errors.isClosed) _errors.add(error);
  }
}
