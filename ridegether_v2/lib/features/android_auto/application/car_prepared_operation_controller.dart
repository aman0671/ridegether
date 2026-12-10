import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../../../core/api/api_failure.dart';
import '../../rides/application/ride_session_controller.dart';
import '../../rides/data/ride_api.dart';
import '../../rides/domain/ride.dart';
import '../../rides/domain/route_candidate.dart';
import '../data/car_prepared_operation_store.dart';
import '../domain/car_prepared_operation.dart';

enum CarPreparedExecutionResult {
  waitingRoom,
  activeRide,
  expired,
  invalidated,
  retryableFailure,
}

final class CarPreparedOperationController extends ChangeNotifier {
  CarPreparedOperationController({
    required this.rideApi,
    required this.sessionController,
    required this.store,
    required this.currentUserId,
    DateTime Function()? now,
    String Function()? newId,
  }) : _now = now ?? DateTime.now,
       _newId = newId ?? _newUuid;

  static const handoffValidity = Duration(minutes: 15);

  final RideApi rideApi;
  final RideSessionController sessionController;
  final CarPreparedOperationStore store;
  final String? Function() currentUserId;
  final DateTime Function() _now;
  final String Function() _newId;

  CarPreparedOperationRecord? _record;
  CarPreparedOperationRecord? get record => _record;
  Future<void> _tail = Future<void>.value();
  bool _disposed = false;

  Future<void> validateCreateDraft({
    required String draftId,
    required int revision,
    required Map<String, Object?> payload,
    required RouteCandidate selectedRoute,
    required CarPreparedSummary summary,
  }) => _serialize(() async {
    _requireNoUnresolvedExecution();
    final userId = _requireUser();
    final candidates = await rideApi.previewRouteOptions(
      originPlaceId: _optionalString(payload, 'originPlaceId') ?? '',
      originName: _string(payload, 'originName'),
      originLat: _double(payload, 'originLat'),
      originLng: _double(payload, 'originLng'),
      destinationPlaceId: _optionalString(payload, 'destinationPlaceId') ?? '',
      destinationName: _string(payload, 'destinationName'),
      destinationLat: _double(payload, 'destinationLat'),
      destinationLng: _double(payload, 'destinationLng'),
      travelMode: _string(payload, 'travelMode'),
    );
    final validatedRoute = _matchingRoute(candidates, selectedRoute);
    final draft = ValidatedRideDraft(
      draftId: draftId,
      revision: revision,
      kind: PreparedOperationKind.create,
      userId: userId,
      payload: {...payload, 'selectedRoute': validatedRoute.toJson()},
      summary: summary,
      validatedAt: _now().toUtc(),
    );
    await _setRecord(CarPreparedOperationRecord(draft: draft));
  });

  Future<Ride> validateJoinDraft({
    required String draftId,
    required int revision,
    required Map<String, Object?> payload,
    CarPreparedSummary? summary,
  }) => _serialize(() async {
    _requireNoUnresolvedExecution();
    final userId = _requireUser();
    final code = _string(payload, 'code');
    final ride = await rideApi.previewRide(code);
    if (ride.isEnded) {
      throw const ApiFailure('This ride has ended.', code: 'ride_ended');
    }
    final draft = ValidatedRideDraft(
      draftId: draftId,
      revision: revision,
      kind: PreparedOperationKind.join,
      userId: userId,
      payload: payload,
      summary:
          summary ??
          CarPreparedSummary(
            title: 'Join ride',
            primaryText: code,
            secondaryText: ride.isActive
                ? 'Ride in progress'
                : 'Ride waiting to start',
            rideStatus: ride.status,
          ),
      validatedAt: _now().toUtc(),
    );
    await _setRecord(CarPreparedOperationRecord(draft: draft));
    return ride;
  });

  bool get _hasUnresolvedExecution {
    final status = _record?.execution?.status;
    return status == CarExecutionStatus.executing ||
        status == CarExecutionStatus.retryableFailure;
  }

  void _requireNoUnresolvedExecution() {
    if (_hasUnresolvedExecution) {
      throw const ApiFailure(
        'Finish recovering the previous ride operation first.',
        code: 'operation_in_progress',
      );
    }
  }

  Future<void> markDraftEdited(String draftId, int revision) =>
      _serialize(() async {
        if (_hasUnresolvedExecution) return;
        final draft = _record?.draft;
        if (draft == null || draft.draftId != draftId) return;
        if (revision <= draft.revision) return;
        await _clear();
      });

