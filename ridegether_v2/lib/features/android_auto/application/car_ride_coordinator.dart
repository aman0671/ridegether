import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../../../core/api/api_failure.dart';
import '../../auth/auth_bootstrap.dart';
import '../../navigation/application/route_geometry.dart';
import '../../rides/application/ride_session_controller.dart';
import '../../rides/data/ride_api.dart';
import '../../rides/domain/route_candidate.dart';
import '../../rides/domain/ride_route_progress.dart';
import '../data/car_pending_operation_store.dart';
import '../domain/car_prepared_operation.dart';
import '../domain/car_runtime_contract.dart';
import 'car_direct_operation_controller.dart';
import 'car_phone_setup_gate.dart';
import 'car_prepared_operation_controller.dart';

abstract interface class CarRuntimeEndpoint {
  CarRuntimeSnapshot get snapshot;
  Stream<CarRuntimeSnapshot> get snapshots;
  Future<CarRuntimeResponse> execute(CarRuntimeCommand command);
}

final class CarRideCoordinator implements CarRuntimeEndpoint {
  CarRideCoordinator({
    required this.rideApi,
    required this.sessionController,
    required this.authBootstrap,
    required this.pendingOperationStore,
    this.phoneSetupGate,
    this.preparedOperationController,
    this.directOperationController,
    this.currentProfileDisplayName,
  }) {
    sessionController.addListener(_handleSessionStateChanged);
    preparedOperationController?.addListener(_handleSessionStateChanged);
  }

  final RideApi rideApi;
  @visibleForTesting
  final RideSessionController sessionController;
  final AuthBootstrap authBootstrap;
  final CarPendingOperationStore pendingOperationStore;
  final CarPhoneSetupReadinessGate? phoneSetupGate;
  final CarPreparedOperationController? preparedOperationController;
  final CarDirectOperationEndpoint? directOperationController;
  final String? Function()? currentProfileDisplayName;
  final StreamController<CarRuntimeSnapshot> _snapshotController =
      StreamController<CarRuntimeSnapshot>.broadcast(sync: true);
  final Map<String, _KnownOperation> _knownOperations = {};

  CarRuntimeSnapshot _snapshot = const CarRuntimeSnapshot.initial();
  CarOperationState? _lastOperation;
  CarPhoneSetupState _phoneSetup = const CarPhoneSetupState.ready();
  Future<void> _mutationTail = Future.value();
  Future<void>? _initialization;
  String? _authUserId;
  int _authGeneration = 0;
  int _revision = 0;
  bool _disposed = false;

  @override
  CarRuntimeSnapshot get snapshot => _snapshot;

  @override
  Stream<CarRuntimeSnapshot> get snapshots => _snapshotController.stream;

  Future<void> initialize() => _initialization ??= _initialize();

  Future<void> _initialize() async {
    _authUserId = authBootstrap.currentUserId;
    _publish(runtimeStatus: CarRuntimeStatus.restoring);
    await preparedOperationController?.restore();
    final pending = await pendingOperationStore.readAll();
    for (final operation in pending) {
      await _recover(operation);
    }
    _publish(runtimeStatus: CarRuntimeStatus.ready);
  }

  Future<CarPreparedExecutionResult> confirmPreparedOperation({
    required String handoffId,
    required int draftRevision,
    required String operationId,
  }) {
    final controller = preparedOperationController;
    if (controller == null) {
      return Future.value(CarPreparedExecutionResult.invalidated);
    }
    return controller.confirmPreparedOperation(
      handoffId: handoffId,
      draftRevision: draftRevision,
      operationId: operationId,
    );
  }

  Future<void> cancelPreparedOperation({
    required String handoffId,
    required int draftRevision,
  }) =>
      preparedOperationController?.cancelHandoff(handoffId, draftRevision) ??
      Future<void>.value();

  Future<CarPreparedExecutionResult> resolvePreparedOperation() =>
      preparedOperationController?.resolveOperation() ??
      Future.value(CarPreparedExecutionResult.invalidated);

