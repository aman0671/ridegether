import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../config/app_config.dart';
import '../../features/account/application/account_controller.dart';
import '../../features/account/application/sign_in_prompt_controller.dart';
import '../../features/account/data/account_repository.dart';
import '../../features/account/data/sign_in_prompt_store.dart';
import '../../features/android_auto/application/car_ride_coordinator.dart';
import '../../features/android_auto/application/car_direct_operation_controller.dart';
import '../../features/android_auto/application/car_phone_setup_gate.dart';
import '../../features/android_auto/application/car_prepared_operation_controller.dart';
import '../../features/android_auto/data/car_pending_operation_store.dart';
import '../../features/android_auto/data/car_recent_destination_store.dart';
import '../../features/android_auto/data/car_prepared_operation_store.dart';
import '../../features/android_auto/domain/car_runtime_contract.dart';
import '../../features/android_auto/infrastructure/android_car_runtime_channel.dart';
import '../../features/auth/auth_bootstrap.dart';
import '../../features/group_riding/data/rider_avatar_repository.dart';
import '../../features/group_riding/data/realtime_ride_channel.dart';
import '../../features/integrity/application/integrity_request_signer.dart';
import '../../features/integrity/data/integrity_token_provider.dart';
import '../../features/navigation/infrastructure/navigation_crash_diagnostics.dart';
import '../../features/navigation/application/current_location_provider.dart';
import '../../features/ride_alerts/infrastructure/android_ride_alert_platform.dart';
import '../../features/ride_alerts/application/ride_alert_runtime_controller.dart';
import '../../features/rides/application/ride_session_controller.dart';
import '../../features/rides/data/ride_api.dart';
import '../navigation/app_router.dart';

final class RuntimeBootstrapException implements Exception {
  const RuntimeBootstrapException(this.code, {required this.retryable});

  final String code;
  final bool retryable;
}

final class RideRecoveryIdentity {
  const RideRecoveryIdentity({required this.rideId, required this.memberId});

  final String rideId;
  final String memberId;
}

final class RideGetherRuntimeComponents {
  const RideGetherRuntimeComponents({
    required this.appRouter,
    required this.rideApi,
    required this.authBootstrap,
    required this.sessionController,
    required this.alertRuntimeController,
    required this.startupDiagnostic,
    this.accountController,
    this.pendingOperationStore,
    this.preparedOperationStore,
    this.preparedOperationController,
    this.recentDestinationStore,
  });

  final AppRouter appRouter;
  final RideApi rideApi;
  final AuthBootstrap authBootstrap;
  final RideSessionController sessionController;
  final RideAlertRuntimeController alertRuntimeController;
  final String? startupDiagnostic;
  final AccountController? accountController;
  final CarPendingOperationStore? pendingOperationStore;
  final CarPreparedOperationStore? preparedOperationStore;
  final CarPreparedOperationController? preparedOperationController;
  final CarRecentDestinationStore? recentDestinationStore;
}

final class RideGetherRuntimeDependencies {
  const RideGetherRuntimeDependencies({
    required this.initializeComponents,
    required this.readRecoveryIdentity,
    required this.clearTerminalRecoveryIdentity,
  });

