class ApiFailure implements Exception {
  const ApiFailure(this.message, {this.code});

  final String? code;

  final String message;

  factory ApiFailure.fromBackendCode(String code) {
    switch (code) {
      case 'ride_not_found':
        return const ApiFailure(
          'This ride has ended or no longer exists.',
          code: 'ride_not_found',
        );
      case 'display_name_required':
        return const ApiFailure('Please enter a display name.');
      case 'leader_only':
        return const ApiFailure('Only the ride leader can do that.');
      case 'not_a_member':
        return const ApiFailure(
          'You are not a member of this ride.',
          code: 'not_a_member',
        );
      case 'google_not_configured':
        return const ApiFailure(
          'Route search is not configured yet. Please try again later.',
        );
      case 'route_required':
        return const ApiFailure('Choose a route before starting the ride.');
      case 'active_route_change_not_enabled':
        return const ApiFailure(
          'The route cannot be changed once the ride has started.',
        );
      case 'group_not_ready':
        return const ApiFailure(
          'Wait for every active rider to arrive, or skip this stop.',
          code: 'group_not_ready',
        );
      case 'stop_progress_changed':
        return const ApiFailure(
          'Stop progress changed. Refresh the ride and reopen the route editor.',
          code: 'stop_progress_changed',
        );
      case 'stop_waiting':
        return const ApiFailure(
          'Resume or skip the current stop before changing the route.',
          code: 'stop_waiting',
        );
      case 'invalid_travel_mode':
        return const ApiFailure('Choose Motorcycle or Car to continue.');
      case 'route_candidate_required':
        return const ApiFailure(
          'The route changed. Preview routes again.',
          code: 'route_candidate_required',
        );
      case 'route_proof_unavailable':
        return const ApiFailure(
          'Route changes with stops are temporarily unavailable.',
          code: 'route_proof_unavailable',
        );
      case 'place_required':
        return const ApiFailure(
          'Choose a location to continue.',
          code: 'place_required',
        );
      default:
        return ApiFailure(
          'Something went wrong. Please try again.',
          code: code,
        );
    }
  }

  @override
  String toString() => message;
}
