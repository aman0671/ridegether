import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../../core/api/api_failure.dart';
import '../data/ride_api.dart';
import '../domain/canonical_route.dart';
import '../domain/ride.dart';
import '../domain/ride_member.dart';
import '../domain/ride_location_snapshot.dart';
import '../domain/route_candidate.dart';
import '../../ride_events/domain/ride_event.dart';

enum RideSessionStatus { idle, loading, waitingRoom, activeRide, ended, error }

class RideSessionState {
  const RideSessionState._({
    required this.status,
    this.ride,
    this.activeRoute,
    this.members = const [],
    this.locations = const [],
    this.events = const [],
    this.myMemberId,
    this.errorMessage,
  });

  const RideSessionState.idle() : this._(status: RideSessionStatus.idle);
  const RideSessionState.loading() : this._(status: RideSessionStatus.loading);
  const RideSessionState.error(String message)
    : this._(status: RideSessionStatus.error, errorMessage: message);

  final RideSessionStatus status;
  final Ride? ride;
  final CanonicalRoute? activeRoute;
  final List<RideMember> members;
  final List<RideLocationSnapshot> locations;
  final List<RideEvent> events;
  final String? myMemberId;
  final String? errorMessage;

  /// Late joiners land directly on activeRide; only a `waiting` ride shows the waiting room.
  factory RideSessionState.fromRideState(RideState state) => RideSessionState._(
    status: state.ride.isEnded
        ? RideSessionStatus.ended
        : state.ride.isActive
        ? RideSessionStatus.activeRide
        : RideSessionStatus.waitingRoom,
    ride: state.ride,
    activeRoute: state.activeRoute,
    members: state.members,
    locations: state.locations,
    events: state.events,
    myMemberId: state.myMemberId,
  );

  factory RideSessionState.fromCreatedRide(CreatedRide created) =>
      RideSessionState._(
        status: RideSessionStatus.waitingRoom,
        ride: created.ride,
        activeRoute: created.activeRoute,
        members: [created.member],
        myMemberId: created.member.id,
      );

  RideSessionState withStatus(
    RideSessionStatus status, {
    String? errorMessage,
  }) => RideSessionState._(
    status: status,
    ride: ride,
    activeRoute: activeRoute,
    members: members,
    locations: locations,
    events: events,
    myMemberId: myMemberId,
    errorMessage: errorMessage,
  );

  RideSessionState withRide(Ride nextRide) => RideSessionState._(
    status: nextRide.isEnded
        ? RideSessionStatus.ended
        : nextRide.isActive
        ? RideSessionStatus.activeRide
        : RideSessionStatus.waitingRoom,
    ride: nextRide,
    activeRoute: activeRoute,
    members: members,
    locations: locations,
    events: events,
    myMemberId: myMemberId,
  );

  RideSessionState withRouteDetails(Ride nextRide) => RideSessionState._(
    status: RideSessionStatus.waitingRoom,
    ride: nextRide,
    activeRoute: null,
    members: members,
    locations: locations,
    events: events,
    myMemberId: myMemberId,
  );

  RideSessionState withTravelMode(Ride nextRide) => RideSessionState._(
    status: RideSessionStatus.waitingRoom,
    ride: nextRide,
    activeRoute: null,
    members: members,
    locations: locations,
    events: events,
    myMemberId: myMemberId,
  );

  RideSessionState withActiveRoute(CanonicalRoute route) => RideSessionState._(
    status: RideSessionStatus.waitingRoom,
    ride: ride,
    activeRoute: route,
    members: members,
    locations: locations,
    events: events,
    myMemberId: myMemberId,
  );
}

/// Pure ride-session state machine. Navigation/Google SDK concerns are handled
/// elsewhere; this only decides waitingRoom vs. activeRide vs. error.
class RideSessionController extends ChangeNotifier {
  RideSessionController(this._api);
  final RideApi _api;
  int _operation = 0;
  Future<void>? _refreshFuture;
  bool _disposed = false;

  RideSessionState _state = const RideSessionState.idle();
  RideSessionState get state => _state;

  void resetForAuthChange() {
    if (_disposed) return;
    _operation++;
    _refreshFuture = null;
    _setState(const RideSessionState.idle());
  }

  /// Cold-process recovery entry point. The native store supplies only scoped
  /// identity; the backend remains authoritative for membership and ride state.
  Future<bool> restoreActiveRide(String rideId, String memberId) async {
    if (_disposed) return false;
    final operation = ++_operation;
    _setState(const RideSessionState.loading());
    try {
      final restored = await _api.getState(rideId);
      if (_disposed || operation != _operation) return false;
      if (restored.myMemberId != memberId) {
        _setState(const RideSessionState._(status: RideSessionStatus.ended));
        return false;
      }
      final next = RideSessionState.fromRideState(restored);
      _setState(next);
      return next.status == RideSessionStatus.activeRide &&
          next.activeRoute != null;
    } on ApiFailure catch (failure) {
      if (!_disposed && operation == _operation) {
        final terminal =
            failure.code == 'ride_not_found' || failure.code == 'not_a_member';
        _setState(
          terminal
              ? const RideSessionState._(status: RideSessionStatus.ended)
              : const RideSessionState.idle(),
        );
      }
      return false;
    }
  }

