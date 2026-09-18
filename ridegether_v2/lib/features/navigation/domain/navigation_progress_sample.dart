import 'navigation_location.dart';
import 'navigation_status.dart';

class NavigationProgressSample {
  const NavigationProgressSample({
    required this.location,
    required this.routeProgressM,
    required this.navigationState,
    required this.routeVersion,
  });

  final NavigationLocation location;
  final double routeProgressM;
  final NavigationStatus navigationState;
  final int routeVersion;
}
