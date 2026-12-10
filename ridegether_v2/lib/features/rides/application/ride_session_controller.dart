import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../../core/api/api_failure.dart';
import '../data/ride_api.dart';
import '../domain/canonical_route.dart';
import '../domain/ride.dart';
import '../domain/ride_member.dart';
import '../domain/ride_location_snapshot.dart';
import '../domain/ride_route_progress.dart';
import '../domain/route_candidate.dart';
import '../domain/route_proposal.dart';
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
    this.routeProgress,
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
  final RideRouteProgress? routeProgress;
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
    routeProgress: state.routeProgress,
  );

  factory RideSessionState.fromCreatedRide(CreatedRide created) =>
      RideSessionState._(
        status: RideSessionStatus.waitingRoom,
        ride: created.ride,
        activeRoute: created.activeRoute,
        members: [created.member],
        myMemberId: created.member.id,
        routeProgress: created.activeRoute == null
            ? null
            : RideRouteProgress.initial(created.activeRoute!.version),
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
    routeProgress: routeProgress,
    errorMessage: errorMessage,
  );

  RideSessionState withRouteProgress(RideRouteProgress progress) =>
      RideSessionState._(
        status: status,
        ride: ride,
        activeRoute: activeRoute,
        members: members,
        locations: locations,
        events: events,
        myMemberId: myMemberId,
        routeProgress: progress,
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
    routeProgress: activeRoute == null
        ? null
        : routeProgress?.routeVersion == activeRoute!.version
        ? routeProgress
        : RideRouteProgress.initial(activeRoute!.version),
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
    routeProgress: RideRouteProgress.initial(route.version),
  );
}

/// Pure ride-session state machine. Navigation/Google SDK concerns are handled
/// elsewhere; this only decides waitingRoom vs. activeRide vs. error.
class RideSessionController extends ChangeNotifier {
  RideSessionController(this._api);
  final RideApi _api;
  int _operation = 0;
  Future<void>? _refreshFuture;
  int? _activeRideMutationOperation;
  String? _pendingRouteProgressKey;
  String? _pendingRouteProgressOperationId;
  bool _disposed = false;
  String? _proposalKey;
  String? _proposalOperationId;

  RideSessionState _state = const RideSessionState.idle();
  RideSessionState get state => _state;

