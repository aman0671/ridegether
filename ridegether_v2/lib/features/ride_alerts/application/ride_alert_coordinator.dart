import 'dart:async';
import 'dart:math' as math;

import '../../ride_events/domain/ride_event.dart';
import '../../rides/data/ride_api.dart';
import '../../rides/domain/ride_location_snapshot.dart';
import '../domain/pending_sos_acknowledgement.dart';
import 'ride_alert_platform.dart';

typedef RideAlertTimerFactory = Timer Function(
  Duration delay,
  void Function() callback,
);

class RideAlertState {
  RideAlertState({
    Map<String, SosAlertPresentation> sos = const {},
    Iterable<RideEvent> messages = const [],
    Iterable<String> diagnostics = const [],
  }) : sos = Map.unmodifiable(sos),
       messages = List.unmodifiable(messages),
       diagnostics = List.unmodifiable(diagnostics);
  final Map<String, SosAlertPresentation> sos;
  final List<RideEvent> messages;
  final List<String> diagnostics;
}

/// One event interpreter for phone and car. All local mutations are serialized;
/// network requests run separately so local acknowledgement never waits on them.
class RideAlertCoordinator {
  RideAlertCoordinator({
    required this.rideId,
    required this.memberId,
    required this.api,
    required this.platform,
    DateTime Function()? clock,
    RideAlertTimerFactory? timerFactory,
  }) : _clock = clock ?? DateTime.now,
       _timerFactory = timerFactory ?? Timer.new;
  final String rideId;
  final String memberId;
  final RideApi api;
  final RideAlertPlatform platform;
  final DateTime Function() _clock;
  final RideAlertTimerFactory _timerFactory;
  final _events = <String, RideEvent>{};
  final _handled = <String>{};
  final _acknowledged = <String>{};
  final _pending = <String, PendingSosAcknowledgement>{};
  final _routes = <String, CachedSosRoute>{};
  final _locations = <String, RideLocationSnapshot>{};
  final _names = <String, String>{};
  final _activeAudio = <String>{};
  final _resolvedCommands = <String>{};
  final _presented = <String, Object>{};
  final _routeErrors = <String, String>{};
  final _lastRouteAttempt = <String, DateTime>{};
  final _routeRequests = <String>{};
  final _routeTimers = <String, Timer>{};
  final _diagnostics = <String>[];
  final _states = StreamController<RideAlertState>.broadcast();
  final _actions = StreamController<RideAlertAction>.broadcast();
  StreamSubscription<RideAlertAction>? _actionSubscription;
  Future<void> _tail = Future.value();
  Future<void>? _retry;
  Future<void>? _refresh;
  bool _started = false;
  bool _disposed = false;
  bool _online = true;

  RideAlertState get state => RideAlertState(
    sos: {
      for (final event in _events.values.where((e) => e.isSos))
        event.id: _presentation(event),
    },
    messages: _events.values.where((e) => e.isGroupMessage),
    diagnostics: _diagnostics,
  );
  Stream<RideAlertState> get states => _states.stream;
  Stream<RideAlertAction> get actions => _actions.stream;

  Future<void> _enqueue(Future<void> Function() operation) {
    final result = _tail.then((_) async {
      if (!_disposed) {
        await _initialize();
        if (!_disposed) await operation();
      }
    });
    _tail = result.catchError((Object error) {
      _diagnostics.add(error.toString());
      _emit();
    });
    return result;
  }

  Future<void> _initialize() async {
    if (_started) return;
    await platform.startRide(rideId: rideId, memberId: memberId);
    final snapshot = await platform.loadSnapshot();
    if (snapshot != null &&
        snapshot.rideId == rideId &&
        snapshot.memberId == memberId) {
      for (final event in snapshot.events.where((e) => e.rideId == rideId)) {
        _events[event.id] = event;
      }
      _handled.addAll(snapshot.handledMessageIds);
      _acknowledged.addAll(snapshot.acknowledgedEventIds);
      _routes.addAll(snapshot.routes);
      _locations.addAll(snapshot.locations);
      _names.addAll(snapshot.memberNames);
      for (final entry in snapshot.routes.entries) {
        _lastRouteAttempt[entry.key] = entry.value.requestedAt;
      }
      for (final item in snapshot.pendingAcknowledgements) {
        if (_belongs(item)) _pending[item.eventId] = item;
      }
    }
    for (final item in await platform.pendingAcknowledgements()) {
      if (!_belongs(item)) continue;
      final restored = _pending[item.eventId];
      _pending[item.eventId] =
          restored != null && restored.acknowledgedAt == item.acknowledgedAt
          ? restored
          : item;
    }
    _started = true;
    if (snapshot != null &&
        (snapshot.rideId != rideId || snapshot.memberId != memberId)) {
      await _save();
    }
    _actionSubscription = platform.actions.listen((action) {
      if (_disposed) return;
      if (action is AcknowledgeSos) {
        _background(acknowledge(action.eventId));
      } else {
        _actions.add(action);
      }
    });
  }

