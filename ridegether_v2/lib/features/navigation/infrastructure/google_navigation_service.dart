import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:google_navigation_flutter/google_navigation_flutter.dart'
    as google;

import '../application/navigation_service.dart';
import '../domain/navigation_location.dart';
import '../domain/navigation_gps_health.dart';
import '../domain/navigation_status.dart';
import 'navigation_crash_diagnostics.dart';
import '../../rides/domain/canonical_route.dart';

Future<bool> waitForAcceptedNavigationTerms({
  required Future<bool> Function() check,
  Duration retryDelay = const Duration(milliseconds: 250),
  int maxChecks = 8,
}) async {
  assert(maxChecks > 0);
  for (var attempt = 0; attempt < maxChecks; attempt++) {
    if (await check()) return true;
    if (attempt + 1 < maxChecks) await Future<void>.delayed(retryDelay);
  }
  return false;
}

NavigationLocation googleRoadSnappedNavigationLocation({
  required double latitude,
  required double longitude,
  DateTime Function() now = DateTime.now,
}) => NavigationLocation(
  latitude: latitude,
  longitude: longitude,
  recordedAt: now().toUtc(),
);

google.NavigationTravelMode googleNavigationTravelModeFor(String travelMode) =>
    travelMode == 'TWO_WHEELER'
    ? google.NavigationTravelMode.twoWheeler
    : google.NavigationTravelMode.driving;

NavigationException? googleRouteStatusException(
  google.NavigationRouteStatus status,
) => switch (status) {
  google.NavigationRouteStatus.statusOk => null,
  google.NavigationRouteStatus.apiKeyNotAuthorized => const NavigationException(
    NavigationErrorCode.initializationFailed,
    'The Google Navigation key is not authorized for '
    'app.ridegether.mobile. Check the package, SHA-1, and Navigation SDK restriction.',
  ),
  google.NavigationRouteStatus.locationUnavailable ||
  google.NavigationRouteStatus.locationUnknown => const NavigationException(
    NavigationErrorCode.locationUnavailable,
    'Waiting for your location?',
  ),
  _ => NavigationException(NavigationErrorCode.routeRejected, switch (status) {
    google.NavigationRouteStatus.networkError =>
      'Could not reach Google Navigation. Check your connection and try again.',
    google.NavigationRouteStatus.routeNotFound =>
      'Google Navigation could not find a route to this destination.',
    google.NavigationRouteStatus.quotaExceeded ||
    google.NavigationRouteStatus.quotaCheckFailed =>
      'Google Navigation could not verify the available routing quota.',
    google.NavigationRouteStatus.duplicateWaypointsError ||
    google.NavigationRouteStatus.noWaypointsError ||
    google.NavigationRouteStatus.waypointError =>
      'Google Navigation could not use the route stops or destination.',
    google.NavigationRouteStatus.travelModeUnsupported =>
      'Google Navigation does not support this travel mode for the route.',
    google.NavigationRouteStatus.statusCanceled =>
      'The navigation route request was canceled. Try again.',
    _ => 'Google Navigation could not start this route (${status.name}).',
  }),
};

bool isGoogleFinalDestinationArrival(
  google.NavigationWaypoint arrived,
  CanonicalRoute? route,
) {
  final target = arrived.target;
  if (route == null || target == null) return false;
  bool matches(double latitude, double longitude) =>
      (target.latitude - latitude).abs() < 0.000001 &&
      (target.longitude - longitude).abs() < 0.000001;
  return matches(route.destinationLat, route.destinationLng) &&
      !route.waypoints.any((waypoint) => matches(waypoint.lat, waypoint.lng));
}

int? googleIntermediateWaypointArrivalIndex(
  google.NavigationWaypoint arrived,
  CanonicalRoute? route,
) {
  final target = arrived.target;
  if (route == null ||
      target == null ||
      isGoogleFinalDestinationArrival(arrived, route)) {
    return null;
  }
  final matches = <int>[];
  for (var index = 0; index < route.waypoints.length; index++) {
    final waypoint = route.waypoints[index];
    if ((target.latitude - waypoint.lat).abs() < 0.000001 &&
        (target.longitude - waypoint.lng).abs() < 0.000001) {
      matches.add(index);
    }
  }
  return matches.length == 1 ? matches.single : null;
}