  Future<CarPreparedExecutionResult> startPreparedRide(String operationId) =>
      preparedOperationController?.startRide(operationId: operationId) ??
      Future.value(CarPreparedExecutionResult.invalidated);

  @override
  Future<CarRuntimeResponse> execute(CarRuntimeCommand command) {
    final requestHash = _requestHash(command);
    final known = _knownOperations[command.operationId];
    if (known != null) {
      if (known.requestHash != requestHash) {
        return Future.value(
          CarRuntimeResponse.failure(
            operationId: command.operationId,
            errorCode: 'operation_id_conflict',
            retryable: false,
          ),
        );
      }
      final result = known.result;
      if (result != null) return result;
    }

    final completer = Completer<CarRuntimeResponse>();
    final operation = known ?? _KnownOperation(requestHash);
    operation.result = completer.future;
    _knownOperations[command.operationId] = operation;
    final generation = _authGeneration;
    final userId = _authUserId;
    final isRetry = known != null;
    final work = _mutationTail.then((_) async {
      final response = await _executeMutation(
        command,
        requestHash,
        generation,
        userId,
        isRetry,
      );
      if (!completer.isCompleted) completer.complete(response);
      if ((response.retryable || command.type == CarRuntimeCommandType.getJoinQr) &&
          identical(operation.result, completer.future)) {
        operation.result = null;
      }
    });
    _mutationTail = work.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {
        if (!completer.isCompleted) {
          completer.complete(
            CarRuntimeResponse.failure(
              operationId: command.operationId,
              errorCode: 'operation_failed',
              retryable: true,
            ),
          );
        }
        if (identical(operation.result, completer.future)) {
          operation.result = null;
        }
      },
    );
    return completer.future;
  }

  Future<CarRuntimeResponse> _executeMutation(
    CarRuntimeCommand command,
    String requestHash,
    int generation,
    String? userId,
    bool isRetry,
  ) async {
    if (!_authMatches(generation, userId)) {
      return _failure(command, 'auth_changed', retryable: true);
    }
    if (_isCarInputCommand(command.type)) {
      final controller = directOperationController;
      if (controller == null) {
        return _failure(command, 'runtime_unavailable', retryable: true);
      }
      final response = await controller.execute(command);
      if (!_authMatches(generation, userId)) {
        return _failure(command, 'auth_changed', retryable: true);
      }
      return response;
    }
    if (_isPreparedCommand(command.type) &&
        (command.type != CarRuntimeCommandType.startRide ||
            preparedOperationController != null)) {
      return _executePreparedCommand(command);
    }
    if (!isRetry &&
        !_isActionAvailable(command.type) &&
        !_isLegacyActionAvailable(command.type)) {
      return _failure(command, 'action_not_available', retryable: false);
    }
    final readiness = await _readinessFor(command);
    if (!_authMatches(generation, userId)) {
      return _failure(command, 'auth_changed', retryable: true);
    }
    if (!readiness.allowed) {
      _phoneSetup = CarPhoneSetupState(
        required: true,
        reasons: readiness.reasons,
      );
      return _failure(command, 'phone_setup_required', retryable: true);
    }
    _phoneSetup = const CarPhoneSetupState.ready();
    final pending = CarPendingOperation(
      operationId: command.operationId,
      type: command.type.name,
      requestHash: requestHash,
    );
    await pendingOperationStore.upsert(pending);
    if (!_authMatches(generation, userId)) {
      await pendingOperationStore.remove(command.operationId);
      return _failure(command, 'auth_changed', retryable: true);
    }
    _lastOperation = CarOperationState(
      operationId: command.operationId,
      type: command.type.name,
      status: CarOperationStatus.pending,
      errorCode: null,
      retryable: false,
    );
    _publish();

    try {
      if (!_authMatches(generation, userId)) {
        return _failure(command, 'auth_changed', retryable: true);
      }
      await _dispatch(command);
      if (!_authMatches(generation, userId)) {
        return _failure(command, 'auth_changed', retryable: true);
      }
      if (sessionController.state.status == RideSessionStatus.error) {
        return _failure(command, 'operation_failed', retryable: true);
      }
      if (sessionController.state.status == RideSessionStatus.waitingRoom &&
          phoneSetupGate != null) {
        final startReadiness = await phoneSetupGate!.readinessFor(
          CarPhoneSetupOperation.startRide,
        );
        if (!_authMatches(generation, userId)) {
          return _failure(command, 'auth_changed', retryable: true);
        }
        _phoneSetup = startReadiness.allowed
            ? const CarPhoneSetupState.ready()
            : CarPhoneSetupState(
                required: true,
                reasons: startReadiness.reasons,
              );
      }

      final state = sessionController.state;
      final completed = CarPendingOperation(
        operationId: command.operationId,
        type: command.type.name,
        requestHash: requestHash,
        rideId: state.ride?.id,
        memberId: state.myMemberId,
      );
      await pendingOperationStore.upsert(completed);
      if (!_authMatches(generation, userId)) {
        return _failure(command, 'auth_changed', retryable: true);
      }
      _lastOperation = CarOperationState(
        operationId: command.operationId,
        type: command.type.name,
        status: CarOperationStatus.succeeded,
        errorCode: null,
        retryable: false,
      );
      _publish();
      await pendingOperationStore.remove(command.operationId);
      return CarRuntimeResponse.success(operationId: command.operationId);
    } on FormatException {
      return _failure(command, 'invalid_payload', retryable: false);
    } on ApiFailure catch (error) {
      return _failure(
        command,
        error.code ?? 'operation_failed',
        retryable: true,
      );
    } on Object {
      return _failure(command, 'operation_failed', retryable: true);
    }
  }

  Future<CarRuntimeResponse> _executePreparedCommand(
    CarRuntimeCommand command,
  ) async {
    final controller = preparedOperationController;
    if (controller == null) {
      return _failure(command, 'operation_not_found', retryable: false);
    }
    CarPreparedExecutionResult? result;
    switch (command.type) {
      case CarRuntimeCommandType.confirmPreparedOperation:
        result = await confirmPreparedOperation(
          handoffId: _string(command.payload, 'handoffId'),
          draftRevision: _int(command.payload, 'draftRevision'),
          operationId: command.operationId,
        );
      case CarRuntimeCommandType.cancelPreparedOperation:
        await cancelPreparedOperation(
          handoffId: _string(command.payload, 'handoffId'),
          draftRevision: _int(command.payload, 'draftRevision'),
        );
      case CarRuntimeCommandType.resolveOperation:
        result = await controller.resolveOperation(
          handoffId: command.payload['handoffId'] as String?,
          draftRevision: command.payload['draftRevision'] as int?,
        );
      case CarRuntimeCommandType.startRide:
        final rideId = _string(command.payload, 'rideId');
        if (sessionController.state.ride?.id != rideId) {
          return _failure(command, 'ride_not_found', retryable: false);
        }
        final readiness = await _readinessFor(command);
        if (!readiness.allowed) {
          _phoneSetup = CarPhoneSetupState(
            required: true,
            reasons: readiness.reasons,
          );
          _publish();
          return _failure(command, 'phone_setup_required', retryable: true);
        }
        result = await startPreparedRide(command.operationId);
      case CarRuntimeCommandType.retryBootstrap:
        return CarRuntimeResponse.success(operationId: command.operationId);
      case CarRuntimeCommandType.createRide ||
          CarRuntimeCommandType.joinRide ||
          CarRuntimeCommandType.selectRoute:
        return _failure(command, 'unsupported_command', retryable: false);
      default:
        return _failure(command, 'unsupported_command', retryable: false);
    }
    if (result == null ||
        result == CarPreparedExecutionResult.waitingRoom ||
        result == CarPreparedExecutionResult.activeRide) {
      return CarRuntimeResponse.success(operationId: command.operationId);
    }
    return _failure(
      command,
      result.name,
      retryable: result == CarPreparedExecutionResult.retryableFailure,
    );
  }

  Future<void> _dispatch(CarRuntimeCommand command) async {
    final payload = command.payload;
    switch (command.type) {
      case CarRuntimeCommandType.retryBootstrap:
        return;
      case CarRuntimeCommandType.createRide:
        await sessionController.createRide(
          operationId: command.operationId,
          displayName: _string(payload, 'displayName'),
          name: _optionalString(payload, 'name'),
          originPlaceId: _string(payload, 'originPlaceId'),
          originName: _string(payload, 'originName'),
          originLat: _double(payload, 'originLat'),
          originLng: _double(payload, 'originLng'),
          destinationPlaceId: _string(payload, 'destinationPlaceId'),
          destinationName: _string(payload, 'destinationName'),
          destinationLat: _double(payload, 'destinationLat'),
          destinationLng: _double(payload, 'destinationLng'),
          travelMode: _optionalString(payload, 'travelMode') ?? 'TWO_WHEELER',
          behindThresholdM: _optionalInt(payload, 'behindThresholdM') ?? 800,
        );
        return;
      case CarRuntimeCommandType.joinRide:
        await sessionController.join(
          _string(payload, 'code'),
          _string(payload, 'displayName'),
          operationId: command.operationId,
        );
        return;
      case CarRuntimeCommandType.selectRoute:
        await sessionController.selectRoute(
          RouteCandidate.fromJson(Map<String, dynamic>.from(payload)),
        );
        return;
      case CarRuntimeCommandType.startRide:
        await sessionController.startRide(operationId: command.operationId);
        return;
      case CarRuntimeCommandType.updateRouteProgress:
        final state = sessionController.state;
        final route = state.activeRoute;
        final progress = state.routeProgress;
        final routeVersion = _int(payload, 'routeVersion');
        final stopIndex = _int(payload, 'stopIndex');
        final action = _string(payload, 'action');
        if (route == null ||
            progress == null ||
            route.version != routeVersion ||
            progress.routeVersion != routeVersion ||
            progress.nextStopIndex != stopIndex ||
            stopIndex >= route.waypoints.length) {
          throw const ApiFailure(
            'The group stop changed. Refresh the ride before continuing.',
            code: 'route_version_mismatch',
          );
        }
        if (action == 'resume' &&
            progress.status != RideRouteProgressStatus.waiting) {
          throw const ApiFailure(
            'The group is not waiting at this stop.',
            code: 'stop_not_waiting',
          );
        }
        await sessionController.updateRouteProgress(
          action: switch (action) {
            'resume' => RideRouteProgressAction.resume,
            'skip' => RideRouteProgressAction.skip,
            _ => throw const FormatException('Invalid route progress action'),
          },
          stopIndex: _int(payload, 'stopIndex'),
          operationId: command.operationId,
        );
        return;
      case CarRuntimeCommandType.confirmPreparedOperation ||
          CarRuntimeCommandType.cancelPreparedOperation ||
          CarRuntimeCommandType.resolveOperation:
        throw StateError('Prepared commands use the prepared controller');
      default:
        throw StateError('Car input commands use the direct controller');
    }
  }

  Future<CarPhoneSetupReadiness> _readinessFor(
    CarRuntimeCommand command,
  ) async {
    final gate = phoneSetupGate;
    if (gate == null ||
        command.type == CarRuntimeCommandType.retryBootstrap ||
        command.type == CarRuntimeCommandType.selectRoute ||
        command.type == CarRuntimeCommandType.updateRouteProgress ||
        command.type == CarRuntimeCommandType.confirmPreparedOperation ||
        command.type == CarRuntimeCommandType.cancelPreparedOperation ||
        command.type == CarRuntimeCommandType.resolveOperation) {
      return const CarPhoneSetupReadiness.allowed();
    }
    final operation = switch (command.type) {
      CarRuntimeCommandType.createRide => CarPhoneSetupOperation.createRide,
      CarRuntimeCommandType.joinRide => CarPhoneSetupOperation.joinRide,
      CarRuntimeCommandType.startRide => CarPhoneSetupOperation.startRide,
      _ => throw StateError('Unsupported setup operation'),
    };
    return gate.readinessFor(
      operation,
      usesCurrentLocation: command.payload['usesCurrentLocation'] == true,
    );
  }

  Future<void> _recover(CarPendingOperation pending) async {
    _lastOperation = CarOperationState(
      operationId: pending.operationId,
      type: pending.type,
      status: CarOperationStatus.pending,
      errorCode: null,
      retryable: false,
    );
    _publish();
    try {
      String? rideId = pending.rideId;
      String? memberId = pending.memberId;
      if (pending.type == CarRuntimeCommandType.createRide.name) {
        final recovered = await rideApi.recoverCreateOperation(
          pending.operationId,
        );
        if (recovered.status != CreateOperationStatus.succeeded) {
          throw const ApiFailure(
            'Create operation is not complete.',
            code: 'operation_not_found',
          );
        }
        rideId = recovered.rideId;
        memberId = recovered.memberId;
      }
      if (rideId == null || memberId == null) {
        throw const ApiFailure(
          'Create operation could not be recovered.',
          code: 'operation_not_found',
        );
      }

      await sessionController.restoreActiveRide(rideId, memberId);
      if (sessionController.state.status == RideSessionStatus.idle ||
          sessionController.state.status == RideSessionStatus.error) {
        throw const ApiFailure(
          'Ride recovery is temporarily unavailable.',
          code: 'recovery_failed',
        );
      }
      _lastOperation = CarOperationState(
        operationId: pending.operationId,
        type: pending.type,
        status: CarOperationStatus.succeeded,
        errorCode: null,
        retryable: false,
      );
      _publish();
      await pendingOperationStore.remove(pending.operationId);
    } on Object {
      _lastOperation = CarOperationState(
        operationId: pending.operationId,
        type: pending.type,
        status: CarOperationStatus.failed,
        errorCode: 'recovery_failed',
        retryable: true,
      );
      _publish();
    }
  }

  CarRuntimeResponse _failure(
    CarRuntimeCommand command,
    String errorCode, {
    required bool retryable,
  }) {
    if (errorCode == 'auth_changed') {
      return CarRuntimeResponse.failure(
        operationId: command.operationId,
        errorCode: errorCode,
        retryable: retryable,
      );
    }
    _lastOperation = CarOperationState(
      operationId: command.operationId,
      type: command.type.name,
      status: CarOperationStatus.failed,
      errorCode: errorCode,
      retryable: retryable,
    );
    _publish();
    return CarRuntimeResponse.failure(
      operationId: command.operationId,
      errorCode: errorCode,
      retryable: retryable,
    );
  }

  void handleAuthStateChanged() {
    final nextUserId = authBootstrap.currentUserId;
    if (nextUserId == _authUserId) {
      _publish();
      return;
    }
    _authUserId = nextUserId;
    _authGeneration++;
    _knownOperations.clear();
    directOperationController?.handleAuthStateChanged();
    sessionController.resetForAuthChange();
    _mutationTail = _mutationTail.then((_) => _clearPendingOperations());
    _lastOperation = null;
    unawaited(
      preparedOperationController?.handleAuthContext(
            userId: nextUserId,
            restorationComplete: true,
          ) ??
          Future<void>.value(),
    );
    _publish();
  }

  Future<void> _clearPendingOperations() async {
    for (final operation in await pendingOperationStore.readAll()) {
      await pendingOperationStore.remove(operation.operationId);
    }
  }

  void _handleSessionStateChanged() => _publish();

  void _publish({CarRuntimeStatus? runtimeStatus}) {
    if (_disposed) return;
    final state = sessionController.state;
    final ride = state.ride;
    final member = state.members
        .where((candidate) => candidate.id == state.myMemberId)
        .firstOrNull;
    final nextRuntimeStatus = runtimeStatus ?? _snapshot.runtimeStatus;
    final rideStatus = switch (state.status) {
      RideSessionStatus.waitingRoom => CarRideStatus.waiting,
      RideSessionStatus.activeRide => CarRideStatus.active,
      RideSessionStatus.ended => CarRideStatus.ended,
      RideSessionStatus.error => CarRideStatus.error,
      _ => CarRideStatus.none,
    };
    _snapshot = CarRuntimeSnapshot(
      revision: ++_revision,
      runtimeStatus: nextRuntimeStatus,
      authStatus: authBootstrap.currentUserId == null
          ? CarAuthStatus.restoring
          : authBootstrap.currentUserIsAnonymous
          ? CarAuthStatus.anonymous
          : CarAuthStatus.linked,
      rideStatus: rideStatus,
      ride: ride == null
          ? null
          : CarRideState(
              rideId: ride.id,
              joinCode: ride.code,
              memberId: state.myMemberId ?? '',
              role: member?.role ?? '',
              rideStatus: ride.status,
              originName: ride.originName,
              destinationName: ride.destinationName,
              activeRouteAvailable: state.activeRoute != null,
              routePoints: state.status == RideSessionStatus.activeRide
                  ? _nativeRoutePoints(state.activeRoute?.encodedPolyline)
                  : const [],
              waypointNames:
                  state.activeRoute?.waypoints
                      .map((waypoint) => waypoint.name)
                      .toList(growable: false) ??
                  const [],
              routeVersion: state.routeProgress?.routeVersion,
              nextStopIndex: state.routeProgress?.nextStopIndex,
              routeProgressStatus: state.routeProgress?.status.name,
              currentMemberArrived:
                  state.routeProgress?.arrivedMemberIds.contains(
                    state.myMemberId,
                  ) ??
                  false,
              arrivedMemberCount:
                  state.routeProgress?.arrivedMemberIds.length ?? 0,
              memberCount: state.members.length,
              waypointPlans:
                  state.activeRoute?.waypoints.map((stop) {
                    final summary = <String>[];
                    if (stop.category.name != 'other') {
                      summary.add(stop.categoryLabel);
                    }
                    if (stop.dwellS > 0) {
                      summary.add('Wait ${(stop.dwellS / 60).ceil()} min');
                    }
                    if (stop.etaS != null) {
                      summary.add(
                        'ETA +${(stop.etaS! / 60).ceil()} min after departure',
                      );
                    }
                    if (stop.notes.isNotEmpty) summary.add(stop.notes);
                    return summary.join(' - ');
                  }).toList() ??
                  const [],
              currentDwellS:
                  state.activeRoute != null &&
                      state.routeProgress != null &&
                      state.routeProgress!.nextStopIndex <
                          state.activeRoute!.waypoints.length
                  ? state
                        .activeRoute!
                        .waypoints[state.routeProgress!.nextStopIndex]
                        .dwellS
                  : 0,
              minimumDepartureAt: state.routeProgress?.minimumDepartureAt
                  ?.toUtc()
                  .toIso8601String(),
              waypointMetadata:
                  state.activeRoute?.waypoints
                      .map(
                        (stop) => <String, Object?>{
                          'category': stop.category.name,
                          'dwellS': stop.dwellS,
                          'notes': stop.notes,
                          if (stop.etaS != null) 'etaS': stop.etaS,
                        },
                      )
                      .toList() ??
                  const [],
            ),
      operation: _lastOperation,
      preparedOperation: _preparedProjection(),
      hasProfileDisplayName:
          validCarProfileDisplayName(currentProfileDisplayName?.call()) != null,
      phoneSetup: _phoneSetup,
      availableActions: _availableActions(nextRuntimeStatus),
    );
    _snapshotController.add(_snapshot);
  }

  List<String> _availableActions(CarRuntimeStatus runtimeStatus) {
    if (runtimeStatus != CarRuntimeStatus.ready ||
        authBootstrap.currentUserId == null) {
      return const [];
    }
    final state = sessionController.state;
    final member = state.members
        .where((candidate) => candidate.id == state.myMemberId)
        .firstOrNull;
    final isLeader = member?.isLeader ?? false;
    final prepared = preparedOperationController?.record;
    final handoff = prepared?.handoff;
    final execution = prepared?.execution;
    if (execution?.status == CarExecutionStatus.retryableFailure) {
      return const ['resolveOperation'];
    }
    if (handoff?.state == CarHandoffState.carReady) {
      return const ['confirmPreparedOperation', 'cancelPreparedOperation'];
    }
    final List<String> actions = switch (state.status) {
      RideSessionStatus.idle || RideSessionStatus.ended => const [],
      RideSessionStatus.waitingRoom when isLeader => [
        'selectRoute',
        if (state.activeRoute != null) 'startRide',
      ],
      RideSessionStatus.activeRide
          when isLeader &&
              state.activeRoute != null &&
              state.routeProgress != null &&
              state.routeProgress!.nextStopIndex <
                  state.activeRoute!.waypoints.length =>
        ['updateRouteProgress'],
      _ => const [],
    };
    return actions
        .where((action) => action != 'startRide' || !_phoneSetup.required)
        .toList(growable: false);
  }

  bool _isActionAvailable(CarRuntimeCommandType type) =>
      _availableActions(_snapshot.runtimeStatus).contains(type.name);

  bool _isLegacyActionAvailable(CarRuntimeCommandType type) {
    final state = sessionController.state;
    final member = state.members
        .where((candidate) => candidate.id == state.myMemberId)
        .firstOrNull;
    return switch (type) {
      CarRuntimeCommandType.createRide || CarRuntimeCommandType.joinRide =>
        state.status == RideSessionStatus.idle ||
            state.status == RideSessionStatus.ended,
      CarRuntimeCommandType.selectRoute =>
        state.status == RideSessionStatus.waitingRoom &&
            (member?.isLeader ?? false),
      CarRuntimeCommandType.startRide =>
        preparedOperationController == null &&
            state.status == RideSessionStatus.waitingRoom &&
            (member?.isLeader ?? false) &&
            state.activeRoute != null,
      _ => false,
    };
  }

  CarPreparedOperationState? _preparedProjection() {
    final value = preparedOperationController?.record;
    final draft = value?.draft;
    final handoff = value?.handoff;
    final execution = value?.execution;
    if (handoff == null && execution == null) return null;
    final summary = draft?.summary;
    return CarPreparedOperationState(
      handoffId: handoff?.handoffId,
      draftRevision: handoff?.draftRevision ?? draft?.revision,
      kind: draft?.kind.name ?? execution!.operationType.name,
      state: handoff?.state.name ?? execution!.status.name,
      expiresAt: handoff?.expiresAt.toUtc().toIso8601String(),
      title: summary?.title ?? 'Ride operation',
      primaryText: summary?.primaryText ?? 'Restoring ride state',
      secondaryText: summary?.secondaryText,
      rideStatus: summary?.rideStatus,
      executionOperationId: execution?.operationId,
      executionType: execution?.operationType.name,
      executionStatus: execution?.status.name,
      errorCode: execution?.errorCode,
      retryable: execution?.retryable ?? false,
    );
  }

  bool _authMatches(int generation, String? userId) =>
      generation == _authGeneration &&
      userId != null &&
      userId == _authUserId &&
      userId == authBootstrap.currentUserId;

  void dispose() {
    _disposed = true;
    sessionController.removeListener(_handleSessionStateChanged);
    preparedOperationController?.removeListener(_handleSessionStateChanged);
    unawaited(_snapshotController.close());
  }
}