  bool _belongs(PendingSosAcknowledgement item) =>
      item.rideId == rideId && item.memberId == memberId;
  Future<void> start() => _enqueue(() async {
    await _reconcile();
    _emit();
  });

  Future<void> setOnline(bool online) => _enqueue(() async {
    _online = online;
    await _reconcile();
    _emit();
    if (online) _considerRoutes();
  });

  Future<void> mergeEvents(Iterable<RideEvent> events) =>
      _enqueue(() => _mergeAndPresent(events));
  Future<void> _mergeAndPresent(Iterable<RideEvent> events) async {
    final messages = _merge(events);
    // Reconcile the complete batch before considering ordinary-message audio.
    await _reconcile();
    await _save();
    for (final event in messages) {
      if (event.memberId != memberId &&
          !_events.values.any((e) => e.isSos && _presentation(e).shouldAlarm)) {
        await _platformCall(
          () => platform.playMessage(
            eventId: event.id,
            sender: _names[event.memberId] ?? 'Rider',
            text: rideEventDisplayText(event),
          ),
        );
      }
    }
    _emit();
    _considerRoutes();
  }

  List<RideEvent> _merge(Iterable<RideEvent> events) {
    final messages = <RideEvent>[];
    for (final event in events) {
      if (event.rideId != rideId) continue;
      if (event.isAcknowledgedBy(memberId)) _acknowledged.add(event.id);
      final previous = _events[event.id];
      if (previous != null &&
          (previous.updatedAt.isAfter(event.updatedAt) ||
              (previous.updatedAt == event.updatedAt &&
                  !(event.status == RideEventStatus.resolved &&
                      previous.isOpen)) ||
              !previous.isOpen)) {
        continue;
      }
      _events[event.id] = event;
      if (event.isGroupMessage && _handled.add(event.id)) messages.add(event);
    }
    return messages;
  }

  Future<void> mergeAuthoritativeEvents(Iterable<RideEvent> events) async {
    await mergeEvents(events);
    await retryPendingAcknowledgements();
  }

  /// The integration calls this after subscription, never before authorization.
  Future<void> onSubscribed() => _refresh ??= _refreshAuthoritative()
      .catchError((Object error) {
        if (!_disposed) {
          _online = false;
          _diagnostics.add(error.toString());
          _emit();
        }
      })
      .whenComplete(() {
        _refresh = null;
      });
  Future<void> _refreshAuthoritative() async {
    if (_disposed) return;
    final refreshed = await api.getState(rideId);
    if (_disposed) return;
    if (refreshed.ride.id != rideId || refreshed.myMemberId != memberId) {
      throw StateError('Ride alert identity changed.');
    }
    await _enqueue(() async {
      _online = true;
      _names.addAll({
        for (final member in refreshed.members) member.id: member.displayName,
      });
      _mergeLocations(refreshed.locations);
      await _mergeAndPresent(refreshed.events);
    });
    await retryPendingAcknowledgements();
  }

  Future<void> mergeAcknowledgement(RideEventAcknowledgement acknowledgement) =>
      _enqueue(() async {
        if (acknowledgement.memberId == memberId) {
          _acknowledged.add(acknowledgement.eventId);
          await _completePending(acknowledgement.eventId);
          await _reconcile();
          await _save();
          _emit();
        }
      });

