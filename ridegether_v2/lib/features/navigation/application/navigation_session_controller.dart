import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:ridegether_v2/features/navigation/application/location_permission_service.dart';
import 'package:ridegether_v2/features/navigation/application/navigation_service.dart';
import 'package:ridegether_v2/features/navigation/application/rejoin_planner.dart';
import 'package:ridegether_v2/features/navigation/application/route_geometry.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_location.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_gps_health.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_progress_sample.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_status.dart';
import 'package:ridegether_v2/features/rides/domain/canonical_route.dart';

Future<bool> _cancelMissingDisclosure() async => false;

class NavigationSessionController {
  NavigationSessionController({
    required this._navigationService,
    required this._permissionService,
    this.requestBackgroundLocationDisclosure,
    required this._route,
    bool initialAudioMuted = true,
    this.deviationThresholdM = 60,
    this.requiredDeviationSamples = 3,
    this.requiredRejoinSamples = 3,
  }) : _desiredAudioMuted = initialAudioMuted;

  final NavigationService _navigationService;
  final LocationPermissionService _permissionService;
  final RequestBackgroundLocationDisclosure?
  requestBackgroundLocationDisclosure;
  CanonicalRoute _route;
  late List<RoutePoint> _canonicalPolyline;
  final double deviationThresholdM;
  final int requiredDeviationSamples;
  final int requiredRejoinSamples;

  final StreamController<NavigationStatus> _statusController =
      StreamController<NavigationStatus>.broadcast();
  final StreamController<NavigationProgressSample> _progressSamplesController =
      StreamController<NavigationProgressSample>.broadcast();
  final StreamController<NavigationGpsHealth> _gpsHealthController =
      StreamController<NavigationGpsHealth>.broadcast();

  StreamSubscription<NavigationLocation>? _locationSubscription;
  StreamSubscription<NavigationStatus>? _serviceStatusSubscription;
  StreamSubscription<NavigationGpsHealth>? _gpsHealthSubscription;
  Completer<NavigationLocation>? _firstLocation;
  RouteProjection? _lastGoodProjection;
  NavigationStatus _currentStatus = NavigationStatus.idle;
  int _deviationSamples = 0;
  int _rejoinSamples = 0;
  bool _guidanceStarted = false;
  bool _guidanceStopped = false;
  bool _locationTrackingStarted = false;
  final _permissionReady = Completer<bool>();
  Future<bool> get permissionReady => _permissionReady.future;
  bool _transitionInProgress = false;
  bool _disposed = false;
  Future<void>? _startOperation;
  Future<void> _audioUpdateTail = Future<void>.value();
  bool _desiredAudioMuted;
  NavigationGpsHealth _currentGpsHealth = NavigationGpsHealth.unknown;
  String? _gpsHealthDiagnostic;

  NavigationStatus get currentStatus => _currentStatus;
  Stream<NavigationStatus> get statuses => _statusController.stream;
  Stream<NavigationProgressSample> get progressSamples =>
      _progressSamplesController.stream;
  Stream<NavigationWaypointArrival> get waypointArrivals =>
      _navigationService is NavigationWaypointProgressSource
      ? (_navigationService as NavigationWaypointProgressSource)
            .waypointArrivals
      : const Stream<NavigationWaypointArrival>.empty();
  bool get desiredAudioMuted => _desiredAudioMuted;
  NavigationGpsHealth get currentGpsHealth => _currentGpsHealth;
  Stream<NavigationGpsHealth> get gpsHealth => _gpsHealthController.stream;
  String? get gpsHealthDiagnostic => _gpsHealthDiagnostic;

  Future<void> start() => _startOperation ??= _start();

  Future<void> continueToNextWaypoint() async {
    if (_disposed || !_guidanceStarted || _guidanceStopped) return;
    if (_navigationService is! NavigationWaypointProgressSource) {
      throw UnsupportedError('Waypoint navigation is unavailable.');
    }
    await (_navigationService as NavigationWaypointProgressSource)
        .continueToNextWaypoint();
  }