  factory RideGetherRuntimeDependencies.production() {
    final alertPlatform = AndroidRideAlertPlatform();
    return RideGetherRuntimeDependencies(
      initializeComponents: () async {
        late final AppConfig config;
        try {
          config = AppConfig.fromEnvironment()..validate();
        } on Object {
          throw const RuntimeBootstrapException(
            'configuration_error',
            retryable: false,
          );
        }
        final previousNavigationExit = kDebugMode
            ? await NavigationCrashDiagnostics.readPreviousExit()
            : null;
        try {
          await Supabase.initialize(
            url: config.supabaseUrl,
            publishableKey: config.supabasePublishableKey,
          );
        } on Object {
          throw const RuntimeBootstrapException(
            'auth_restore_failed',
            retryable: true,
          );
        }

        final client = Supabase.instance.client;
        final sessionControllerHolder = <RideSessionController>[];
        final accountController = AccountController(
          repository: SupabaseAccountRepository(client),
          hasActiveRide: () =>
              sessionControllerHolder.single.state.status ==
              RideSessionStatus.activeRide,
        );
        final preferences = await SharedPreferences.getInstance();
        final signInPromptController = SignInPromptController(
          store: SharedPreferencesSignInPromptStore(preferences),
        );
        final authBootstrap = AuthBootstrap(
          SupabaseAuthClient(client),
          accountController: accountController,
        );
        final rideApi = RideApi(
          AuthenticatedRideApiClient(
            SupabaseRideApiClient(client, functionName: config.rideApiFunction),
            authBootstrap,
          ),
          integritySigner: Platform.isAndroid
              ? const IntegrityRequestSigner(AndroidIntegrityTokenProvider())
              : null,
          currentUserId: () => client.auth.currentUser?.id,
        );
        final sessionController = RideSessionController(rideApi);
        sessionControllerHolder.add(sessionController);
        final alertRuntimeController = RideAlertRuntimeController(
          sessionController: sessionController,
          rideApi: rideApi,
          platform: alertPlatform,
          channelFactory: ({required rideId, required memberId}) =>
              SupabaseRealtimeRideChannel.fromSupabase(
                client: client,
                rideId: rideId,
                memberId: memberId,
                publishPosition: (state) =>
                    rideApi.publishLocation(rideId, state),
              ),
        );
        final preparedOperationStore =
            SharedPreferencesCarPreparedOperationStore(preferences);
        final recentDestinationStore =
            SharedPreferencesCarRecentDestinationStore(preferences);
        final preparedOperationController = CarPreparedOperationController(
          rideApi: rideApi,
          sessionController: sessionController,
          store: preparedOperationStore,
          currentUserId: () => authBootstrap.currentUserId,
        );
        final appRouter = AppRouter(
          rideApi,
          sessionController: sessionController,
          supabaseClient: client,
          avatarRepository: RiderAvatarRepository(
            picker: ImagePickerRiderAvatarPicker(),
            storage: SupabaseRiderAvatarStorage(client),
            processor: const PackageRiderAvatarImageProcessor(),
            rideApi: rideApi,
            authenticatedUserId: () => client.auth.currentUser?.id,
          ),
          mapId: config.googleMapId.isEmpty ? null : config.googleMapId,
          accountController: accountController,
          signInPromptController: signInPromptController,
          preparedOperationController: preparedOperationController,
        );
        return RideGetherRuntimeComponents(
          appRouter: appRouter,
          rideApi: rideApi,
          authBootstrap: authBootstrap,
          sessionController: sessionController,
          alertRuntimeController: alertRuntimeController,
          startupDiagnostic: previousNavigationExit,
          accountController: accountController,
          pendingOperationStore: SharedPreferencesCarPendingOperationStore(
            preferences,
          ),
          preparedOperationStore: preparedOperationStore,
          preparedOperationController: preparedOperationController,
          recentDestinationStore: recentDestinationStore,
        );
      },
      readRecoveryIdentity: () async {
        if (!Platform.isAndroid) return null;
        final identity = await alertPlatform.recoveryIdentity();
        return identity == null
            ? null
            : RideRecoveryIdentity(
                rideId: identity.rideId,
                memberId: identity.memberId,
              );
      },
      clearTerminalRecoveryIdentity: () async {
        if (Platform.isAndroid) await alertPlatform.endRide();
      },
    );
  }

  final Future<RideGetherRuntimeComponents> Function() initializeComponents;
  final Future<RideRecoveryIdentity?> Function() readRecoveryIdentity;
  final Future<void> Function() clearTerminalRecoveryIdentity;
}

final class RideGetherRuntime {
  const RideGetherRuntime._({
    required this.appRouter,
    required this.rideApi,
    required this.authBootstrap,
    required this.sessionController,
    required this.alertRuntimeController,
    required this.authenticatedUserId,
    required this.startupDiagnostic,
    required this.carRideCoordinator,
    required this.preparedOperationController,
  });

  final AppRouter appRouter;
  final RideApi rideApi;
  final AuthBootstrap authBootstrap;
  final RideSessionController sessionController;
  final RideAlertRuntimeController alertRuntimeController;
  final String authenticatedUserId;
  final String? startupDiagnostic;
  final CarRideCoordinator carRideCoordinator;
  final CarPreparedOperationController preparedOperationController;
}

final class RideGetherRuntimeBootstrap implements CarRuntimeEndpoint {
  RideGetherRuntimeBootstrap(
    this._dependencies, {
    AndroidCarRuntimeChannel? channel,
  }) : _channel = channel {
    channel?.attach(this);
  }

  final RideGetherRuntimeDependencies _dependencies;
  final AndroidCarRuntimeChannel? _channel;
  final StreamController<CarRuntimeSnapshot> _snapshots =
      StreamController<CarRuntimeSnapshot>.broadcast(sync: true);

  RideGetherRuntimeComponents? _components;
  CarRideCoordinator? _coordinator;
  CarPreparedOperationController? _preparedOperationController;
  StreamSubscription<CarRuntimeSnapshot>? _coordinatorSubscription;
  Future<RideGetherRuntime>? _attempt;
  RideGetherRuntime? _runtime;
  RuntimeBootstrapException? _lastBootstrapError;
  CarRuntimeSnapshot _snapshot = const CarRuntimeSnapshot.initial();
  int _revision = 0;