  Future<void> acknowledge(String eventId) async {
    await _enqueue(() async {
      final event = _events[eventId];
      if (event == null ||
          !event.isSos ||
          !event.isOpen ||
          _acknowledged.contains(eventId) ||
          _pending.containsKey(eventId)) {
        return;
      }
      final item = PendingSosAcknowledgement(
        rideId: rideId,
        eventId: eventId,
        memberId: memberId,
        acknowledgedAt: _clock().toUtc(),
      );
      // This native operation commits to disk and then silences this ID.
      await platform.acknowledgeSosLocally(item);
      _pending[eventId] = item;
      _activeAudio.remove(eventId);
      await _reconcile();
      await _save();
      _emit();
    });
    _background(retryPendingAcknowledgements());
  }

  Future<void> retryPendingAcknowledgements() =>
      _retry ??= _drainPending().whenComplete(() {
        _retry = null;
      });
  Future<void> _drainPending() async {
    final attempted = <String>{};
    await _enqueue(() async {});
    while (!_disposed && _online) {
      final entries = _pending.values.where(
        (item) => !attempted.contains(item.eventId),
      );
      if (entries.isEmpty) return;
      final item = entries.first;
      attempted.add(item.eventId);
      try {
        final result = await api.acknowledgeEvent(
          rideId,
          item.eventId,
          acknowledgedAt: item.acknowledgedAt,
        );
        await _enqueue(() async {
          _merge([result.event]);
          if (result.acknowledgement?.memberId == memberId) {
            _acknowledged.add(item.eventId);
          }
          // A resolved response legitimately carries no acknowledgement row.
          if (result.event.status != RideEventStatus.resolved &&
              !_acknowledged.contains(item.eventId)) {
            throw StateError('Missing authoritative acknowledgement.');
          }
          await _completePending(item.eventId);
          await _reconcile();
          await _save();
          _emit();
        });
      } on Object catch (error) {
        await _enqueue(() async {
          if (_pending.containsKey(item.eventId)) {
            _pending[item.eventId] = item.withError(error.toString());
            await _save();
            await _reconcile();
            _emit();
          }
        });
      }
    }
  }

  Future<void> _completePending(String id) async {
    final item = _pending[id];
    if (item == null) return;
    await platform.completeAcknowledgement(item);
    _pending.remove(id);
  }

  Future<void> updateMemberNames(Map<String, String> names) =>
      _enqueue(() async {
        _names.addAll(names);
        await _reconcile();
        await _save();
        _emit();
      });
  Future<void> updateLocations(Iterable<RideLocationSnapshot> locations) =>
      _enqueue(() async {
        final changed = _mergeLocations(locations);
        if (!changed) return;
        final hasDurableSosState =
            _pending.isNotEmpty ||
            _events.values.any((event) => event.isSos && event.isOpen);
        if (!hasDurableSosState) return;
        await _reconcile();
        await _save();
        _emit();
        _considerRoutes();
      });
  bool _mergeLocations(Iterable<RideLocationSnapshot> locations) {
    var changed = false;
    for (final location in locations) {
      if (location.rideId != rideId || !_validLocation(location)) continue;
      final previous = _locations[location.memberId];
      if (previous == null ||
          location.recordedAt.isAfter(previous.recordedAt)) {
        _locations[location.memberId] = location;
        changed = true;
      }
    }
    return changed;
  }

  bool _validLocation(RideLocationSnapshot location) =>
      location.latitude.isFinite &&
      location.longitude.isFinite &&
      location.latitude.abs() <= 90 &&
      location.longitude.abs() <= 180 &&
      !location.recordedAt.isAfter(_clock().add(const Duration(seconds: 30)));

  RideLocationSnapshot? _senderLocation(RideEvent event) {
    final live = _locations[event.memberId];
    if (live != null && live.recordedAt.isAfter(event.createdAt)) return live;
    if (event.latitude != null && event.longitude != null) {
      return RideLocationSnapshot(
        rideId: rideId,
        memberId: event.memberId,
        latitude: event.latitude!,
        longitude: event.longitude!,
        recordedAt: event.createdAt,
      );
    }
    return live;
  }

