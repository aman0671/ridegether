const carRuntimeProtocolVersion = 3;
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
  searchPlaces,
  recentDestinations,
  selectOrigin,
  selectDestination,
  selectRoute,
  previewJoin,
  getJoinQr,
  searchActiveRoutePlaces,
  searchAlongRoutePlaces,
  previewActiveRouteForStop,
  previewActiveStopPlanEdit,
  previewWaitingRouteEdit,
  selectWaitingRoute,
  searchWaitingStopPlaces,
  previewWaitingStop,
  searchProposalPlaces,
  proposeRoute,
  listRouteProposals,
  previewRouteProposal,
  resolveRouteProposal,
  approveRouteProposal,
  previewActiveRoute,
  previewActiveRouteForDestination,
  replaceActiveRoute,
  updateRouteProgress,
  // Legacy values remain internal until the coordinator migration is complete;
  // protocol v2 never accepts them from the native channel.
  createRide,
  joinRide,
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
  CarRuntimeCommandType.searchPlaces,
  CarRuntimeCommandType.recentDestinations,
  CarRuntimeCommandType.selectOrigin,
  CarRuntimeCommandType.selectDestination,
  CarRuntimeCommandType.selectRoute,
  CarRuntimeCommandType.previewJoin,
  CarRuntimeCommandType.getJoinQr,
  CarRuntimeCommandType.searchActiveRoutePlaces,
  CarRuntimeCommandType.searchAlongRoutePlaces,
  CarRuntimeCommandType.previewActiveRouteForStop,
  CarRuntimeCommandType.previewActiveStopPlanEdit,
  CarRuntimeCommandType.previewWaitingRouteEdit,
  CarRuntimeCommandType.selectWaitingRoute,
  CarRuntimeCommandType.searchWaitingStopPlaces,
  CarRuntimeCommandType.previewWaitingStop,
  CarRuntimeCommandType.searchProposalPlaces,
  CarRuntimeCommandType.proposeRoute,
  CarRuntimeCommandType.listRouteProposals,
  CarRuntimeCommandType.previewRouteProposal,
  CarRuntimeCommandType.resolveRouteProposal,
  CarRuntimeCommandType.approveRouteProposal,
  CarRuntimeCommandType.previewActiveRoute,
  CarRuntimeCommandType.previewActiveRouteForDestination,
  CarRuntimeCommandType.replaceActiveRoute,
  CarRuntimeCommandType.updateRouteProgress,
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
    CarRuntimeCommandType.searchPlaces => const {'query'},
    CarRuntimeCommandType.recentDestinations => const <String>{},
    CarRuntimeCommandType.selectOrigin => const {'selectionId'},
    CarRuntimeCommandType.selectDestination => const {'selectionId'},
    CarRuntimeCommandType.selectRoute => const {'selectionId', 'displayName'},
    CarRuntimeCommandType.previewJoin => const {'code', 'displayName'},
    CarRuntimeCommandType.getJoinQr => const <String>{},
    CarRuntimeCommandType.searchActiveRoutePlaces => const {'query'},
    CarRuntimeCommandType.searchAlongRoutePlaces => const {'query'},
    CarRuntimeCommandType.previewActiveRouteForStop => const {'selectionId'},
    CarRuntimeCommandType.previewWaitingRouteEdit => {
      'action',
      'stopIndex',
      'routeVersion',
      if (payload['action'] == 'plan') ...{'category', 'dwellS', 'notes'},
    },
    CarRuntimeCommandType.previewActiveStopPlanEdit => {
      'action',
      'stopIndex',
      'routeVersion',
      if (payload['action'] == 'plan') ...{'category', 'dwellS', 'notes'},
    },
    CarRuntimeCommandType.selectWaitingRoute => const {'selectionId'},
    CarRuntimeCommandType.searchWaitingStopPlaces => const {'query'},
    CarRuntimeCommandType.previewWaitingStop => const {'selectionId'},
    CarRuntimeCommandType.searchProposalPlaces => const {'query', 'kind'},
    CarRuntimeCommandType.proposeRoute ||
    CarRuntimeCommandType.approveRouteProposal => const {'selectionId'},
    CarRuntimeCommandType.listRouteProposals => const {'page'},
    CarRuntimeCommandType.previewRouteProposal => const {'proposalId'},
    CarRuntimeCommandType.resolveRouteProposal => const {
      'proposalId',
      'resolution',
    },
    CarRuntimeCommandType.previewActiveRoute => const <String>{},
    CarRuntimeCommandType.previewActiveRouteForDestination => const {
      'selectionId',
    },
    CarRuntimeCommandType.replaceActiveRoute => const {'selectionId'},
    CarRuntimeCommandType.updateRouteProgress => const {
      'action',
      'routeVersion',
      'stopIndex',
    },
    _ => throw const CarRuntimeContractException('unsupported_command'),
  };
  if (payload.keys.toSet().difference(allowed).isNotEmpty ||
      allowed.difference(payload.keys.toSet()).isNotEmpty) {
    throw const CarRuntimeContractException('invalid_payload');
  }
  if (type == CarRuntimeCommandType.retryBootstrap) return;
  if (type == CarRuntimeCommandType.listRouteProposals) {
    if (payload['page'] is! int ||
        (payload['page'] as int) < 0 ||
        (payload['page'] as int) > 4) {
      throw const CarRuntimeContractException('invalid_payload');
    }
    return;
  }
  if (type == CarRuntimeCommandType.searchProposalPlaces) {
    final query = payload['query'];
    if (query is! String ||
        query.trim().isEmpty ||
        query.length > 100 ||
        !const {'destination', 'along_route_stop'}.contains(payload['kind'])) {
      throw const CarRuntimeContractException('invalid_payload');
    }
    return;
  }
  if (type == CarRuntimeCommandType.previewRouteProposal ||
      type == CarRuntimeCommandType.resolveRouteProposal) {
    if (payload['proposalId'] is! String ||
        !_uuidPattern.hasMatch(payload['proposalId'] as String) ||
        (type == CarRuntimeCommandType.resolveRouteProposal &&
            !const {'reject', 'cancel'}.contains(payload['resolution']))) {
      throw const CarRuntimeContractException('invalid_payload');
    }
    return;
  }
  if (type == CarRuntimeCommandType.previewWaitingRouteEdit) {
    if (!const {
          'moveUp',
          'moveDown',
          'remove',
          'plan',
        }.contains(payload['action']) ||
        payload['routeVersion'] is! int ||
        (payload['routeVersion'] as int) < 1 ||
        payload['stopIndex'] is! int ||
        (payload['stopIndex'] as int) < 0 ||
        (payload['stopIndex'] as int) > 7) {
      throw const CarRuntimeContractException('invalid_payload');
    }
    if (payload['action'] == 'plan' &&
        (!const {
              'fuel',
              'food',
              'rest',
              'meetup',
              'sightseeing',
              'other',
            }.contains(payload['category']) ||
            payload['dwellS'] is! int ||
            (payload['dwellS'] as int) < 0 ||
            (payload['dwellS'] as int) > 7200 ||
            payload['notes'] is! String ||
            (payload['notes'] as String).length > 160)) {
      throw const CarRuntimeContractException('invalid_payload');
    }
    return;
  }
  if (type == CarRuntimeCommandType.previewActiveStopPlanEdit) {
    if (!const {'remove', 'plan'}.contains(payload['action']) ||
        payload['routeVersion'] is! int ||
        (payload['routeVersion'] as int) < 1 ||
        payload['stopIndex'] is! int ||
        (payload['stopIndex'] as int) < 0 ||
        (payload['stopIndex'] as int) > 7 ||
        (payload['action'] == 'plan' &&
            (!const {
                  'fuel',
                  'food',
                  'rest',
                  'meetup',
                  'sightseeing',
                  'other',
                }.contains(payload['category']) ||
                payload['dwellS'] is! int ||
                (payload['dwellS'] as int) < 0 ||
                (payload['dwellS'] as int) > 7200 ||
                payload['notes'] is! String ||
                (payload['notes'] as String).length > 160))) {
      throw const CarRuntimeContractException('invalid_payload');
    }
    return;
  }
  if (type == CarRuntimeCommandType.recentDestinations) return;
  if (type == CarRuntimeCommandType.getJoinQr) return;
  if (type == CarRuntimeCommandType.searchPlaces) {
    final query = payload['query'];
    if (query is! String || query.trim().isEmpty || query.trim().length > 100) {
      throw const CarRuntimeContractException('invalid_payload');
    }
    return;
  }
  if (type == CarRuntimeCommandType.searchActiveRoutePlaces ||
      type == CarRuntimeCommandType.searchAlongRoutePlaces ||
      type == CarRuntimeCommandType.searchWaitingStopPlaces) {
    final query = payload['query'];
    if (query is! String || query.trim().isEmpty || query.trim().length > 100) {
      throw const CarRuntimeContractException('invalid_payload');
    }
    return;
  }
  if (type == CarRuntimeCommandType.replaceActiveRoute ||
      type == CarRuntimeCommandType.selectWaitingRoute ||
      type == CarRuntimeCommandType.proposeRoute ||
      type == CarRuntimeCommandType.approveRouteProposal) {
    final selectionId = payload['selectionId'];
    if (selectionId is! String ||
        selectionId.isEmpty ||
        selectionId.length > 64) {
      throw const CarRuntimeContractException('invalid_payload');
    }
    return;
  }
  if (type == CarRuntimeCommandType.updateRouteProgress) {
    if (payload['action'] is! String ||
        !const {'resume', 'skip'}.contains(payload['action']) ||
        payload['routeVersion'] is! int ||
        (payload['routeVersion'] as int) < 1 ||
        payload['stopIndex'] is! int ||
        (payload['stopIndex'] as int) < 0) {
      throw const CarRuntimeContractException('invalid_payload');
    }
    return;
  }
  if (type == CarRuntimeCommandType.previewActiveRouteForDestination ||
      type == CarRuntimeCommandType.previewActiveRouteForStop ||
      type == CarRuntimeCommandType.previewWaitingStop) {
    final selectionId = payload['selectionId'];
    if (selectionId is! String ||
        selectionId.isEmpty ||
        selectionId.length > 64) {
      throw const CarRuntimeContractException('invalid_payload');
    }
    return;
  }
  if (type == CarRuntimeCommandType.previewActiveRoute) return;
  if (type == CarRuntimeCommandType.selectOrigin ||
      type == CarRuntimeCommandType.selectDestination) {
    final selectionId = payload['selectionId'];
    if (selectionId is! String ||
        selectionId.isEmpty ||
        selectionId.length > 64) {
      throw const CarRuntimeContractException('invalid_payload');
    }
    return;
  }
  if (type == CarRuntimeCommandType.selectRoute ||
      type == CarRuntimeCommandType.previewJoin) {
    final displayName = payload['displayName'];
    if (displayName != null &&
        (displayName is! String ||
            displayName.trim().isEmpty ||
            displayName.trim().length > 32 ||
            RegExp(r'[\x00-\x1F\x7F-\x9F]').hasMatch(displayName))) {
      throw const CarRuntimeContractException('invalid_payload');
    }
    if (type == CarRuntimeCommandType.selectRoute) {
      final selectionId = payload['selectionId'];
      if (selectionId is! String ||
          selectionId.isEmpty ||
          selectionId.length > 64) {
        throw const CarRuntimeContractException('invalid_payload');
      }
    } else {
      final code = payload['code'];
      if (code is! String || !RegExp(r'^[A-Z0-9]{8}$').hasMatch(code)) {
        throw const CarRuntimeContractException('invalid_payload');
      }
    }
    return;
  }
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
    this.routePoints = const [],
    this.waypointNames = const [],
    this.routeVersion,
    this.nextStopIndex,
    this.routeProgressStatus,
    this.currentMemberArrived = false,
    this.arrivedMemberCount = 0,
    this.memberCount = 0,
    this.waypointPlans = const [],
    this.currentDwellS = 0,
    this.minimumDepartureAt,
    this.waypointMetadata = const [],
  });

  final String rideId;
  final String joinCode;
  final String memberId;
  final String role;
  final String rideStatus;
  final String originName;
  final String destinationName;
  final bool activeRouteAvailable;
  final List<List<double>> routePoints;
  final List<String> waypointNames;
  final int? routeVersion;
  final int? nextStopIndex;
  final String? routeProgressStatus;
  final bool currentMemberArrived;
  final int arrivedMemberCount;
  final int memberCount;
  final List<String> waypointPlans;
  final int currentDwellS;
  final String? minimumDepartureAt;
  final List<Map<String, Object?>> waypointMetadata;

  Map<String, Object?> toChannel() => {
    'rideId': rideId,
    'joinCode': joinCode,
    'memberId': memberId,
    'role': role,
    'rideStatus': rideStatus,
    'originName': originName,
    'destinationName': destinationName,
    'activeRouteAvailable': activeRouteAvailable,
    'routePoints': List<List<double>>.unmodifiable(
      routePoints.map(List<double>.unmodifiable),
    ),
    'waypointNames': List<String>.unmodifiable(waypointNames),
    'routeVersion': routeVersion,
    'nextStopIndex': nextStopIndex,
    'routeProgressStatus': routeProgressStatus,
    'currentMemberArrived': currentMemberArrived,
    'arrivedMemberCount': arrivedMemberCount,
    'memberCount': memberCount,
    if (waypointPlans.any((plan) => plan.isNotEmpty))
      'waypointPlans': waypointPlans,
    if (currentDwellS > 0) 'currentDwellS': currentDwellS,
    if (minimumDepartureAt != null) 'minimumDepartureAt': minimumDepartureAt,
    if (waypointPlans.any((plan) => plan.isNotEmpty))
      'waypointMetadata': waypointMetadata,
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
    this.hasProfileDisplayName = false,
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
      hasProfileDisplayName = false,
      phoneSetup = const CarPhoneSetupState.ready(),
      availableActions = const [];

  final int revision;
  final CarRuntimeStatus runtimeStatus;
  final CarAuthStatus authStatus;
  final CarRideStatus rideStatus;
  final CarRideState? ride;
  final CarOperationState? operation;
  final CarPreparedOperationState? preparedOperation;
  final bool hasProfileDisplayName;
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
    'hasProfileDisplayName': hasProfileDisplayName,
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
    this.data,
  });

  const CarRuntimeResponse.success({
    required String operationId,
    Map<String, Object?>? data,
  }) : this._(
         operationId: operationId,
         success: true,
         errorCode: null,
         retryable: false,
         data: data,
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
  final Map<String, Object?>? data;

  Map<String, Object?> toChannel() => {
    'protocolVersion': carRuntimeProtocolVersion,
    'operationId': operationId,
    'success': success,
    'errorCode': errorCode,
    'retryable': retryable,
    if (data != null) 'data': data,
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
