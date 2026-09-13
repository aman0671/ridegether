class ApiFailure implements Exception {
  const ApiFailure(this.message);

  final String message;

  factory ApiFailure.fromBackendCode(String code) {
    switch (code) {
      case 'ride_not_found':
        return const ApiFailure('This ride has ended or no longer exists.');
      case 'display_name_required':
        return const ApiFailure('Please enter a display name.');
      case 'leader_only':
        return const ApiFailure('Only the ride leader can do that.');
      case 'not_a_member':
        return const ApiFailure('You are not a member of this ride.');
      case 'route_required':
        return const ApiFailure('Choose a route before starting the ride.');
      case 'active_route_change_not_enabled':
        return const ApiFailure('The route cannot be changed once the ride has started.');
      case 'route_candidate_required':
      case 'place_required':
        return const ApiFailure('Choose a location to continue.');
      default:
        return const ApiFailure('Something went wrong. Please try again.');
    }
  }

  @override
  String toString() => message;
}
