import 'dart:async';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../application/navigation_service.dart';
import '../application/navigation_session_controller.dart';
import '../application/location_permission_service.dart';
import '../domain/navigation_status.dart';
import '../infrastructure/google_navigation_host.dart';
import '../infrastructure/google_navigation_service.dart';
import '../../rides/domain/canonical_route.dart';

class LiveNavigationScreen extends StatefulWidget {
  const LiveNavigationScreen({
    super.key,
    required this.route,
    this.mapId,
    this.riderCount = 1,
    this.navigationService,
    this.permissionService,
    this.rideActions,
  });
  final CanonicalRoute route;
  final String? mapId;
  final int riderCount;
  final NavigationService? navigationService;
  final LocationPermissionService? permissionService;
  final Widget? rideActions;
  @override
  State<LiveNavigationScreen> createState() => _LiveNavigationScreenState();
}

class _LiveNavigationScreenState extends State<LiveNavigationScreen> {
  NavigationSessionController? _controller;
  StreamSubscription<NavigationStatus>? _subscription;
  NavigationStatus _status = NavigationStatus.idle;
  String? _error;
  NavigationErrorCode? _errorCode;
  NavigationDiagnostics? _diagnostics;
  bool _restarting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_start());
    });
  }

  Future<void> _start() async {
    if (_restarting) return;
    _restarting = true;
    await _subscription?.cancel();
    await _controller?.dispose();
    if (!mounted) return;
    setState(() {
      _error = null;
      _errorCode = null;
      _diagnostics = null;
      _status = NavigationStatus.requestingPermission;
    });
    final controller = NavigationSessionController(
      navigationService: widget.navigationService ?? GoogleNavigationService(),
      permissionService:
          widget.permissionService ??
          LocationPermissionService.permissionHandler(),
      route: widget.route,
    );
    _controller = controller;
    _subscription = controller.statuses.listen((status) {
      if (mounted) setState(() => _status = status);
    });
    try {
      await controller.start();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error is NavigationException
              ? error.userMessage
              : 'Unexpected navigation failure: ${error.runtimeType}: $error';
          _errorCode = error is NavigationException ? error.code : null;
          _diagnostics = error is NavigationException
              ? error.diagnostics
              : null;
        });
      }
    } finally {
      _restarting = false;
    }
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    unawaited(_controller?.dispose().catchError((Object _) {}));
    super.dispose();
  }

  String? get _message =>
      _error ??
      switch (_status) {
        NavigationStatus.idle || NavigationStatus.requestingPermission =>
          'Allow location access to navigate.',
        NavigationStatus.permissionDenied =>
          'Location permission is needed for navigation.',
        NavigationStatus.permissionPermanentlyDenied =>
          'Enable location permission in app settings, then retry.',
        NavigationStatus.initializing => 'Starting navigation?',
        NavigationStatus.waitingForLocation => 'Waiting for your location?',
        NavigationStatus.routeLoading => 'Loading your group route?',
        NavigationStatus.offRoute ||
        NavigationStatus.rejoining => 'Off route, rejoining',
        NavigationStatus.arrived => 'You have arrived.',
        NavigationStatus.error =>
          'Navigation could not continue. Please retry.',
        NavigationStatus.onRoute => null,
      };

  @override
  Widget build(BuildContext context) {
    final needsRetry =
        _error != null ||
        {
          NavigationStatus.permissionDenied,
          NavigationStatus.permissionPermanentlyDenied,
          NavigationStatus.error,
        }.contains(_status);
    final showMap = {
      NavigationStatus.waitingForLocation,
      NavigationStatus.routeLoading,
      NavigationStatus.onRoute,
      NavigationStatus.offRoute,
      NavigationStatus.rejoining,
      NavigationStatus.arrived,
    }.contains(_status);
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  if (showMap)
                    GoogleNavigationHost(mapId: widget.mapId)
                  else
                    const Center(child: Icon(Icons.navigation, size: 64)),
                  if (_message != null)
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: MediaQuery.sizeOf(context).height * 0.72,
                          maxWidth: 760,
                        ),
                        child: Card(
                          margin: const EdgeInsets.all(12),
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(_message!, textAlign: TextAlign.center),
                                if (_diagnostics != null) ...[
                                  const SizedBox(height: 12),
                                  Text(
                                    'Navigation diagnostics',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium,
                                  ),
                                  const SizedBox(height: 8),
                                  SelectableText(
                                    _diagnostics!.displayText,
                                    style: const TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                                if (_status ==
                                    NavigationStatus
                                        .permissionPermanentlyDenied)
                                  TextButton(
                                    onPressed: openAppSettings,
                                    child: const Text('Open settings'),
                                  ),
                                if (needsRetry)
                                  TextButton(
                                    onPressed: _start,
                                    child: Text(
                                      _errorCode ==
                                              NavigationErrorCode
                                                  .termsNotAccepted
                                          ? 'Review navigation terms'
                                          : 'Retry',
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Expanded(child: Text('Riders: ${widget.riderCount}')),
                  if (widget.rideActions != null) widget.rideActions!,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