  Future<void> replaceCanonicalRoute(CanonicalRoute route) async {
    if (_disposed || route.version <= _route.version) return;
    late final List<RoutePoint> nextPolyline;
    try {
      nextPolyline = decodeEncodedPolyline(route.encodedPolyline);
    } on FormatException {
      throw const NavigationException(
        NavigationErrorCode.routeRejected,
        'The updated group route is invalid. Refresh the ride and try again.',
      );
    }
    if (!_guidanceStarted || _guidanceStopped) {
      _route = route;
      _canonicalPolyline = nextPolyline;
      return;
    }
    if (_transitionInProgress) {
      throw StateError('A navigation transition is already in progress.');
    }

    _transitionInProgress = true;
    _setStatus(NavigationStatus.routeLoading);
    try {
      await _navigationService.loadCanonicalRoute(route);
      if (_disposed || _guidanceStopped) return;
      _route = route;
      _canonicalPolyline = nextPolyline;
      _deviationSamples = 0;
      _rejoinSamples = 0;
      _lastGoodProjection = null;
      await _applyDesiredAudio();
      if (_disposed || _guidanceStopped) return;
      await _navigationService.startGuidance();
      if (_disposed || _guidanceStopped) return;
      await _applyDesiredAudio();
      _setStatus(NavigationStatus.onRoute);
    } catch (error) {
      if (!_disposed) _setStatus(NavigationStatus.error);
      rethrow;
    } finally {
      _transitionInProgress = false;
    }
  }

  Future<void> _start() async {
    _setStatus(NavigationStatus.requestingPermission);
    final permission = await _permissionService.ensureNavigationPermission(
      requestDisclosure:
          requestBackgroundLocationDisclosure ?? _cancelMissingDisclosure,
    );
    if (!_permissionReady.isCompleted) {
      _permissionReady.complete(permission == LocationPermissionResult.granted);
    }
    if (_disposed) return;

    if (permission == LocationPermissionResult.denied) {
      _setStatus(NavigationStatus.permissionDenied);
      return;
    }
    if (permission == LocationPermissionResult.cancelled) {
      _setStatus(NavigationStatus.permissionCancelled);
      return;
    }
    if (permission == LocationPermissionResult.permanentlyDenied) {
      _setStatus(NavigationStatus.permissionPermanentlyDenied);
      return;
    }

    try {
      try {
        _canonicalPolyline = decodeEncodedPolyline(_route.encodedPolyline);
      } on FormatException {
        throw const NavigationException(
          NavigationErrorCode.routeRejected,
          'This ride route is invalid. Ask the leader to recreate the ride.',
        );
      }
      _setStatus(NavigationStatus.initializing);
      _firstLocation = Completer<NavigationLocation>();
      _locationSubscription = _navigationService.snappedLocations.listen(
        _handleLocation,
      );
      _serviceStatusSubscription = _navigationService.status.listen((status) {
        if (status == NavigationStatus.arrived) markArrived();
      });
      final gpsSource = _navigationService is NavigationGpsHealthSource
          ? _navigationService as NavigationGpsHealthSource
          : null;
      if (gpsSource != null) {
        try {
          _gpsHealthSubscription = gpsSource.gpsHealth.listen(_setGpsHealth);
        } catch (error) {
          _gpsHealthDiagnostic =
              'GPS health subscription failed: ${error.runtimeType}: $error';
        }
      }
      await _navigationService.initialize();
      _locationTrackingStarted = true;
      debugPrint('LOCATION_TRACKING_STARTED');
      _gpsHealthDiagnostic ??= gpsSource?.gpsHealthDiagnostic;
      if (_disposed) return;
      await _applyDesiredAudio();
      if (_disposed || _guidanceStopped) return;

      if (!(_firstLocation?.isCompleted ?? false)) {
        _setStatus(NavigationStatus.waitingForLocation);
      }
      await _firstLocation!.future;
      if (_disposed) return;

      _setStatus(NavigationStatus.routeLoading);
      await _navigationService.loadCanonicalRoute(_route);
      if (_disposed || _guidanceStopped) return;
      await _applyDesiredAudio();
      if (_disposed || _guidanceStopped) return;
      await _navigationService.startGuidance();
      if (_disposed || _guidanceStopped) {
        if (_guidanceStopped) {
          await _navigationService.stopGuidance();
        }
        return;
      }
      await _applyDesiredAudio();
      if (_guidanceStopped) {
        await _navigationService.stopGuidance();
        return;
      }
      _guidanceStarted = true;
      _setStatus(NavigationStatus.onRoute);
    } catch (_) {
      if (!_disposed) {
        _setStatus(NavigationStatus.error);
      }
      rethrow;
    }
  }

