import 'package:flutter/material.dart';
import 'package:google_navigation_flutter/google_navigation_flutter.dart';

class GoogleNavigationHost extends StatelessWidget {
  const GoogleNavigationHost({
    super.key,
    this.mapId,
    required this.onViewCreated,
  });
  final String? mapId;
  final ValueChanged<GoogleNavigationViewController> onViewCreated;
  @override
  Widget build(BuildContext context) => GoogleMapsNavigationView(
    mapId: mapId,
    initialNavigationUIEnabledPreference:
        NavigationUIEnabledPreference.automatic,
    // `automatic` enables the native navigation UI once the session is ready.
    // Calling setNavigationUIEnabled(true) again from this async-void callback
    // can surface an unhandled platform error while the Android view is still
    // attaching to the session.
    onViewCreated: onViewCreated,
  );
}
