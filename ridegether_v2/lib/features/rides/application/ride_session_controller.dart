import 'package:flutter/foundation.dart';

import '../../../core/api/api_failure.dart';
import '../data/ride_api.dart';
import '../domain/canonical_route.dart';
import '../domain/ride.dart';
import '../domain/ride_member.dart';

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

  RideSessionState withRide(Ride nextRide) => RideSessionState._(
        status: nextRide.isActive ? RideSessionStatus.activeRide : RideSessionStatus.waitingRoom,
        ride: nextRide,
        activeRoute: activeRoute,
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

  Future<void> join(String code, String displayName) async {
    _setState(const RideSessionState.loading());
    try {
      final result = await _api.joinRide(code, displayName);
      _setState(RideSessionState.fromRideState(result));
    } on ApiFailure catch (failure) {
      _setState(RideSessionState.error(failure.message));
    }
  }

  Future<void> startRide() async {
    final previous = _state;
    final ride = previous.ride;
    if (ride == null) return;
    _setState(const RideSessionState.loading());
    try {
      final updated = await _api.startRide(ride.id);
      _setState(previous.withRide(updated));
    } on ApiFailure catch (failure) {
      _setState(RideSessionState.error(failure.message));
    }
  }

  void _setState(RideSessionState next) {
    _state = next;
    notifyListeners();
  }
}
