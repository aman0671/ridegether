const carRuntimeProtocolVersion = 2;
const carPhoneSetupMessage = 'Complete setup on phone';

enum CarRuntimeStatus { starting, restoring, ready, blocked, error }

enum CarAuthStatus { restoring, anonymous, linked, error }

enum CarRideStatus { none, waiting, active, ended, error }

enum CarOperationStatus { pending, succeeded, failed }

enum CarRuntimeCommandType {
  retryBootstrap,
  confirmPreparedOperation,
  cancelPreparedOperation,
  resolveOperation,
  // Legacy values remain internal until the coordinator migration is complete;
  // protocol v2 never accepts them from the native channel.
  createRide,
  joinRide,
  selectRoute,
  startRide,
}

final class CarRuntimeContractException implements Exception {
  const CarRuntimeContractException(this.code);

  final String code;

  @override
  String toString() => 'CarRuntimeContractException($code)';
}

final class CarRuntimeCommand {
  CarRuntimeCommand._({
    required this.operationId,
    required this.type,
    required this.payload,
  });

  /// Used only by the Dart coordinator's retained phone-path regression tests.
  /// Native input must always use [fromChannel], which rejects legacy payloads.
  CarRuntimeCommand.internal({
    required this.operationId,
    required this.type,
    required Map<String, Object?> payload,
  }) : payload = Map.unmodifiable(payload);

  factory CarRuntimeCommand.fromChannel(Object? value) {
    if (value is! Map) {
      throw const CarRuntimeContractException('invalid_payload');
    }
    if (value['protocolVersion'] != carRuntimeProtocolVersion) {
      throw const CarRuntimeContractException('unsupported_protocol');
    }

    final operationId = value['operationId'];
    final rawType = value['type'];
    final rawPayload = value['payload'];
    if (operationId is! String || !_uuidPattern.hasMatch(operationId)) {
      throw const CarRuntimeContractException('invalid_payload');
    }
    if (rawType is! String) {
      throw const CarRuntimeContractException('invalid_payload');
    }

    final type = CarRuntimeCommandType.values.where(
      (candidate) => candidate.name == rawType,
    );
    if (type.isEmpty || !_nativeCommandTypes.contains(type.single)) {
      throw const CarRuntimeContractException('unsupported_command');
    }
    if (rawPayload is! Map) {
      throw const CarRuntimeContractException('invalid_payload');
    }

    final payload = <String, Object?>{};
    for (final entry in rawPayload.entries) {
      if (entry.key is! String || !_isChannelValue(entry.value)) {
        throw const CarRuntimeContractException('invalid_payload');
      }
      payload[entry.key as String] = entry.value;
    }
    _validateCommandPayload(type.single, payload);
    return CarRuntimeCommand._(
      operationId: operationId,
      type: type.single,
      payload: Map.unmodifiable(payload),
    );
  }

  final String operationId;
  final CarRuntimeCommandType type;
  final Map<String, Object?> payload;
}

const _nativeCommandTypes = {
  CarRuntimeCommandType.retryBootstrap,
  CarRuntimeCommandType.confirmPreparedOperation,
  CarRuntimeCommandType.cancelPreparedOperation,
  CarRuntimeCommandType.resolveOperation,
  CarRuntimeCommandType.startRide,
};

void _validateCommandPayload(
  CarRuntimeCommandType type,
  Map<String, Object?> payload,
) {
  if (type == CarRuntimeCommandType.resolveOperation && payload.isEmpty) {
    return;
  }
  final allowed = switch (type) {
    CarRuntimeCommandType.retryBootstrap => const <String>{},
    CarRuntimeCommandType.confirmPreparedOperation ||
    CarRuntimeCommandType.cancelPreparedOperation ||
    CarRuntimeCommandType.resolveOperation => const {
      'handoffId',
      'draftRevision',
    },
    CarRuntimeCommandType.startRide => const {'rideId'},
    _ => throw const CarRuntimeContractException('unsupported_command'),
  };
  if (payload.keys.toSet().difference(allowed).isNotEmpty ||
      allowed.difference(payload.keys.toSet()).isNotEmpty) {
    throw const CarRuntimeContractException('invalid_payload');
  }
  if (type == CarRuntimeCommandType.retryBootstrap) return;
  if (type == CarRuntimeCommandType.startRide) {
    if (payload['rideId'] is! String || (payload['rideId'] as String).isEmpty) {
      throw const CarRuntimeContractException('invalid_payload');
    }
    return;
  }
  if (payload['handoffId'] is! String ||
      (payload['handoffId'] as String).isEmpty ||
      payload['draftRevision'] is! int ||
      (payload['draftRevision'] as int) < 0) {
    throw const CarRuntimeContractException('invalid_payload');
  }
}

final class CarRideState {
  const CarRideState({
    required this.rideId,
    required this.joinCode,
    required this.memberId,
    required this.role,
    required this.rideStatus,
    required this.originName,
    required this.destinationName,
    required this.activeRouteAvailable,
  });

  final String rideId;
  final String joinCode;
  final String memberId;
  final String role;
  final String rideStatus;
  final String originName;
  final String destinationName;
  final bool activeRouteAvailable;

