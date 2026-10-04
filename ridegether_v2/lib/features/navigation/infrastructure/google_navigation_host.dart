import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_navigation_flutter/google_navigation_flutter.dart';

abstract interface class NavigationMapPowerController {
  Future<void> setBuildingsEnabled(bool enabled);
}

class _GoogleNavigationMapPowerController
    implements NavigationMapPowerController {
  const _GoogleNavigationMapPowerController(this._controller);

  final GoogleNavigationViewController _controller;

  @override
  Future<void> setBuildingsEnabled(bool enabled) =>
      _controller.setBuildingsEnabled(enabled);
}

@visibleForTesting
Future<void> configureNavigationMapForEfficiency(
  NavigationMapPowerController controller,
) => controller.setBuildingsEnabled(false);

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
    onViewCreated: (controller) {
      onViewCreated(controller);
      unawaited(_configureForEfficiency(controller));
    },
  );

  Future<void> _configureForEfficiency(
    GoogleNavigationViewController controller,
  ) async {
    try {
      await configureNavigationMapForEfficiency(
        _GoogleNavigationMapPowerController(controller),
      );
    } catch (error, stackTrace) {
      debugPrint('Could not disable navigation-map buildings: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }
}