  Future<CarHandoff> handoffToCar({
    String? expectedDraftId,
    int? expectedRevision,
  }) => _serialize(() async {
    _requireNoUnresolvedExecution();
    final draft = _record?.draft;
    if (draft == null) throw StateError('A validated draft is required');
    if (expectedDraftId != null &&
        (draft.draftId != expectedDraftId ||
            draft.revision != expectedRevision)) {
      throw const ApiFailure(
        'The ride setup changed. Please start again.',
        code: 'draft_changed',
      );
    }
    if (draft.userId != _requireUser()) {
      await _clear();
      throw StateError('The authenticated user changed');
    }
    final readyAt = _now().toUtc();
    final handoff = CarHandoff(
      handoffId: _newId(),
      draftId: draft.draftId,
      draftRevision: draft.revision,
      state: CarHandoffState.carReady,
      readyAt: readyAt,
      expiresAt: readyAt.add(handoffValidity),
    );
    await _setRecord(
      CarPreparedOperationRecord(draft: draft, handoff: handoff),
    );
    return handoff;
  });

  Future<void> cancelHandoff(String handoffId, int draftRevision) =>
      _serialize(() async {
        final value = _record;
        final handoff = value?.handoff;
        if (value == null || handoff == null) return;
        if (handoff.handoffId != handoffId ||
            handoff.draftRevision != draftRevision) {
          return;
        }
        if (value.execution != null) return;
        await _setRecord(CarPreparedOperationRecord(draft: value.draft));
      });

  Future<void> expireIfNeeded() => _serialize(_expireIfNeededUnlocked);

  Future<CarPreparedExecutionResult> confirmPreparedOperation({
    required String handoffId,
    required int draftRevision,
    required String operationId,
  }) => _serialize(() async {
    if (_hasUnresolvedExecution) {
      return CarPreparedExecutionResult.retryableFailure;
    }
    final value = _record;
    final draft = value?.draft;
    final handoff = value?.handoff;
    if (value == null ||
        draft == null ||
        handoff == null ||
        handoff.handoffId != handoffId ||
        handoff.draftRevision != draftRevision ||
        draft.revision != draftRevision) {
      return CarPreparedExecutionResult.invalidated;
    }
    if (!_canPrepareNewRide) {
      await _setRecord(CarPreparedOperationRecord(draft: draft));
      return CarPreparedExecutionResult.invalidated;
    }
    if (_isExpired(handoff)) {
      await _setRecord(CarPreparedOperationRecord(draft: draft));
      return CarPreparedExecutionResult.expired;
    }
    if (draft.userId != currentUserId()) {
      await _clear();
      return CarPreparedExecutionResult.invalidated;
    }

    var dispatchDraft = draft;
    try {
      dispatchDraft = await _revalidate(draft);
    } on ApiFailure catch (failure) {
      if (_isTerminal(failure.code)) {
        await _clear();
        return CarPreparedExecutionResult.invalidated;
      }
      return _persistRetryable(
        value,
        operationId,
        _executionType(draft.kind),
        failure.code ?? 'operation_failed',
      );
    }

    if (!_canPrepareNewRide) {
      await _setRecord(CarPreparedOperationRecord(draft: draft));
      return CarPreparedExecutionResult.invalidated;
    }
    if (_isExpired(handoff)) {
      await _setRecord(CarPreparedOperationRecord(draft: draft));
      return CarPreparedExecutionResult.expired;
    }
    if (draft.userId != currentUserId() ||
        _record?.draft?.revision != draftRevision) {
      await _clear();
      return CarPreparedExecutionResult.invalidated;
    }

    final execution = CarExecutionState(
      operationId: operationId,
      operationType: _executionType(draft.kind),
      requestHash: _requestHash(dispatchDraft.kind.name, dispatchDraft.payload),
      status: CarExecutionStatus.executing,
      errorCode: null,
      retryable: false,
    );
    await _setRecord(
      CarPreparedOperationRecord(
        draft: dispatchDraft,
        handoff: _handoffWithState(handoff, CarHandoffState.executing),
        execution: execution,
      ),
    );
    return _dispatchPrepared(dispatchDraft, execution);
  });