List<List<double>> _nativeRoutePoints(String? encodedPolyline) {
  if (encodedPolyline == null || encodedPolyline.isEmpty) return const [];
  try {
    final points = decodeEncodedPolyline(encodedPolyline);
    const maximumPoints = 512;
    final stride = (points.length / maximumPoints).ceil().clamp(
      1,
      points.length,
    );
    final result = <List<double>>[
      for (var index = 0; index < points.length; index += stride)
        [points[index].latitude, points[index].longitude],
    ];
    final last = points.last;
    if (result.isEmpty ||
        result.last[0] != last.latitude ||
        result.last[1] != last.longitude) {
      result.add([last.latitude, last.longitude]);
    }
    return List<List<double>>.unmodifiable(result);
  } on FormatException {
    return const [];
  }
}

bool _isPreparedCommand(CarRuntimeCommandType type) => switch (type) {
  CarRuntimeCommandType.confirmPreparedOperation ||
  CarRuntimeCommandType.cancelPreparedOperation ||
  CarRuntimeCommandType.resolveOperation ||
  CarRuntimeCommandType.startRide => true,
  _ => false,
};

bool _isCarInputCommand(CarRuntimeCommandType type) => switch (type) {
  CarRuntimeCommandType.searchPlaces ||
  CarRuntimeCommandType.recentDestinations ||
  CarRuntimeCommandType.selectOrigin ||
  CarRuntimeCommandType.selectDestination ||
  CarRuntimeCommandType.selectRoute ||
  CarRuntimeCommandType.previewJoin ||
  CarRuntimeCommandType.getJoinQr ||
  CarRuntimeCommandType.searchActiveRoutePlaces ||
  CarRuntimeCommandType.searchAlongRoutePlaces ||
  CarRuntimeCommandType.previewActiveRouteForStop ||
  CarRuntimeCommandType.previewWaitingRouteEdit ||
  CarRuntimeCommandType.selectWaitingRoute ||
  CarRuntimeCommandType.searchWaitingStopPlaces ||
  CarRuntimeCommandType.previewWaitingStop ||
  CarRuntimeCommandType.searchProposalPlaces ||
  CarRuntimeCommandType.proposeRoute ||
  CarRuntimeCommandType.listRouteProposals ||
  CarRuntimeCommandType.previewRouteProposal ||
  CarRuntimeCommandType.resolveRouteProposal ||
  CarRuntimeCommandType.approveRouteProposal ||
  CarRuntimeCommandType.previewActiveRoute ||
  CarRuntimeCommandType.previewActiveRouteForDestination ||
  CarRuntimeCommandType.replaceActiveRoute => true,
  _ => false,
};