  void _handleLocation(NavigationLocation location) {
    if (_disposed || !location.isValid) {
      return;
    }

    final firstLocation = _firstLocation;
    if (firstLocation != null && !firstLocation.isCompleted) {
      firstLocation.complete(location);
    }
    _setGpsHealth(NavigationGpsHealth.available);

    final projection = projectOntoRoute(
      location: location,
      polyline: _canonicalPolyline,
    );
    _progressSamplesController.add(
      NavigationProgressSample(
        location: location,
        routeProgressM: projection.progressM,
        navigationState: _currentStatus,
        routeVersion: _route.version,
      ),
    );

    if (!_guidanceStarted || _transitionInProgress) {
      if (projection.distanceFromRouteM <= deviationThresholdM) {
        _lastGoodProjection = projection;
      }
      return;
    }

    if (_currentStatus == NavigationStatus.rejoining ||
        _currentStatus == NavigationStatus.offRoute) {
      _evaluateRejoin(projection);
      return;
    }

    if (projection.distanceFromRouteM > deviationThresholdM) {
      _deviationSamples++;
      if (_deviationSamples >= requiredDeviationSamples) {
        _deviationSamples = 0;
        unawaited(_beginRejoin(location));
      }
      return;
    }

    _deviationSamples = 0;
    _lastGoodProjection = projection;
  }

  Future<void> _beginRejoin(NavigationLocation location) async {
    if (_transitionInProgress || _disposed || _guidanceStopped) return;
    _transitionInProgress = true;
    _setStatus(NavigationStatus.offRoute);

    try {
      final lastGood =
          _lastGoodProjection ??
          projectOntoRoute(location: location, polyline: _canonicalPolyline);
      final rejoinPoint = chooseForwardRejoinPoint(
        lastGoodProjection: lastGood,
        currentLocation: location,
        canonicalPolyline: _canonicalPolyline,
      );
      await _navigationService.loadRejoinRoute(
        rejoinPoint: rejoinPoint,
        canonicalRoute: _route,
      );
      if (_disposed || _guidanceStopped) return;
      await _applyDesiredAudio();
      if (_disposed || _guidanceStopped) return;
      await _navigationService.startGuidance();
      if (_disposed || _guidanceStopped) {
        if (_guidanceStopped) {
          await _navigationService.stopGuidance();
        }
        return;
      }
      await _applyDesiredAudio();
      if (_guidanceStopped) {
        await _navigationService.stopGuidance();
        return;
      }
      if (!_disposed) {
        _setStatus(NavigationStatus.rejoining);
      }
    } catch (_) {
      if (!_disposed) {
        _setStatus(NavigationStatus.error);
      }
    } finally {
      _transitionInProgress = false;
    }
  }

  void _evaluateRejoin(RouteProjection projection) {
    final lastGoodProgressM = _lastGoodProjection?.progressM ?? 0;
    final forwardEnough = projection.progressM >= lastGoodProgressM;
    final onCanonicalRoute =
        projection.distanceFromRouteM <= deviationThresholdM;

    if (!onCanonicalRoute || !forwardEnough) {
      _rejoinSamples = 0;
      return;
    }

    _rejoinSamples++;
    if (_rejoinSamples >= requiredRejoinSamples) {
      _rejoinSamples = 0;
      unawaited(_resumeCanonicalRoute(projection));
    }
  }