  @override
  CarRuntimeSnapshot get snapshot => _snapshot;

  @override
  Stream<CarRuntimeSnapshot> get snapshots => _snapshots.stream;

  Future<RideGetherRuntime> start() {
    final runtime = _runtime;
    if (runtime != null) return Future.value(runtime);
    final lastError = _lastBootstrapError;
    if (lastError != null && !lastError.retryable) {
      return Future.error(lastError);
    }
    final existing = _attempt;
    if (existing != null) return existing;

    _lastBootstrapError = null;
    _publishBootstrapStatus(CarRuntimeStatus.restoring);
    final attempt = _startOnce();
    _attempt = attempt;
    unawaited(
      attempt.then<void>(
        (ready) {
          _runtime = ready;
          _lastBootstrapError = null;
        },
        onError: (Object error, StackTrace _) {
          if (identical(_attempt, attempt)) _attempt = null;
          final normalized = _normalizeBootstrapError(error);
          debugPrint(
            'RideGether bootstrap failed: ${normalized.code} '
            '(retryable: ${normalized.retryable})',
          );
          _lastBootstrapError = normalized;
          _publishBootstrapStatus(CarRuntimeStatus.error, error: normalized);
        },
      ),
    );
    return attempt;
  }

  Future<RideGetherRuntime> _startOnce() async {
    final components = _components ??=
        await _bootstrapStep<RideGetherRuntimeComponents>(
          'initialize_components',
          _dependencies.initializeComponents,
        );
    if (!identical(
      components.sessionController,
      components.appRouter.sessionController,
    )) {
      throw const RuntimeBootstrapException(
        'runtime_controller_mismatch',
        retryable: false,
      );
    }

    final authenticatedUserId = await _bootstrapStep(
      'authenticate',
      components.authBootstrap.ensureAuthenticatedUserId,
    );
    final preparedOperationController = _preparedOperationController ??=
        components.preparedOperationController ??
        CarPreparedOperationController(
          rideApi: components.rideApi,
          sessionController: components.sessionController,
          store:
              components.preparedOperationStore ??
              MemoryCarPreparedOperationStore(),
          currentUserId: () => components.authBootstrap.currentUserId,
        );
    components.appRouter.attachPreparedOperationController(
      preparedOperationController,
    );
    final coordinator = _coordinator ??= _createCoordinator(
      components,
      preparedOperationController,
    );

    // Recover operations first. A completed Create can supply the ride/member
    // identity needed by the later native ride validation phase.
    await _bootstrapStep('car_recovery', coordinator.initialize);
    await _bootstrapStep(
      'ride_recovery',
      () => _restoreNativeRideIdentity(components),
    );
    components.appRouter.attachAlertRuntimeController(
      components.alertRuntimeController,
    );
    await _bootstrapStep(
      'alert_runtime',
      components.alertRuntimeController.start,
    );

    _coordinatorSubscription ??= coordinator.snapshots.listen(
      _publishCoordinatorSnapshot,
    );
    _publishCoordinatorSnapshot(coordinator.snapshot);

    return RideGetherRuntime._(
      appRouter: components.appRouter,
      rideApi: components.rideApi,
      authBootstrap: components.authBootstrap,
      sessionController: components.sessionController,
      alertRuntimeController: components.alertRuntimeController,
      authenticatedUserId: authenticatedUserId,
      startupDiagnostic: components.startupDiagnostic,
      carRideCoordinator: coordinator,
      preparedOperationController: preparedOperationController,
    );
  }

  Future<T> _bootstrapStep<T>(String name, Future<T> Function() run) async {
    try {
      return await run();
    } on Object catch (error) {
      debugPrint(
        'RideGether bootstrap stage $name failed: ${error.runtimeType}',
      );
      rethrow;
    }
  }

  CarRideCoordinator _createCoordinator(
    RideGetherRuntimeComponents components,
    CarPreparedOperationController preparedOperationController,
  ) {
    final phoneSetupGate = CarPhoneSetupGate.permissionHandler();
    String? currentProfileDisplayName() {
      final account = components.accountController?.state;
      final userId = components.authBootstrap.currentUserId;
      if (userId == null || account?.currentUserId != userId) return null;
      return account?.displayName;
    }

    final directOperationController = CarDirectOperationController(
      rideApi: components.rideApi,
      sessionController: components.sessionController,
      preparedOperationController: preparedOperationController,
      currentLocationProvider: const CarCurrentLocationProvider(),
      phoneSetupGate: phoneSetupGate,
      recentDestinationStore:
          components.recentDestinationStore ??
          MemoryCarRecentDestinationStore(),
      currentUserId: () => components.authBootstrap.currentUserId,
      currentProfileDisplayName: currentProfileDisplayName,
    );
    final coordinator = CarRideCoordinator(
      rideApi: components.rideApi,
      sessionController: components.sessionController,
      authBootstrap: components.authBootstrap,
      pendingOperationStore:
          components.pendingOperationStore ?? MemoryCarPendingOperationStore(),
      phoneSetupGate: phoneSetupGate,
      preparedOperationController: preparedOperationController,
      directOperationController: directOperationController,
      currentProfileDisplayName: currentProfileDisplayName,
    );
    components.accountController?.addListener(
      coordinator.handleAuthStateChanged,
    );
    return coordinator;
  }