  Map<String, Object?> toChannel() => {
    'rideId': rideId,
    'joinCode': joinCode,
    'memberId': memberId,
    'role': role,
    'rideStatus': rideStatus,
    'originName': originName,
    'destinationName': destinationName,
    'activeRouteAvailable': activeRouteAvailable,
  };
}

final class CarOperationState {
  const CarOperationState({
    required this.operationId,
    required this.type,
    required this.status,
    required this.errorCode,
    required this.retryable,
  });

  final String operationId;
  final String type;
  final CarOperationStatus status;
  final String? errorCode;
  final bool retryable;

  Map<String, Object?> toChannel() => {
    'operationId': operationId,
    'type': type,
    'status': status.name,
    'errorCode': errorCode,
    'retryable': retryable,
  };
}

final class CarPreparedOperationState {
  const CarPreparedOperationState({
    required this.handoffId,
    required this.draftRevision,
    required this.kind,
    required this.state,
    required this.expiresAt,
    required this.title,
    required this.primaryText,
    required this.secondaryText,
    required this.rideStatus,
    required this.executionOperationId,
    required this.executionType,
    required this.executionStatus,
    required this.errorCode,
    required this.retryable,
  });

  final String? handoffId;
  final int? draftRevision;
  final String kind;
  final String state;
  final String? expiresAt;
  final String title;
  final String primaryText;
  final String? secondaryText;
  final String? rideStatus;
  final String? executionOperationId;
  final String? executionType;
  final String? executionStatus;
  final String? errorCode;
  final bool retryable;

  Map<String, Object?> toChannel() => {
    'handoffId': handoffId,
    'draftRevision': draftRevision,
    'kind': kind,
    'state': state,
    'expiresAt': expiresAt,
    'summary': {
      'title': title,
      'primaryText': primaryText,
      'secondaryText': secondaryText,
      'rideStatus': rideStatus,
    },
    'execution': executionOperationId == null
        ? null
        : {
            'operationId': executionOperationId,
            'type': executionType,
            'status': executionStatus,
          },
    'errorCode': errorCode,
    'retryable': retryable,
  };
}

final class CarPhoneSetupState {
  const CarPhoneSetupState({required this.required, required this.reasons});

  const CarPhoneSetupState.ready() : required = false, reasons = const [];

  final bool required;
  final List<String> reasons;
  String get message => carPhoneSetupMessage;

  Map<String, Object?> toChannel() => {
    'required': required,
    'reasons': List<String>.unmodifiable(reasons),
    'message': message,
  };
}

final class CarRuntimeSnapshot {
  const CarRuntimeSnapshot({
    required this.revision,
    required this.runtimeStatus,
    required this.authStatus,
    required this.rideStatus,
    required this.ride,
    required this.operation,
    this.preparedOperation,
    required this.phoneSetup,
    required this.availableActions,
  });

  const CarRuntimeSnapshot.initial()
    : revision = 0,
      runtimeStatus = CarRuntimeStatus.starting,
      authStatus = CarAuthStatus.restoring,
      rideStatus = CarRideStatus.none,
      ride = null,
      operation = null,
      preparedOperation = null,
      phoneSetup = const CarPhoneSetupState.ready(),
      availableActions = const [];

  final int revision;
  final CarRuntimeStatus runtimeStatus;
  final CarAuthStatus authStatus;
  final CarRideStatus rideStatus;
  final CarRideState? ride;
  final CarOperationState? operation;
  final CarPreparedOperationState? preparedOperation;
  final CarPhoneSetupState phoneSetup;
  final List<String> availableActions;

  Map<String, Object?> toChannel() => {
    'protocolVersion': carRuntimeProtocolVersion,
    'revision': revision,
    'runtimeStatus': runtimeStatus.name,
    'authStatus': authStatus.name,
    'rideStatus': rideStatus.name,
    'ride': ride?.toChannel(),
    'operation': operation?.toChannel(),
    'preparedOperation': preparedOperation?.toChannel(),
    'phoneSetup': phoneSetup.toChannel(),
    'availableActions': List<String>.unmodifiable(availableActions),
  };
}

final class CarRuntimeResponse {
  const CarRuntimeResponse._({
    required this.operationId,
    required this.success,
    required this.errorCode,
    required this.retryable,
  });

  const CarRuntimeResponse.success({required String operationId})
    : this._(
        operationId: operationId,
        success: true,
        errorCode: null,
        retryable: false,
      );

  const CarRuntimeResponse.failure({
    required String operationId,
    required String errorCode,
    required bool retryable,
  }) : this._(
         operationId: operationId,
         success: false,
         errorCode: errorCode,
         retryable: retryable,
       );

  final String operationId;
  final bool success;
  final String? errorCode;
  final bool retryable;

  Map<String, Object?> toChannel() => {
    'protocolVersion': carRuntimeProtocolVersion,
    'operationId': operationId,
    'success': success,
    'errorCode': errorCode,
    'retryable': retryable,
  };
}

final _uuidPattern = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-5][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
);

bool _isChannelValue(Object? value) {
  if (value == null || value is bool || value is num || value is String) {
    return true;
  }
  if (value is List) {
    return value.every(_isChannelValue);
  }
  if (value is Map) {
    return value.entries.every(
      (entry) => entry.key is String && _isChannelValue(entry.value),
    );
  }
  return false;
}