final class _KnownOperation {
  _KnownOperation(this.requestHash);

  final String requestHash;
  Future<CarRuntimeResponse>? result;
}

String _requestHash(CarRuntimeCommand command) {
  final normalized = <String, Object?>{
    'type': command.type.name,
    'payload': _normalizeMap(command.payload),
  };
  return sha256.convert(utf8.encode(jsonEncode(normalized))).toString();
}

Map<String, Object?> _normalizeMap(Map<String, Object?> value) =>
    SplayTreeMap<String, Object?>.from(
      value.map(
        (key, item) => MapEntry(
          key,
          item is Map<String, Object?>
              ? _normalizeMap(item)
              : item is List
              ? item.map(_normalizeValue).toList(growable: false)
              : item,
        ),
      ),
    );

Object? _normalizeValue(Object? value) => value is Map<String, Object?>
    ? _normalizeMap(value)
    : value is List
    ? value.map(_normalizeValue).toList(growable: false)
    : value;

String _string(Map<String, Object?> payload, String key) {
  final value = payload[key];
  if (value is! String || value.trim().isEmpty) {
    throw const FormatException('Invalid command payload');
  }
  return value.trim();
}

String? _optionalString(Map<String, Object?> payload, String key) {
  final value = payload[key];
  if (value == null) return null;
  if (value is! String) throw const FormatException('Invalid command payload');
  return value.trim().isEmpty ? null : value.trim();
}

double _double(Map<String, Object?> payload, String key) {
  final value = payload[key];
  if (value is! num || !value.isFinite) {
    throw const FormatException('Invalid command payload');
  }
  return value.toDouble();
}

int? _optionalInt(Map<String, Object?> payload, String key) {
  final value = payload[key];
  if (value == null) return null;
  if (value is! int) throw const FormatException('Invalid command payload');
  return value;
}

int _int(Map<String, Object?> payload, String key) {
  final value = payload[key];
  if (value is! int) throw const FormatException('Invalid command payload');
  return value;
}
