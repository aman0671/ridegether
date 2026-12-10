import 'package:ridegether_v2/features/navigation/domain/navigation_location.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_status.dart';
import 'package:ridegether_v2/features/rides/domain/canonical_route.dart';

abstract interface class NavigationService {
  Stream<NavigationLocation> get snappedLocations;
  Stream<NavigationStatus> get status;

  Future<void> initialize();
  Future<void> loadCanonicalRoute(CanonicalRoute route);
  Future<void> startGuidance();
  Future<void> stopGuidance();

  Future<void> loadRejoinRoute({
    required RoutePoint rejoinPoint,
    required CanonicalRoute canonicalRoute,
  });

  Future<void> dispose();
}

abstract interface class NavigationAudioController {
  Future<void> setAudioMuted(bool muted);
}

class NavigationWaypointArrival {
  const NavigationWaypointArrival({
    required this.routeVersion,
    required this.stopIndex,
  });

  final int routeVersion;
  final int stopIndex;
}

abstract interface class NavigationWaypointProgressSource {
  Stream<NavigationWaypointArrival> get waypointArrivals;
  Future<void> continueToNextWaypoint();
}

enum NavigationErrorCode {
  termsNotAccepted,
  locationUnavailable,
  routeRejected,
  initializationFailed,
}

class NavigationDiagnostics {
  const NavigationDiagnostics({
    required this.stage,
    required this.sdkStatus,
    required this.exceptionType,
    required this.exceptionMessage,
    required this.packageName,
    required this.fineLocationGranted,
    required this.coarseLocationGranted,
    required this.backgroundLocationGranted,
    required this.termsCheckCompleted,
    required this.termsAcceptedBeforePrompt,
    required this.termsDialogCompleted,
    required this.termsDialogResult,
    required this.termsAcceptedAfterPrompt,
    required this.sessionInitializationCompleted,
    this.runtimeDiagnosticsError,
  });

  final String stage;
  final String sdkStatus;
  final String exceptionType;
  final String exceptionMessage;
  final String packageName;
  final bool? fineLocationGranted;
  final bool? coarseLocationGranted;
  final bool? backgroundLocationGranted;
  final bool termsCheckCompleted;
  final bool? termsAcceptedBeforePrompt;
  final bool termsDialogCompleted;
  final bool? termsDialogResult;
  final bool? termsAcceptedAfterPrompt;
  final bool sessionInitializationCompleted;
  final String? runtimeDiagnosticsError;

  String get displayText => <String>[
    'SDK status: $sdkStatus',
    'Failure stage: $stage',
    'Exception type: $exceptionType',
    'Exception/message: $exceptionMessage',
    'Package detected: $packageName',
    'Fine location granted: ${_value(fineLocationGranted)}',
    'Coarse location granted: ${_value(coarseLocationGranted)}',
    'Background location granted: ${_value(backgroundLocationGranted)}',
    'Terms check completed: $termsCheckCompleted',
    'Terms accepted before prompt: ${_value(termsAcceptedBeforePrompt)}',
    'Terms dialog completed: $termsDialogCompleted',
    'Terms dialog result: ${_value(termsDialogResult)}',
    'Terms accepted after prompt: ${_value(termsAcceptedAfterPrompt)}',
    'Session initialization completed: $sessionInitializationCompleted',
    if (runtimeDiagnosticsError != null)
      'Runtime diagnostics error: $runtimeDiagnosticsError',
  ].join('\n');

  static String _value(bool? value) => value?.toString() ?? 'not available';
}

class NavigationException implements Exception {
  const NavigationException(this.code, this.userMessage, {this.diagnostics});

  final NavigationErrorCode code;
  final String userMessage;
  final NavigationDiagnostics? diagnostics;

  @override
  String toString() => userMessage;
}