  Future<CarPreparedExecutionResult> startRide({required String operationId}) =>
      _serialize(() async {
        if (_hasUnresolvedExecution) {
          return CarPreparedExecutionResult.retryableFailure;
        }
        final ride = sessionController.state.ride;
        if (ride == null || !ride.isWaiting) {
          return CarPreparedExecutionResult.invalidated;
        }
        final execution = CarExecutionState(
          operationId: operationId,
          operationType: CarExecutionType.start,
          requestHash: _requestHash('start', {'rideId': ride.id}),
          status: CarExecutionStatus.executing,
          errorCode: null,
          retryable: false,
          rideId: ride.id,
          memberId: sessionController.state.myMemberId,
        );
        await _setRecord(
          CarPreparedOperationRecord(
            draft: _record?.draft,
            handoff: _record?.handoff,
            execution: execution,
          ),
        );
        await sessionController.startRide(operationId: operationId);
        return _finishFromSession(execution);
      });

  Future<void> restore() => _serialize(() async {
    _record = await store.read();
    final value = _record;
    if (value == null) return;
    final userId = currentUserId();
    if (userId != null &&
        value.draft != null &&
        value.draft!.userId != userId) {
      await _clear();
      return;
    }
    await _expireIfNeededUnlocked();
    _notify();
  });

  Future<void> handleAuthContext({
    required String? userId,
    required bool restorationComplete,
    bool authorizationValid = true,
  }) => _serialize(() async {
    if (!restorationComplete) return;
    final owner = _record?.draft?.userId;
    if (!authorizationValid ||
        userId == null ||
        (owner != null && owner != userId)) {
      await _clear();
    }
  });

  Future<CarPreparedExecutionResult> resolveOperation({
    String? handoffId,
    int? draftRevision,
  }) => _serialize(() async {
    final value = _record;
    final execution = value?.execution;
    if (value == null || execution == null) {
      return CarPreparedExecutionResult.invalidated;
    }
    if (handoffId != null &&
        (value.handoff?.handoffId != handoffId ||
            value.handoff?.draftRevision != draftRevision)) {
      return CarPreparedExecutionResult.invalidated;
    }
    final resolving = CarExecutionState(
      operationId: execution.operationId,
      operationType: execution.operationType,
      requestHash: execution.requestHash,
      status: CarExecutionStatus.executing,
      errorCode: null,
      retryable: false,
      rideId: execution.rideId,
      memberId: execution.memberId,
    );
    await _setRecord(
      CarPreparedOperationRecord(
        draft: value.draft,
        handoff: value.handoff,
        execution: resolving,
      ),
    );
    try {
      final recovered = await rideApi.recoverOperation(
        execution.operationId,
        _clientOperationType(execution.operationType),
      );
      if (recovered.status == ClientOperationStatus.succeeded &&
          recovered.rideId != null &&
          recovered.memberId != null) {
        await sessionController.restoreActiveRide(
          recovered.rideId!,
          recovered.memberId!,
        );
        return await _finishFromSession(resolving);
      }
      if (recovered.status == ClientOperationStatus.failed) {
        await _clear();
        return CarPreparedExecutionResult.invalidated;
      }
      return await _persistRetryable(
        value,
        execution.operationId,
        execution.operationType,
        recovered.errorCode ?? 'operation_in_progress',
      );
    } on ApiFailure catch (failure) {
      if (failure.code == 'operation_not_found') {
        return _redispatch(value, resolving);
      }
      if (_isTerminal(failure.code)) {
        await _clear();
        return CarPreparedExecutionResult.invalidated;
      }
      return _persistRetryable(
        value,
        execution.operationId,
        execution.operationType,
        failure.code ?? 'operation_failed',
      );
    }
  });

  Future<CarPreparedExecutionResult> _redispatch(
    CarPreparedOperationRecord value,
    CarExecutionState execution,
  ) async {
    if (execution.operationType == CarExecutionType.start) {
      final rideId = execution.rideId;
      if (rideId == null || sessionController.state.ride?.id != rideId) {
        return _persistRetryable(
          value,
          execution.operationId,
          execution.operationType,
          'ride_recovery_required',
        );
      }
      await sessionController.startRide(operationId: execution.operationId);
      return _finishFromSession(execution);
    }
    final draft = value.draft;
    if (draft == null) return CarPreparedExecutionResult.invalidated;
    return _dispatchPrepared(draft, execution);
  }

