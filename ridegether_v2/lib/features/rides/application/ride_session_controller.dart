import 'package:flutter/foundation.dart';

import '../../../core/api/api_failure.dart';
import '../data/ride_api.dart';
import '../domain/canonical_route.dart';
import '../domain/ride.dart';
import '../domain/ride_member.dart';
import '../domain/route_candidate.dart';

enum RideSessionStatus { idle, loading, waitingRoom, activeRide, error }

class RideSessionState {
  const RideSessionState._({
    required this.status,
    this.ride,
    this.activeRoute,
    this.members = const [],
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
  final String? myMemberId;
  final String? errorMessage;

  /// Late joiners land directly on activeRide; only a `waiting` ride shows the waiting room.
  factory RideSessionState.fromRideState(RideState state) => RideSessionState._(
        status: state.ride.isActive ? RideSessionStatus.activeRide : RideSessionStatus.waitingRoom,
        ride: state.ride,
        activeRoute: state.activeRoute,
        members: state.members,
        myMemberId: state.myMemberId,
      );

  factory RideSessionState.fromCreatedRide(CreatedRide created) => RideSessionState._(
        status: RideSessionStatus.waitingRoom,
        ride: created.ride,
        members: [created.member],
        myMemberId: created.member.id,
      );

  RideSessionState withRide(Ride nextRide) => RideSessionState._(
        status: nextRide.isActive ? RideSessionStatus.activeRide : RideSessionStatus.waitingRoom,
        ride: nextRide,
        activeRoute: activeRoute,
        members: members,
        myMemberId: myMemberId,
      );

  RideSessionState withActiveRoute(CanonicalRoute route) => RideSessionState._(
        status: status,
        ride: ride,
        activeRoute: route,
        members: members,
        myMemberId: myMemberId,
      );
}

/// Pure ride-session state machine. Navigation/Google SDK concerns are handled
/// elsewhere; this only decides waitingRoom vs. activeRide vs. error.
class RideSessionController extends ChangeNotifier {
  RideSessionController(this._api);
  final RideApi _api;

  RideSessionState _state = const RideSessionState.idle();
  RideSessionState get state => _state;

  Future<void> createRide({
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
    String travelMode = 'DRIVE',
    int behindThresholdM = 800,
  }) {
    return _run((_) async {
      final created = await _api.createRide(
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
      );
      return RideSessionState.fromCreatedRide(created);
    });
  }

  Future<void> join(String code, String displayName) {
    return _run((_) async {
      final result = await _api.joinRide(code, displayName);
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

  Future<void> startRide() {
    return _run((previous) async {
      final ride = previous.ride;
      if (ride == null) return previous;
      final updated = await _api.startRide(ride.id);
      return previous.withRide(updated);
    });
  }

  Future<void> _run(Future<RideSessionState> Function(RideSessionState previous) action) async {
    final previous = _state;
    _setState(const RideSessionState.loading());
    try {
      _setState(await action(previous));
    } on ApiFailure catch (failure) {
      _setState(RideSessionState.error(failure.message));
    }
  }

  void _setState(RideSessionState next) {
    _state = next;
    notifyListeners();
  }
}