  SosAlertPresentation _presentation(RideEvent event) {
    final location = _senderLocation(event);
    final route = _routes[event.id]?.summary;
    return SosAlertPresentation(
      eventId: event.id,
      senderMemberId: event.memberId,
      senderName: _names[event.memberId] ?? 'Rider',
      isOwn: event.memberId == memberId,
      acknowledged:
          _acknowledged.contains(event.id) ||
          _pending.containsKey(event.id) ||
          event.isAcknowledgedBy(memberId),
      pendingSync: _pending.containsKey(event.id),
      offline: !_online,
      resolved: !event.isOpen,
      location: location,
      locationAge: location == null ? null : _age(location.recordedAt),
      routeSummary: route,
      routeAge: route == null ? null : _age(route.calculatedAt),
      syncError: _pending[event.id]?.syncError,
      routeError: _routeErrors[event.id],
    );
  }

  Duration _age(DateTime time) {
    final age = _clock().difference(time);
    return age.isNegative ? Duration.zero : age;
  }

  Object _presentationKey(SosAlertPresentation alert) => (
    alert.senderName,
    alert.isOwn,
    alert.acknowledged,
    alert.pendingSync,
    alert.resolved,
    alert.offline,
    alert.location?.latitude,
    alert.location?.longitude,
    alert.location?.recordedAt,
    alert.routeSummary?.distanceM,
    alert.routeSummary?.durationS,
    alert.routeSummary?.calculatedAt,
    alert.syncError,
    alert.routeError,
  );
  Future<void> _reconcile() async {
    for (final event in _events.values.where((event) => event.isSos)) {
      if (!event.isOpen) await _completePending(event.id);
      final alert = _presentation(event);
      final key = _presentationKey(alert);
      if (_presented[event.id] == key) continue;
      bool delivered;
      if (alert.resolved) {
        _routeTimers.remove(event.id)?.cancel();
        delivered =
            _resolvedCommands.contains(event.id) ||
            await _platformCall(() => platform.resolveSos(event.id));
        if (delivered) _resolvedCommands.add(event.id);
        _activeAudio.remove(event.id);
      } else if (alert.shouldAlarm && !_activeAudio.contains(event.id)) {
        delivered = await _platformCall(() => platform.activateSos(alert));
        if (delivered) _activeAudio.add(event.id);
      } else {
        if (!alert.shouldAlarm) _activeAudio.remove(event.id);
        delivered = await _platformCall(() => platform.updateSos(alert));
      }
      if (delivered) _presented[event.id] = key;
    }
  }

  Future<bool> _platformCall(Future<void> Function() operation) async {
    try {
      await operation();
      return true;
    } on Object catch (error) {
      _diagnostics.add(error.toString());
      return false;
    }
  }

  Future<void> openAlert(String eventId) => _enqueue(() async {
    final route = _routes[eventId];
    _considerRoute(
      eventId,
      force:
          route == null ||
          _age(route.summary.calculatedAt) > const Duration(minutes: 2),
    );
    _emit();
  });
  void _considerRoutes() {
    for (final event in _events.values.where(
      (event) => event.isSos && event.isOpen,
    )) {
      _considerRoute(event.id);
    }
  }

  void _considerRoute(String eventId, {bool force = false}) {
    if (_disposed || !_online || _routeRequests.contains(eventId)) return;
    final event = _events[eventId];
    final receiver = _locations[memberId];
    if (event == null || !event.isOpen || !event.isSos || receiver == null) {
      return;
    }
    final sender = _senderLocation(event);
    if (sender == null) return;
    final cached = _routes[eventId];
    final moved =
        cached != null &&
        (_distance(cached.receiver, receiver) >= 100 ||
            cached.sender == null ||
            _distance(cached.sender!, sender) >= 100);
    if (!force && cached != null && !moved) return;
    final lastAttempt = _lastRouteAttempt[eventId];
    if (lastAttempt != null &&
        _clock().difference(lastAttempt) < const Duration(seconds: 30)) {
      _routeTimers.putIfAbsent(
        eventId,
        () => _timerFactory(
          const Duration(seconds: 30) - _clock().difference(lastAttempt),
          () {
            _routeTimers.remove(eventId);
            _background(
              _enqueue(() async {
                _considerRoute(eventId, force: force);
              }),
            );
          },
        ),
      );
      return;
    }
    _routeTimers.remove(eventId)?.cancel();
    _lastRouteAttempt[eventId] = _clock();
    _routeRequests.add(eventId);
    _background(_requestRoute(event, receiver, sender, _clock()));
  }