  Future<CarPreparedExecutionResult> _dispatchPrepared(
    ValidatedRideDraft draft,
    CarExecutionState execution,
  ) async {
    if (draft.kind == PreparedOperationKind.create) {
      final selected = RouteCandidate.fromJson(
        Map<String, dynamic>.from(draft.payload['selectedRoute']! as Map),
      );
      await sessionController.createRide(
        operationId: execution.operationId,
        displayName: _string(draft.payload, 'displayName'),
        name: _optionalString(draft.payload, 'name'),
        originPlaceId: _optionalString(draft.payload, 'originPlaceId') ?? '',
        originName: _string(draft.payload, 'originName'),
        originLat: _double(draft.payload, 'originLat'),
        originLng: _double(draft.payload, 'originLng'),
        destinationPlaceId:
            _optionalString(draft.payload, 'destinationPlaceId') ?? '',
        destinationName: _string(draft.payload, 'destinationName'),
        destinationLat: _double(draft.payload, 'destinationLat'),
        destinationLng: _double(draft.payload, 'destinationLng'),
        travelMode: _string(draft.payload, 'travelMode'),
        behindThresholdM: _int(draft.payload, 'behindThresholdM'),
        selectedRoute: selected,
      );
    } else {
      await sessionController.join(
        _string(draft.payload, 'code'),
        _string(draft.payload, 'displayName'),
        operationId: execution.operationId,
      );
    }
    return _finishFromSession(execution);
  }

  Future<CarPreparedExecutionResult> _finishFromSession(
    CarExecutionState execution,
  ) async {
    final state = sessionController.state;
    if (state.status == RideSessionStatus.waitingRoom ||
        state.status == RideSessionStatus.activeRide) {
      await _setRecord(CarPreparedOperationRecord(draft: _record?.draft));
      return state.status == RideSessionStatus.activeRide
          ? CarPreparedExecutionResult.activeRide
          : CarPreparedExecutionResult.waitingRoom;
    }
    if (state.status == RideSessionStatus.error) {
      final current = _record ?? const CarPreparedOperationRecord();
      return _persistRetryable(
        current,
        execution.operationId,
        execution.operationType,
        'operation_failed',
      );
    }
    return _persistRetryable(
      _record ?? const CarPreparedOperationRecord(),
      execution.operationId,
      execution.operationType,
      'result_unresolved',
    );
  }

  Future<CarPreparedExecutionResult> _persistRetryable(
    CarPreparedOperationRecord value,
    String operationId,
    CarExecutionType type,
    String errorCode,
  ) async {
    final previous = value.execution;
    final execution = CarExecutionState(
      operationId: operationId,
      operationType: type,
      requestHash:
          previous?.requestHash ??
          _requestHash(type.name, value.draft?.payload ?? const {}),
      status: CarExecutionStatus.retryableFailure,
      errorCode: errorCode,
      retryable: true,
      rideId: previous?.rideId ?? sessionController.state.ride?.id,
      memberId: previous?.memberId ?? sessionController.state.myMemberId,
    );
    await _setRecord(
      CarPreparedOperationRecord(
        draft: value.draft,
        handoff: value.handoff == null
            ? null
            : _handoffWithState(
                value.handoff!,
                CarHandoffState.retryableFailure,
              ),
        execution: execution,
      ),
    );
    return CarPreparedExecutionResult.retryableFailure;
  }

  Future<ValidatedRideDraft> _revalidate(ValidatedRideDraft draft) async {
    if (draft.kind == PreparedOperationKind.join) {
      await rideApi.previewRide(_string(draft.payload, 'code'));
      return draft;
    }
    final selected = RouteCandidate.fromJson(
      Map<String, dynamic>.from(draft.payload['selectedRoute']! as Map),
    );
    final candidates = await rideApi.previewRouteOptions(
      originPlaceId: _optionalString(draft.payload, 'originPlaceId') ?? '',
      originName: _string(draft.payload, 'originName'),
      originLat: _double(draft.payload, 'originLat'),
      originLng: _double(draft.payload, 'originLng'),
      destinationPlaceId:
          _optionalString(draft.payload, 'destinationPlaceId') ?? '',
      destinationName: _string(draft.payload, 'destinationName'),
      destinationLat: _double(draft.payload, 'destinationLat'),
      destinationLng: _double(draft.payload, 'destinationLng'),
      travelMode: _string(draft.payload, 'travelMode'),
    );
    final validatedRoute = _matchingRoute(candidates, selected);
    return ValidatedRideDraft(
      draftId: draft.draftId,
      revision: draft.revision,
      kind: draft.kind,
      userId: draft.userId,
      payload: {...draft.payload, 'selectedRoute': validatedRoute.toJson()},
      summary: draft.summary,
      validatedAt: draft.validatedAt,
    );
  }