  void resetForAuthChange() {
    if (_disposed) return;
    _operation++;
    _refreshFuture = null;
    _activeRideMutationOperation = null;
    _pendingRouteProgressKey = null;
    _pendingRouteProgressOperationId = null;
    _proposalKey = null;
    _proposalOperationId = null;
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

  Future<void> selectRoute(
    RouteCandidate candidate, {
    List<RouteWaypoint> waypoints = const [],
    int? expectedRouteVersion,
  }) {
    return _run((previous) async {
      final ride = previous.ride;
      if (ride == null) return previous;
      final route = await _api.selectRoute(
        ride.id,
        candidate,
        waypoints: waypoints,
        expectedRouteVersion: expectedRouteVersion,
      );
      return previous.withActiveRoute(route);
    }, preserveWaitingRoom: expectedRouteVersion != null);
  }

  Future<RouteProposal> proposeRoute({
    required RouteProposalKind kind,
    required String placeId,
    String? proposalId,
    String? sessionToken,
    RouteWaypoint? stopPlan,
  }) async {
    final ride = _state.ride;
    final version = _state.activeRoute?.version;
    if (ride == null ||
        version == null ||
        _state.status != RideSessionStatus.activeRide) {
      throw const ApiFailure(
        'An active route is required.',
        code: 'route_required',
      );
    }
    final key =
        '${ride.id}:$version:${kind.name}:$placeId:${stopPlan?.category.name}:${stopPlan?.dwellS}:${stopPlan?.notes}';
    if (key != _proposalKey) {
      _proposalKey = key;
      _proposalOperationId = _newOperationId();
    }
    final id = proposalId ?? _proposalOperationId!;
    final proposal = await _api.proposeRoute(
      rideId: ride.id,
      proposalId: id,
      expectedRouteVersion: version,
      kind: kind,
      placeId: placeId,
      sessionToken: sessionToken ?? id,
      stopPlan: stopPlan,
    );
    if (_state.ride?.id != ride.id) {
      throw const ApiFailure('Ride changed.', code: 'selection_expired');
    }
    await refresh();
    _proposalKey = null;
    _proposalOperationId = null;
    return proposal;
  }

  Future<void> resolveRouteProposal(
    String proposalId,
    String resolution,
  ) async {
    final ride = _state.ride;
    if (ride == null) {
      throw const ApiFailure('Ride unavailable.', code: 'ride_not_found');
    }
    await _api.resolveRouteProposal(
      rideId: ride.id,
      proposalId: proposalId,
      resolution: resolution,
    );
    await refresh();
  }

  Future<void> approveRouteProposal(
    String proposalId, {
    required double originLat,
    required double originLng,
    required RouteCandidate candidate,
  }) async {
    ApiFailure? failure;
    int? version;
    await _run((previous) async {
      final ride = previous.ride;
      if (ride == null) {
        throw const ApiFailure('Ride unavailable.', code: 'ride_not_found');
      }
      try {
        final applied = await _api.approveRouteProposal(
          rideId: ride.id,
          proposalId: proposalId,
          originLat: originLat,
          originLng: originLng,
          candidate: candidate,
        );
        version = applied.version;
        final current = await _api.getState(ride.id);
        if (current.activeRoute == null ||
            current.activeRoute!.version < applied.version) {
          throw const ApiFailure(
            'Refresh the group route.',
            code: 'route_refresh_pending',
          );
        }
        return RideSessionState.fromRideState(current);
      } on ApiFailure catch (error) {
        failure = error;
        rethrow;
      }
    }, preserveActiveRide: true);
    if (failure != null) throw failure!;
    if (version == null) {
      throw const ApiFailure('Approval interrupted.', code: 'operation_failed');
    }
  }

  Future<void> selectWaitingRoute(
    RouteCandidate candidate, {
    required int expectedRouteVersion,
    required List<RouteWaypoint> waypoints,
  }) async {
    ApiFailure? failure;
    int? appliedVersion;
    final rideId = _state.ride?.id;
    await _run((previous) async {
      if (previous.status != RideSessionStatus.waitingRoom ||
          previous.ride == null) {
        throw const ApiFailure(
          'The ride is no longer waiting.',
          code: 'action_not_available',
        );
      }
      try {
        final route = await _api.selectRoute(
          previous.ride!.id,
          candidate,
          waypoints: waypoints,
          expectedRouteVersion: expectedRouteVersion,
        );
        appliedVersion = route.version;
        final refreshed = await _api.getState(previous.ride!.id);
        if (refreshed.ride.id != rideId ||
            refreshed.activeRoute == null ||
            refreshed.activeRoute!.version < route.version) {
          throw const ApiFailure(
            'Refresh the group route and try again.',
            code: 'route_refresh_pending',
          );
        }
        return RideSessionState.fromRideState(refreshed);
      } on ApiFailure catch (error) {
        failure = error;
        rethrow;
      }
    }, preserveWaitingRoom: true);
    if (failure != null) throw failure!;
    if (appliedVersion == null ||
        _state.ride?.id != rideId ||
        (_state.activeRoute?.version ?? 0) < appliedVersion!) {
      throw const ApiFailure(
        'The route selection expired.',
        code: 'selection_expired',
      );
    }
  }

  Future<void> replaceActiveRoute({
    required int expectedRouteVersion,
    required String operationId,
    required double originLat,
    required double originLng,
    PlaceDetails? destination,
    List<RouteWaypoint> waypoints = const [],
    required RouteCandidate candidate,
  }) async {
    int? appliedVersion;
    ApiFailure? replacementFailure;
    await _run((previous) async {
      final ride = previous.ride;
      if (ride == null) return previous;
      try {
        final applied = await _api.replaceActiveRoute(
          rideId: ride.id,
          expectedRouteVersion: expectedRouteVersion,
          operationId: operationId,
          originLat: originLat,
          originLng: originLng,
          destination: destination,
          waypoints: waypoints,
          candidate: candidate,
        );
        appliedVersion = applied.version;
        final refreshed = await _api.getState(ride.id);
        final refreshedVersion = refreshed.activeRoute?.version;
        if (refreshed.ride.id != ride.id ||
            refreshedVersion == null ||
            refreshedVersion < applied.version ||
            refreshed.ride.activeRouteVersion != refreshedVersion) {
          throw const ApiFailure(
            'The updated route is not available yet. Refresh and try again.',
            code: 'route_refresh_pending',
          );
        }
        return RideSessionState.fromRideState(refreshed);
      } on ApiFailure catch (failure) {
        replacementFailure = failure;
        rethrow;
      }
    }, preserveActiveRide: true);
    if (replacementFailure != null) throw replacementFailure!;
    final completedVersion = appliedVersion;
    if (_state.status != RideSessionStatus.activeRide ||
        completedVersion == null ||
        _state.activeRoute == null ||
        _state.activeRoute!.version < completedVersion) {
      throw ApiFailure(
        _state.errorMessage ?? 'The updated route is not available yet.',
        code: _state.status == RideSessionStatus.error
            ? 'route_replace_failed'
            : 'route_refresh_pending',
      );
    }
  }

  Future<void> updateRouteProgress({
    required RideRouteProgressAction action,
    required int stopIndex,
    String? operationId,
  }) async {
    ApiFailure? updateFailure;
    await _run((previous) async {
      final ride = previous.ride;
      final route = previous.activeRoute;
      if (ride == null || route == null) {
        throw const ApiFailure(
          'No active route is available for this stop.',
          code: 'route_required',
        );
      }
      final requestKey =
          '${ride.id}:${route.version}:$stopIndex:${action.name}';
      try {
        final progress = await _api.updateRouteProgress(
          rideId: ride.id,
          routeVersion: route.version,
          stopIndex: stopIndex,
          progressAction: action,
          operationId: operationId ?? _routeProgressOperationIdFor(requestKey),
        );
        if (_pendingRouteProgressKey == requestKey) {
          _pendingRouteProgressKey = null;
          _pendingRouteProgressOperationId = null;
        }
        if (progress.routeVersion != route.version) {
          throw const ApiFailure(
            'The group route changed. Refresh the ride before continuing.',
            code: 'route_version_mismatch',
          );
        }
        return previous.withRouteProgress(progress);
      } on ApiFailure catch (failure) {
        updateFailure = failure;
        rethrow;
      }
    }, preserveActiveRide: true);
    if (updateFailure != null) throw updateFailure!;
  }

  String _routeProgressOperationIdFor(String requestKey) {
    if (_pendingRouteProgressKey != requestKey ||
        _pendingRouteProgressOperationId == null) {
      _pendingRouteProgressKey = requestKey;
      _pendingRouteProgressOperationId = _newOperationId();
    }
    return _pendingRouteProgressOperationId!;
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
    if (_activeRideMutationOperation != null) {
      return Future<void>.error(
        const ApiFailure(
          'Wait for the route update to finish.',
          code: 'operation_in_progress',
        ),
      );
    }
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
        _activeRideMutationOperation != null ||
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
    Future<RideSessionState> Function(RideSessionState previous) action, {
    bool preserveActiveRide = false,
    bool preserveWaitingRoom = false,
  }) async {
    final previous = _state;
    final operation = ++_operation;
    final preserve =
        (preserveActiveRide &&
            previous.status == RideSessionStatus.activeRide) ||
        (preserveWaitingRoom &&
            previous.status == RideSessionStatus.waitingRoom);
    if (preserve) {
      _activeRideMutationOperation = operation;
    } else {
      _setState(previous.withStatus(RideSessionStatus.loading));
    }
    try {
      final next = await action(previous);
      if (!_disposed && operation == _operation) _setState(next);
    } on ApiFailure catch (failure) {
      if (!_disposed && operation == _operation) {
        final terminal =
            preserve &&
            (failure.code == 'ride_not_found' ||
                failure.code == 'not_a_member');
        _setState(
          previous.withStatus(
            terminal
                ? RideSessionStatus.ended
                : preserve
                ? previous.status
                : RideSessionStatus.error,
            errorMessage: failure.message,
          ),
        );
      }
    } finally {
      if (_activeRideMutationOperation == operation) {
        _activeRideMutationOperation = null;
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