  Future<void> _restoreNativeRideIdentity(
    RideGetherRuntimeComponents components,
  ) async {
    try {
      final identity = await _dependencies.readRecoveryIdentity();
      if (identity == null) return;
      await components.sessionController.restoreActiveRide(
        identity.rideId,
        identity.memberId,
      );
      if (components.sessionController.state.status == RideSessionStatus.idle ||
          components.sessionController.state.status ==
              RideSessionStatus.error) {
        throw const RuntimeBootstrapException(
          'ride_recovery_failed',
          retryable: true,
        );
      }
      if (components.sessionController.state.status ==
          RideSessionStatus.ended) {
        await _dependencies.clearTerminalRecoveryIdentity();
      }
    } on RuntimeBootstrapException {
      rethrow;
    } on Object {
      throw const RuntimeBootstrapException(
        'ride_recovery_failed',
        retryable: true,
      );
    }
  }

  @override
  Future<CarRuntimeResponse> execute(CarRuntimeCommand command) async {
    if (command.type == CarRuntimeCommandType.retryBootstrap) {
      final lastError = _lastBootstrapError;
      if (lastError != null && !lastError.retryable) {
        return CarRuntimeResponse.failure(
          operationId: command.operationId,
          errorCode: lastError.code,
          retryable: false,
        );
      }
      try {
        await start();
        return CarRuntimeResponse.success(operationId: command.operationId);
      } on RuntimeBootstrapException catch (error) {
        return CarRuntimeResponse.failure(
          operationId: command.operationId,
          errorCode: error.code,
          retryable: error.retryable,
        );
      } on Object {
        return CarRuntimeResponse.failure(
          operationId: command.operationId,
          errorCode: 'runtime_unavailable',
          retryable: true,
        );
      }
    }
    final coordinator = _runtime?.carRideCoordinator;
    if (coordinator == null) {
      final lastError = _lastBootstrapError;
      return CarRuntimeResponse.failure(
        operationId: command.operationId,
        errorCode: lastError?.code ?? 'runtime_unavailable',
        retryable: lastError?.retryable ?? true,
      );
    }
    return coordinator.execute(command);
  }

  RuntimeBootstrapException _normalizeBootstrapError(Object error) =>
      error is RuntimeBootstrapException
      ? error
      : const RuntimeBootstrapException('runtime_unavailable', retryable: true);

  void _publishBootstrapStatus(
    CarRuntimeStatus status, {
    RuntimeBootstrapException? error,
  }) {
    _snapshot = CarRuntimeSnapshot(
      revision: ++_revision,
      runtimeStatus: status,
      authStatus: status == CarRuntimeStatus.error
          ? CarAuthStatus.error
          : CarAuthStatus.restoring,
      rideStatus: CarRideStatus.none,
      ride: null,
      operation: null,
      phoneSetup: const CarPhoneSetupState.ready(),
      availableActions:
          status == CarRuntimeStatus.error && (error?.retryable ?? false)
          ? const ['retryBootstrap']
          : const [],
    );
    _snapshots.add(_snapshot);
  }

  void _publishCoordinatorSnapshot(CarRuntimeSnapshot source) {
    _snapshot = CarRuntimeSnapshot(
      revision: ++_revision,
      runtimeStatus: CarRuntimeStatus.ready,
      authStatus: source.authStatus,
      rideStatus: source.rideStatus,
      ride: source.ride,
      operation: source.operation,
      preparedOperation: source.preparedOperation,
      hasProfileDisplayName: source.hasProfileDisplayName,
      phoneSetup: source.phoneSetup,
      availableActions: source.availableActions,
    );
    _snapshots.add(_snapshot);
  }

  void dispose() {
    unawaited(_coordinatorSubscription?.cancel());
    _coordinator?.dispose();
    unawaited(_components?.alertRuntimeController.dispose());
    unawaited(_channel?.detach());
    unawaited(_snapshots.close());
  }
}