  Future<void> _requestRoute(
    RideEvent event,
    RideLocationSnapshot receiver,
    RideLocationSnapshot sender,
    DateTime requestedAt,
  ) async {
    try {
      final summary = await api.getSosRouteSummary(
        rideId: rideId,
        eventId: event.id,
        receiverLatitude: receiver.latitude,
        receiverLongitude: receiver.longitude,
        receiverRecordedAt: receiver.recordedAt,
      );
      await _enqueue(() async {
        if (!_routeStillCurrent(event, receiver, sender)) return;
        if (summary == null) {
          _routeErrors[event.id] = 'Route unavailable';
          await _reconcile();
          _emit();
          return;
        }
        if (summary.eventId != event.id) {
          throw StateError('Unexpected route event.');
        }
        _routes[event.id] = CachedSosRoute(
          summary: summary,
          receiver: receiver,
          sender: sender,
          requestedAt: requestedAt,
        );
        _routeErrors.remove(event.id);
        await _save();
        await _reconcile();
        _emit();
      });
    } on Object catch (error) {
      await _enqueue(() async {
        if (!_routeStillCurrent(event, receiver, sender)) return;
        _routeErrors[event.id] = error.toString();
        await _reconcile();
        _emit();
      });
    } finally {
      _routeRequests.remove(event.id);
      // A newer endpoint can invalidate this response. Schedule its own request.
      if (!_disposed && !_routeStillCurrent(event, receiver, sender)) {
        _background(
          _enqueue(() async {
            _considerRoute(event.id);
          }),
        );
      }
    }
  }

  bool _routeStillCurrent(
    RideEvent event,
    RideLocationSnapshot receiver,
    RideLocationSnapshot sender,
  ) {
    final current = _events[event.id];
    return !_disposed &&
        current != null &&
        current.isOpen &&
        current.updatedAt == event.updatedAt &&
        _sameLocation(_locations[memberId], receiver) &&
        _sameLocation(_senderLocation(current), sender);
  }

  bool _sameLocation(RideLocationSnapshot? a, RideLocationSnapshot b) =>
      a != null && _distance(a, b) < 100;
  // Geometric distance is used exclusively as the route refresh trigger.
  double _distance(RideLocationSnapshot a, RideLocationSnapshot b) {
    final lat = (b.latitude - a.latitude) * math.pi / 180;
    final lng = (b.longitude - a.longitude) * math.pi / 180;
    final value =
        math.pow(math.sin(lat / 2), 2) +
        math.cos(a.latitude * math.pi / 180) *
            math.cos(b.latitude * math.pi / 180) *
            math.pow(math.sin(lng / 2), 2);
    return 6371000 * 2 * math.asin(math.sqrt(value.clamp(0, 1)));
  }

  Future<void> _save() => platform.saveSnapshot(
    RideAlertSnapshot(
      rideId: rideId,
      memberId: memberId,
      events: _events.values,
      handledMessageIds: _handled,
      acknowledgedEventIds: _acknowledged,
      pendingAcknowledgements: _pending.values,
      routes: _routes,
      locations: _locations,
      memberNames: _names,
    ),
  );
  void _emit() {
    if (!_disposed && !_states.isClosed) _states.add(state);
  }

  void _background(Future<void> future) {
    unawaited(
      future.catchError((Object error) {
        if (!_disposed) {
          _diagnostics.add(error.toString());
          _emit();
        }
      }),
    );
  }

  Future<void> endRide() async {
    await _enqueue(() async {});
    await dispose();
    await platform.endRide();
    _events.clear();
    _handled.clear();
    _acknowledged.clear();
    _pending.clear();
    _routes.clear();
    _locations.clear();
    _names.clear();
    _activeAudio.clear();
    _resolvedCommands.clear();
    _presented.clear();
    _routeErrors.clear();
    _lastRouteAttempt.clear();
  }

  /// Does not wait for network requests. Durable state survives recreation.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final timer in _routeTimers.values) {
      timer.cancel();
    }
    _routeTimers.clear();
    await _actionSubscription?.cancel();
    await _tail;
    if (_started) await platform.stopRide();
    unawaited(_states.close());
    unawaited(_actions.close());
  }
}