  Future<void> _expireIfNeededUnlocked() async {
    final value = _record;
    final handoff = value?.handoff;
    if (value == null || handoff == null || value.execution != null) return;
    if (_isExpired(handoff)) {
      await _setRecord(CarPreparedOperationRecord(draft: value.draft));
    }
  }

  bool _isExpired(CarHandoff handoff) =>
      !_now().toUtc().isBefore(handoff.expiresAt);

  bool get _canPrepareNewRide =>
      sessionController.state.status == RideSessionStatus.idle ||
      sessionController.state.status == RideSessionStatus.ended;

  String _requireUser() {
    final userId = currentUserId();
    if (userId == null) throw StateError('Authentication is not restored');
    return userId;
  }

  Future<void> _setRecord(CarPreparedOperationRecord value) async {
    _record = value;
    await store.write(value);
    _notify();
  }

  Future<void> _clear() async {
    _record = null;
    await store.clear();
    _notify();
  }

  Future<T> _serialize<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _tail = _tail.then((_) async {
      if (_disposed) {
        completer.completeError(StateError('Controller is disposed'));
        return;
      }
      try {
        completer.complete(await action());
      } on Object catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

CarExecutionType _executionType(PreparedOperationKind kind) =>
    kind == PreparedOperationKind.create
    ? CarExecutionType.create
    : CarExecutionType.join;

ClientOperationType _clientOperationType(CarExecutionType type) =>
    switch (type) {
      CarExecutionType.create => ClientOperationType.create,
      CarExecutionType.join => ClientOperationType.join,
      CarExecutionType.start => ClientOperationType.start,
    };

bool _isTerminal(String? code) => const {
  'operation_id_conflict',
  'ride_not_found',
  'leader_only',
  'not_a_member',
  'route_invalid',
}.contains(code);

CarHandoff _handoffWithState(CarHandoff value, CarHandoffState state) =>
    CarHandoff(
      handoffId: value.handoffId,
      draftId: value.draftId,
      draftRevision: value.draftRevision,
      state: state,
      readyAt: value.readyAt,
      expiresAt: value.expiresAt,
    );

RouteCandidate _matchingRoute(
  List<RouteCandidate> candidates,
  RouteCandidate selected,
) => candidates.firstWhere(
  (candidate) =>
      candidate.encodedPolyline == selected.encodedPolyline &&
      candidate.distanceM == selected.distanceM,
  orElse: () => throw const ApiFailure(
    'The selected route is no longer available.',
    code: 'route_invalid',
  ),
);

String _requestHash(String type, Map<String, Object?> payload) {
  final normalized = <String, Object?>{
    'type': type,
    'payload': _normalizeMap(payload),
  };
  return sha256.convert(utf8.encode(jsonEncode(normalized))).toString();
}

Map<String, Object?> _normalizeMap(Map<String, Object?> value) =>
    SplayTreeMap<String, Object?>.from(
      value.map(
        (key, item) => MapEntry(
          key,
          item is Map
              ? _normalizeMap(Map<String, Object?>.from(item))
              : item is List
              ? item.map(_normalizeValue).toList(growable: false)
              : item,
        ),
      ),
    );

Object? _normalizeValue(Object? value) => value is Map
    ? _normalizeMap(Map<String, Object?>.from(value))
    : value is List
    ? value.map(_normalizeValue).toList(growable: false)
    : value;

String _string(Map<String, Object?> payload, String key) {
  final value = payload[key];
  if (value is! String || value.trim().isEmpty) {
    throw const FormatException('Invalid prepared payload');
  }
  return value.trim();
}

String? _optionalString(Map<String, Object?> payload, String key) {
  final value = payload[key];
  if (value == null) return null;
  if (value is! String) throw const FormatException('Invalid prepared payload');
  return value.trim().isEmpty ? null : value.trim();
}

double _double(Map<String, Object?> payload, String key) {
  final value = payload[key];
  if (value is! num || !value.isFinite) {
    throw const FormatException('Invalid prepared payload');
  }
  return value.toDouble();
}

int _int(Map<String, Object?> payload, String key) {
  final value = payload[key];
  if (value is! int) throw const FormatException('Invalid prepared payload');
  return value;
}

String _newUuid() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes
      .map((value) => value.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
      '${hex.substring(20)}';
}
