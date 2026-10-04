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
      case 'invalid_travel_mode':
        return const ApiFailure('Choose Motorcycle or Car to continue.');
      case 'route_candidate_required':
      case 'place_required':
        return const ApiFailure('Choose a location to continue.');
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