  Future<void> createRide({
    String? operationId,
    required String displayName,
    String? name,
    required String originPlaceId,
    required String originName,
    required double originLat,
    required double originLng,
    required String destinationPlaceId,
    required String destinationName,
    required double destinationLat,
    required double destinationLng,
    String travelMode = 'TWO_WHEELER',
    int behindThresholdM = 800,
    RouteCandidate? selectedRoute,
  }) {
    return _run((_) async {
      final created = await _api.createRide(
        operationId: operationId ?? _newOperationId(),
        displayName: displayName,
        name: name,
        originPlaceId: originPlaceId,
        originName: originName,
        originLat: originLat,
        originLng: originLng,
        destinationPlaceId: destinationPlaceId,
        destinationName: destinationName,
        destinationLat: destinationLat,
        destinationLng: destinationLng,
        travelMode: travelMode,
        behindThresholdM: behindThresholdM,
        selectedRoute: selectedRoute,
      );
      return RideSessionState.fromCreatedRide(created);
    });
  }

  Future<void> join(String code, String displayName, {String? operationId}) {
    return _run((_) async {
      final result = await _api.joinRide(
        code,
        displayName,
        operationId: operationId,
      );
      return RideSessionState.fromRideState(result);
    });
  }

  Future<void> selectRoute(RouteCandidate candidate) {
    return _run((previous) async {
      final ride = previous.ride;
      if (ride == null) return previous;
      final route = await _api.selectRoute(ride.id, candidate);
      return previous.withActiveRoute(route);
    });
  }

  Future<void> updateRideDetails({
    required String originPlaceId,
    required String originName,
    required double originLat,
    required double originLng,
    required String destinationPlaceId,
    required String destinationName,
    required double destinationLat,
    required double destinationLng,
  }) {
    return _run((previous) async {
      final ride = previous.ride;
      if (ride == null) return previous;

      final updated = await _api.updateRideDetails(
        rideId: ride.id,
        originPlaceId: originPlaceId,
        originName: originName,
        originLat: originLat,
        originLng: originLng,
        destinationPlaceId: destinationPlaceId,
        destinationName: destinationName,
        destinationLat: destinationLat,
        destinationLng: destinationLng,
      );

      return previous.withRouteDetails(updated);
    });
  }

  Future<void> setTravelMode(String travelMode) {
    return _run((previous) async {
      final ride = previous.ride;
      if (ride == null) return previous;
      final updated = await _api.setTravelMode(ride.id, travelMode);
      return previous.withTravelMode(updated);
    });
  }

  Future<void> startRide({String? operationId}) {
    return _run((previous) async {
      final ride = previous.ride;
      if (ride == null) return previous;
      final updated = await _api.startRide(ride.id, operationId: operationId);
      return previous.withRide(updated);
    });
  }

  Future<void> endRide() => _run((previous) async {
    final ride = previous.ride;
    if (ride == null) return previous;
    return previous.withRide(await _api.endRide(ride.id));
  });

  Future<void> leaveRide() => _run((previous) async {
    final ride = previous.ride;
    if (ride == null) return previous;
    await _api.leaveRide(ride.id);
    return previous.withStatus(RideSessionStatus.ended);
  });

  /// Poll authoritative state without hiding the current screen or overlapping mutations.
  Future<void> refresh() {
    final ride = _state.ride;
    if (ride == null ||
        _state.status == RideSessionStatus.loading ||
        _state.status == RideSessionStatus.ended ||
        _disposed) {
      return Future<void>.value();
    }
    final pending = _refreshFuture;
    if (pending != null) return pending;
    late final Future<void> refresh;
    refresh = _refreshInternal(ride).whenComplete(() {
      if (identical(_refreshFuture, refresh)) _refreshFuture = null;
    });
    _refreshFuture = refresh;
    return refresh;
  }

  Future<void> _refreshInternal(Ride ride) async {
    final operation = _operation;
    try {
      final result = await _api.getState(ride.id);
      if (!_disposed && operation == _operation && _state.ride?.id == ride.id) {
        _setState(RideSessionState.fromRideState(result));
      }
    } on ApiFailure catch (failure) {
      if (!_disposed && operation == _operation) {
        final terminal =
            failure.code == 'ride_not_found' || failure.code == 'not_a_member';
        _setState(
          _state.withStatus(
            terminal ? RideSessionStatus.ended : _state.status,
            errorMessage: terminal ? failure.message : null,
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _operation++;
    super.dispose();
  }

  Future<void> _run(
    Future<RideSessionState> Function(RideSessionState previous) action,
  ) async {
    final previous = _state;
    final operation = ++_operation;
    _setState(previous.withStatus(RideSessionStatus.loading));
    try {
      final next = await action(previous);
      if (!_disposed && operation == _operation) _setState(next);
    } on ApiFailure catch (failure) {
      if (!_disposed && operation == _operation) {
        _setState(
          previous.withStatus(
            RideSessionStatus.error,
            errorMessage: failure.message,
          ),
        );
      }
    }
  }

  void _setState(RideSessionState next) {
    _state = next;
    notifyListeners();
  }
}

String _newOperationId() {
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