class GoogleNavigationService
    implements
        NavigationService,
        NavigationAudioController,
        NavigationWaypointProgressSource,
        NavigationGpsHealthSource {
  static const _diagnosticsChannel = MethodChannel(
    'app.ridegether.mobile/navigation_diagnostics',
  );

  final _locations = StreamController<NavigationLocation>.broadcast();
  final _statuses = StreamController<NavigationStatus>.broadcast();
  final _waypointArrivals =
      StreamController<NavigationWaypointArrival>.broadcast();
  final _gpsHealth = StreamController<NavigationGpsHealth>.broadcast();
  StreamSubscription<google.RoadSnappedLocationUpdatedEvent>? _locationListener;
  StreamSubscription<google.OnArrivalEvent>? _arrivalListener;
  StreamSubscription<google.GpsAvailabilityChangeEvent>? _gpsListener;
  String? _gpsHealthDiagnostic;
  bool _initialized = false;
  bool _disposed = false;
  bool _rejoining = false;
  bool _hasLocation = false;
  CanonicalRoute? _arrivalRoute;

  @override
  Stream<NavigationLocation> get snappedLocations => _locations.stream;
  @override
  Stream<NavigationStatus> get status => _statuses.stream;
  @override
  Stream<NavigationWaypointArrival> get waypointArrivals =>
      _waypointArrivals.stream;
  @override
  Stream<NavigationGpsHealth> get gpsHealth => _gpsHealth.stream;
  @override
  String? get gpsHealthDiagnostic => _gpsHealthDiagnostic;

  @override
  Future<void> initialize() async {
    await _initializePluginNavigation();
    _initialized = true;
    if (_disposed) {
      await google.GoogleMapsNavigator.cleanup();
      return;
    }
    _locationListener =
        await google.GoogleMapsNavigator.setRoadSnappedLocationUpdatedListener((
          event,
        ) {
          if (_disposed) return;
          _hasLocation = true;
          _locations.add(
            googleRoadSnappedNavigationLocation(
              latitude: event.location.latitude,
              longitude: event.location.longitude,
            ),
          );
        });
    _arrivalListener = google.GoogleMapsNavigator.setOnArrivalListener((event) {
      if (_disposed || _rejoining) return;
      if (isGoogleFinalDestinationArrival(event.waypoint, _arrivalRoute)) {
        _statuses.add(NavigationStatus.arrived);
        return;
      }
      final stopIndex = googleIntermediateWaypointArrivalIndex(
        event.waypoint,
        _arrivalRoute,
      );
      final route = _arrivalRoute;
      if (stopIndex != null && route != null) {
        _waypointArrivals.add(
          NavigationWaypointArrival(
            routeVersion: route.version,
            stopIndex: stopIndex,
          ),
        );
      }
    });
    try {
      _gpsListener =
          await google.GoogleMapsNavigator.setOnGpsAvailabilityChangeListener((
            event,
          ) {
            if (_disposed) return;
            final health = event.isGpsLost
                ? NavigationGpsHealth.lost
                : event.isGpsValidForNavigation
                ? NavigationGpsHealth.available
                : NavigationGpsHealth.unknown;
            _gpsHealth.add(health);
          });
    } catch (error) {
      _gpsHealthDiagnostic =
          'GPS availability listener registration failed: '
          '${error.runtimeType}: $error';
    }
  }

  Future<void> _initializePluginNavigation() async {
    final trace = _InitializationTrace();
    try {
      if (Platform.isAndroid) {
        // On Android, initialize through NavigationApi.getNavigator(Activity,
        // ..., ENABLED). It performs the terms check and displays Google's
        // consent dialog without calling the crashing areTermsAccepted API.
        trace.stage = 'NAVIGATION_INITIALIZATION_WITH_NATIVE_TERMS';
        await NavigationCrashDiagnostics.recordStage(trace.stage);
        await _initializeNavigationSession();
        trace.sessionInitializationCompleted = true;
        await NavigationCrashDiagnostics.recordStage(
          'NAVIGATION_SESSION_INITIALIZED',
        );
        return;
      }

      trace.stage = 'TERMS_CHECK_BEFORE_PROMPT';
      await NavigationCrashDiagnostics.recordStage(trace.stage);
      var accepted = await google.GoogleMapsNavigator.areTermsAccepted();
      trace
        ..termsCheckCompleted = true
        ..termsAcceptedBeforePrompt = accepted;
      if (!accepted) {
        trace.stage = 'TERMS_DIALOG';
        await NavigationCrashDiagnostics.recordStage(trace.stage);
        final dialogAccepted =
            await google.GoogleMapsNavigator.showTermsAndConditionsDialog(
              'RideGether navigation',
              'RideGether',
            );
        trace
          ..termsDialogResult = dialogAccepted
          ..termsDialogCompleted = true;
        if (!dialogAccepted) {
          throw const _TermsAcceptanceNotPersistedException(
            'The native terms dialog reported that consent was declined.',
          );
        }

        // Navigation SDK 7.7+ stores consent through Jetpack DataStore. On some
        // Samsung devices the callback reports acceptance before a following
        // areTermsAccepted() read observes the stored value. Record that read
        // for diagnostics, but use the authoritative dialog callback to decide
        // whether the user accepted. Session initialization remains the final
        // SDK-level consent check.
        trace.stage = 'TERMS_CHECK_AFTER_PROMPT';
        await NavigationCrashDiagnostics.recordStage(trace.stage);
        trace.termsAcceptedAfterPrompt = await waitForAcceptedNavigationTerms(
          check: google.GoogleMapsNavigator.areTermsAccepted,
        );
        accepted = dialogAccepted;
      } else {
        trace.termsAcceptedAfterPrompt = true;
      }
      if (!accepted) {
        throw const _TermsAcceptanceNotPersistedException(
          'Navigation terms were not accepted.',
        );
      }
      if (_disposed) return;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      trace.stage = 'NAVIGATION_SESSION_INITIALIZATION';
      await NavigationCrashDiagnostics.recordStage(trace.stage);
      try {
        await _initializeNavigationSession();
        trace.sessionInitializationCompleted = true;
        await NavigationCrashDiagnostics.recordStage(
          'NAVIGATION_SESSION_INITIALIZED',
        );
      } on google.SessionInitializationException catch (error) {
        if (error.code == google.SessionInitializationError.termsNotAccepted &&
            await waitForAcceptedNavigationTerms(
              check: google.GoogleMapsNavigator.areTermsAccepted,
            )) {
          trace
            ..termsAcceptedAfterPrompt = true
            ..stage = 'NAVIGATION_SESSION_INITIALIZATION_RETRY';
          await NavigationCrashDiagnostics.recordStage(trace.stage);
          await Future<void>.delayed(const Duration(milliseconds: 300));
          await _initializeNavigationSession();
          trace.sessionInitializationCompleted = true;
        } else {
          rethrow;
        }
      }
    } catch (error) {
      throw await _navigationException(error, trace);
    }
  }

  Future<void> _initializeNavigationSession() =>
      google.GoogleMapsNavigator.initializeNavigationSession(
        taskRemovedBehavior: google.TaskRemovedBehavior.continueService,
      );

  Future<NavigationException> _navigationException(
    Object error,
    _InitializationTrace trace,
  ) async {
    final runtime = await _readRuntimeDiagnostics();
    final sdkStatus = _sdkStatus(error);
    final code = switch (sdkStatus) {
      'TERMS_NOT_ACCEPTED' => NavigationErrorCode.termsNotAccepted,
      'LOCATION_PERMISSION_MISSING' => NavigationErrorCode.locationUnavailable,
      _ => NavigationErrorCode.initializationFailed,
    };
    final platformMessage = error is PlatformException ? error.message : null;
    final rawMessage = platformMessage == null || platformMessage.isEmpty
        ? error.toString()
        : '${error.toString()} | platform message: $platformMessage';

    return NavigationException(
      code,
      'Navigation SDK initialization failed. Raw diagnostics are shown below.',
      diagnostics: NavigationDiagnostics(
        stage: trace.stage,
        sdkStatus: sdkStatus,
        exceptionType: error.runtimeType.toString(),
        exceptionMessage: rawMessage,
        packageName: runtime.packageName,
        fineLocationGranted: runtime.fineLocationGranted,
        coarseLocationGranted: runtime.coarseLocationGranted,
        backgroundLocationGranted: runtime.backgroundLocationGranted,
        termsCheckCompleted: trace.termsCheckCompleted,
        termsAcceptedBeforePrompt: trace.termsAcceptedBeforePrompt,
        termsDialogCompleted: trace.termsDialogCompleted,
        termsDialogResult: trace.termsDialogResult,
        termsAcceptedAfterPrompt: trace.termsAcceptedAfterPrompt,
        sessionInitializationCompleted: trace.sessionInitializationCompleted,
        runtimeDiagnosticsError: runtime.error,
      ),
    );
  }

  String _sdkStatus(Object error) {
    if (error is google.SessionInitializationException) {
      return switch (error.code) {
        google.SessionInitializationError.notAuthorized => 'NOT_AUTHORIZED',
        google.SessionInitializationError.locationPermissionMissing =>
          'LOCATION_PERMISSION_MISSING',
        google.SessionInitializationError.termsNotAccepted =>
          'TERMS_NOT_ACCEPTED',
      };
    }
    if (error is PlatformException) {
      return switch (error.code) {
        'notAuthorized' => 'NOT_AUTHORIZED',
        'termsNotAccepted' => 'TERMS_NOT_ACCEPTED',
        'networkError' => 'NETWORK_ERROR',
        'locationPermissionMissing' => 'LOCATION_PERMISSION_MISSING',
        'unknownError' => 'UNKNOWN_ERROR',
        _ => 'PLATFORM_EXCEPTION:${error.code}',
      };
    }
    if (error is _TermsAcceptanceNotPersistedException) {
      return 'TERMS_NOT_ACCEPTED';
    }
    return 'UNEXPECTED_ERROR:${error.runtimeType}';
  }

  Future<_RuntimeDiagnostics> _readRuntimeDiagnostics() async {
    try {
      final values = await _diagnosticsChannel.invokeMapMethod<String, Object?>(
        'getRuntimeDiagnostics',
      );
      return _RuntimeDiagnostics(
        packageName: values?['packageName'] as String? ?? 'not available',
        fineLocationGranted: values?['fineLocationGranted'] as bool?,
        coarseLocationGranted: values?['coarseLocationGranted'] as bool?,
        backgroundLocationGranted:
            values?['backgroundLocationGranted'] as bool?,
      );
    } catch (error) {
      return _RuntimeDiagnostics(
        packageName: 'not available',
        error: error.toString(),
      );
    }
  }

  Future<void> _load(google.Destinations destinations) async {
    if (_disposed) return;
    if (!_hasLocation) {
      throw const NavigationException(
        NavigationErrorCode.locationUnavailable,
        'Waiting for your location?',
      );
    }
    await NavigationCrashDiagnostics.recordStage('SET_DESTINATIONS');
    final result = await google.GoogleMapsNavigator.setDestinations(
      destinations,
    );
    final failure = googleRouteStatusException(result);
    if (failure != null) throw failure;
  }

  @override
  Future<void> loadCanonicalRoute(CanonicalRoute route) async {
    _rejoining = false;
    _arrivalRoute = null;
    await _load(
      google.Destinations(
        waypoints: [
          for (final waypoint in route.waypoints)
            google.NavigationWaypoint.withLatLngTarget(
              title: waypoint.name,
              target: google.LatLng(
                latitude: waypoint.lat,
                longitude: waypoint.lng,
              ),
            ),
          google.NavigationWaypoint.withLatLngTarget(
            title: 'Ride destination',
            target: google.LatLng(
              latitude: route.destinationLat,
              longitude: route.destinationLng,
            ),
          ),
        ],
        displayOptions: google.NavigationDisplayOptions(),
        routeTokenOptions: google.RouteTokenOptions(
          routeToken: route.routeToken,
          travelMode: googleNavigationTravelModeFor(route.travelMode),
        ),
      ),
    );
    if (!_disposed) _arrivalRoute = route;
  }

  @override
  Future<void> loadRejoinRoute({
    required RoutePoint rejoinPoint,
    required CanonicalRoute canonicalRoute,
  }) async {
    _rejoining = true;
    _arrivalRoute = null;
    await _load(
      google.Destinations(
        waypoints: [
          google.NavigationWaypoint.withLatLngTarget(
            title: 'Rejoin group route',
            target: google.LatLng(
              latitude: rejoinPoint.latitude,
              longitude: rejoinPoint.longitude,
            ),
          ),
        ],
        displayOptions: google.NavigationDisplayOptions(),
        routingOptions: google.RoutingOptions(
          travelMode: googleNavigationTravelModeFor(canonicalRoute.travelMode),
        ),
      ),
    );
  }

  @override
  Future<void> startGuidance() async {
    if (!_disposed) {
      await NavigationCrashDiagnostics.recordStage('START_GUIDANCE');
      await google.GoogleMapsNavigator.startGuidance();
      await NavigationCrashDiagnostics.recordStage('GUIDANCE_STARTED');
    }
  }

  @override
  Future<void> continueToNextWaypoint() async {
    if (!_initialized || _disposed || _rejoining) return;
    final response =
        await google.GoogleMapsNavigator.continueToNextDestination();
    if (response.waypoint == null) {
      throw const NavigationException(
        NavigationErrorCode.routeRejected,
        'The next group destination is unavailable. Refresh the ride.',
      );
    }
  }

  @override
  Future<void> stopGuidance() async {
    if (_initialized) await google.GoogleMapsNavigator.stopGuidance();
  }

  @override
  Future<void> setAudioMuted(bool muted) async {
    if (!_initialized || _disposed) {
      throw StateError('Navigation is not ready for audio controls.');
    }
    await google.GoogleMapsNavigator.setAudioGuidance(
      google.NavigationAudioGuidanceSettings(
        guidanceType: muted
            ? google.NavigationAudioGuidanceType.silent
            : google.NavigationAudioGuidanceType.alertsAndGuidance,
      ),
    );
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _locationListener?.cancel();
    await _arrivalListener?.cancel();
    await _gpsListener?.cancel();
    if (_initialized) await google.GoogleMapsNavigator.cleanup();
    await _locations.close();
    await _statuses.close();
    await _waypointArrivals.close();
    await _gpsHealth.close();
  }
}

class _InitializationTrace {
  String stage = 'NOT_STARTED';
  bool termsCheckCompleted = false;
  bool? termsAcceptedBeforePrompt;
  bool termsDialogCompleted = false;
  bool? termsDialogResult;
  bool? termsAcceptedAfterPrompt;
  bool sessionInitializationCompleted = false;
}

class _RuntimeDiagnostics {
  const _RuntimeDiagnostics({
    required this.packageName,
    this.fineLocationGranted,
    this.coarseLocationGranted,
    this.backgroundLocationGranted,
    this.error,
  });

  final String packageName;
  final bool? fineLocationGranted;
  final bool? coarseLocationGranted;
  final bool? backgroundLocationGranted;
  final String? error;
}

class _TermsAcceptanceNotPersistedException implements Exception {
  const _TermsAcceptanceNotPersistedException(this.message);

  final String message;

  @override
  String toString() => message;
}