  Future<void> _resumeCanonicalRoute(RouteProjection projection) async {
    if (_transitionInProgress || _disposed || _guidanceStopped) return;
    _transitionInProgress = true;
    try {
      _setStatus(NavigationStatus.routeLoading);
      await _navigationService.loadCanonicalRoute(_route);
      if (_disposed || _guidanceStopped) return;
      await _applyDesiredAudio();
      if (_disposed || _guidanceStopped) return;
      await _navigationService.startGuidance();
      if (_disposed || _guidanceStopped) {
        if (_guidanceStopped) {
          await _navigationService.stopGuidance();
        }
        return;
      }
      await _applyDesiredAudio();
      if (_guidanceStopped) {
        await _navigationService.stopGuidance();
        return;
      }
      _lastGoodProjection = projection;
      if (!_disposed) {
        _setStatus(NavigationStatus.onRoute);
      }
    } catch (_) {
      if (!_disposed) {
        _setStatus(NavigationStatus.error);
      }
    } finally {
      _transitionInProgress = false;
    }
  }

  void markArrived() {
    if (!_guidanceStopped) _setStatus(NavigationStatus.arrived);
  }

  /// Ends turn-by-turn guidance for this rider only; the ride and its alerts
  /// continue. Used by the Android Auto "End navigation" action, which must
  /// never end the group ride (see docs/superpowers/specs/2026-09-21-android-auto-ride-alerts-design.md).
  Future<void> stopGuidance() async {
    if (_disposed) return;
    _guidanceStopped = true;
    _guidanceStarted = false;
    _setStatus(NavigationStatus.guidanceStopped);
    await _navigationService.stopGuidance();
  }

  Future<void> _applyDesiredAudio() => _queueAudioUpdate(() async {
    if (_disposed) return;
    final audio = _navigationService is NavigationAudioController
        ? _navigationService as NavigationAudioController
        : null;
    if (audio != null) await audio.setAudioMuted(_desiredAudioMuted);
  });

  Future<void> setAudioMuted(bool muted) => _queueAudioUpdate(() async {
    if (_disposed) throw StateError('Navigation has already stopped.');
    final audio = _navigationService is NavigationAudioController
        ? _navigationService as NavigationAudioController
        : null;
    if (audio == null) {
      throw UnsupportedError('Navigation audio controls are unavailable.');
    }
    await audio.setAudioMuted(muted);
    _desiredAudioMuted = muted;
  });

  Future<void> _queueAudioUpdate(Future<void> Function() update) {
    final operation = _audioUpdateTail.then((_) => update());
    _audioUpdateTail = operation.catchError((Object _, StackTrace _) {});
    return operation;
  }

  void _setStatus(NavigationStatus status) {
    if (_disposed || _currentStatus == status) return;
    _currentStatus = status;
    _statusController.add(status);
  }

  void _setGpsHealth(NavigationGpsHealth health) {
    if (_disposed || _currentGpsHealth == health) return;
    _currentGpsHealth = health;
    _gpsHealthController.add(health);
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    if (!_permissionReady.isCompleted) _permissionReady.complete(false);
    if (_firstLocation != null && !_firstLocation!.isCompleted) {
      _firstLocation!.complete(
        const NavigationLocation(latitude: 0, longitude: 0),
      );
    }
    try {
      await _startOperation;
    } catch (_) {
      /* Startup already reports its error. */
    }
    await _locationSubscription?.cancel();
    await _gpsHealthSubscription?.cancel();
    await _serviceStatusSubscription?.cancel();
    if (_guidanceStarted) {
      await _navigationService.stopGuidance();
    }
    await _navigationService.dispose();
    if (_locationTrackingStarted) {
      _locationTrackingStarted = false;
      debugPrint('LOCATION_TRACKING_STOPPED');
    }
    await _progressSamplesController.close();
    await _gpsHealthController.close();
    await _statusController.close();
  }
}
