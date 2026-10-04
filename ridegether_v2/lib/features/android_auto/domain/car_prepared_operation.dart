import 'package:flutter/foundation.dart';

enum PreparedOperationKind { create, join }

enum CarHandoffState {
  carReady,
  executing,
  retryableFailure,
  succeeded,
  cancelled,
  expired,
  invalidated,
}

enum CarExecutionType { create, join, start }

enum CarExecutionStatus { executing, retryableFailure, succeeded, failed }

@immutable
final class CarPreparedSummary {
  const CarPreparedSummary({
    required this.title,
    required this.primaryText,
    this.secondaryText,
    this.rideStatus,
  });

  final String title;
  final String primaryText;
  final String? secondaryText;
  final String? rideStatus;

  Map<String, Object?> toJson() => {
    'title': title,
    'primaryText': primaryText,
    'secondaryText': secondaryText,
    'rideStatus': rideStatus,
  };

  factory CarPreparedSummary.fromJson(Map<Object?, Object?> json) =>
      CarPreparedSummary(
        title: _string(json, 'title'),
        primaryText: _string(json, 'primaryText'),
        secondaryText: _nullableString(json, 'secondaryText'),
        rideStatus: _nullableString(json, 'rideStatus'),
      );

  @override
  bool operator ==(Object other) =>
      other is CarPreparedSummary &&
      title == other.title &&
      primaryText == other.primaryText &&
      secondaryText == other.secondaryText &&
      rideStatus == other.rideStatus;

  @override
  int get hashCode =>
      Object.hash(title, primaryText, secondaryText, rideStatus);
}

@immutable
final class ValidatedRideDraft {
  ValidatedRideDraft({
    required this.draftId,
    required this.revision,
    required this.kind,
    required this.userId,
    required Map<String, Object?> payload,
    required this.summary,
    required this.validatedAt,
  }) : payload = Map.unmodifiable(payload) {
    if (_containsForbiddenMaterial(payload)) {
      throw const FormatException('Prepared draft contains forbidden material');
    }
  }

  final String draftId;
  final int revision;
  final PreparedOperationKind kind;
  final String userId;
  final Map<String, Object?> payload;
  final CarPreparedSummary summary;
  final DateTime validatedAt;

  Map<String, Object?> toJson() => {
    'draftId': draftId,
    'revision': revision,
    'kind': kind.name,
    'userId': userId,
    'payload': payload,
    'summary': summary.toJson(),
    'validatedAt': validatedAt.toUtc().toIso8601String(),
  };

  factory ValidatedRideDraft.fromJson(Map<Object?, Object?> json) {
    final rawPayload = json['payload'];
    final rawSummary = json['summary'];
    if (rawPayload is! Map || rawSummary is! Map) {
      throw const FormatException('Invalid prepared draft');
    }
    return ValidatedRideDraft(
      draftId: _string(json, 'draftId'),
      revision: _int(json, 'revision'),
      kind: _enumValue(PreparedOperationKind.values, json['kind']),
      userId: _string(json, 'userId'),
      payload: _stringMap(rawPayload),
      summary: CarPreparedSummary.fromJson(rawSummary),
      validatedAt: _date(json, 'validatedAt'),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ValidatedRideDraft &&
      draftId == other.draftId &&
      revision == other.revision &&
      kind == other.kind &&
      userId == other.userId &&
      mapEquals(payload, other.payload) &&
      summary == other.summary &&
      validatedAt == other.validatedAt;

  @override
  int get hashCode => Object.hash(
    draftId,
    revision,
    kind,
    userId,
    Object.hashAll(payload.entries),
    summary,
    validatedAt,
  );
}

@immutable
final class CarHandoff {
  const CarHandoff({
    required this.handoffId,
    required this.draftId,
    required this.draftRevision,
    required this.state,
    required this.readyAt,
    required this.expiresAt,
  });

  final String handoffId;
  final String draftId;
  final int draftRevision;
  final CarHandoffState state;
  final DateTime readyAt;
  final DateTime expiresAt;

  Map<String, Object?> toJson() => {
    'handoffId': handoffId,
    'draftId': draftId,
    'draftRevision': draftRevision,
    'state': state.name,
    'readyAt': readyAt.toUtc().toIso8601String(),
    'expiresAt': expiresAt.toUtc().toIso8601String(),
  };

  factory CarHandoff.fromJson(Map<Object?, Object?> json) => CarHandoff(
    handoffId: _string(json, 'handoffId'),
    draftId: _string(json, 'draftId'),
    draftRevision: _int(json, 'draftRevision'),
    state: _enumValue(CarHandoffState.values, json['state']),
    readyAt: _date(json, 'readyAt'),
    expiresAt: _date(json, 'expiresAt'),
  );

  @override
  bool operator ==(Object other) =>
      other is CarHandoff &&
      handoffId == other.handoffId &&
      draftId == other.draftId &&
      draftRevision == other.draftRevision &&
      state == other.state &&
      readyAt == other.readyAt &&
      expiresAt == other.expiresAt;

  @override
  int get hashCode =>
      Object.hash(handoffId, draftId, draftRevision, state, readyAt, expiresAt);
}

@immutable
final class CarExecutionState {
  const CarExecutionState({
    required this.operationId,
    required this.operationType,
    required this.requestHash,
    required this.status,
    required this.errorCode,
    required this.retryable,
    this.rideId,
    this.memberId,
  });

  final String operationId;
  final CarExecutionType operationType;
  final String requestHash;
  final CarExecutionStatus status;
  final String? errorCode;
  final bool retryable;
  final String? rideId;
  final String? memberId;

  Map<String, Object?> toJson() => {
    'operationId': operationId,
    'operationType': operationType.name,
    'requestHash': requestHash,
    'status': status.name,
    'errorCode': errorCode,
    'retryable': retryable,
    'rideId': rideId,
    'memberId': memberId,
  };

  factory CarExecutionState.fromJson(Map<Object?, Object?> json) =>
      CarExecutionState(
        operationId: _string(json, 'operationId'),
        operationType: _enumValue(
          CarExecutionType.values,
          json['operationType'],
        ),
        requestHash: _string(json, 'requestHash'),
        status: _enumValue(CarExecutionStatus.values, json['status']),
        errorCode: _nullableString(json, 'errorCode'),
        retryable: _bool(json, 'retryable'),
        rideId: _nullableString(json, 'rideId'),
        memberId: _nullableString(json, 'memberId'),
      );

  @override
  bool operator ==(Object other) =>
      other is CarExecutionState &&
      operationId == other.operationId &&
      operationType == other.operationType &&
      requestHash == other.requestHash &&
      status == other.status &&
      errorCode == other.errorCode &&
      retryable == other.retryable &&
      rideId == other.rideId &&
      memberId == other.memberId;

  @override
  int get hashCode => Object.hash(
    operationId,
    operationType,
    requestHash,
    status,
    errorCode,
    retryable,
    rideId,
    memberId,
  );
}

@immutable
final class CarPreparedOperationRecord {
  const CarPreparedOperationRecord({this.draft, this.handoff, this.execution});

  static const schemaVersion = 1;
  final ValidatedRideDraft? draft;
  final CarHandoff? handoff;
  final CarExecutionState? execution;

  Map<String, Object?> toJson() => {
    'schemaVersion': schemaVersion,
    'draft': draft?.toJson(),
    'handoff': handoff?.toJson(),
    'execution': execution?.toJson(),
  };

  factory CarPreparedOperationRecord.fromJson(Map<Object?, Object?> json) {
    if (json['schemaVersion'] != schemaVersion) {
      throw const FormatException('Unsupported prepared operation schema');
    }
    return CarPreparedOperationRecord(
      draft: _optionalObject(json['draft'], ValidatedRideDraft.fromJson),
      handoff: _optionalObject(json['handoff'], CarHandoff.fromJson),
      execution: _optionalObject(json['execution'], CarExecutionState.fromJson),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CarPreparedOperationRecord &&
      draft == other.draft &&
      handoff == other.handoff &&
      execution == other.execution;

  @override
  int get hashCode => Object.hash(draft, handoff, execution);
}

T? _optionalObject<T>(Object? value, T Function(Map<Object?, Object?>) parse) {
  if (value == null) return null;
  if (value is! Map) throw const FormatException('Invalid object');
  return parse(value);
}

T _enumValue<T extends Enum>(List<T> values, Object? value) {
  if (value is! String) throw const FormatException('Invalid enum');
  return values.where((candidate) => candidate.name == value).singleOrNull ??
      (throw const FormatException('Invalid enum'));
}

String _string(Map<Object?, Object?> json, String key) {
  final value = json[key];
  if (value is! String || value.isEmpty) {
    throw const FormatException('Invalid string');
  }
  return value;
}

String? _nullableString(Map<Object?, Object?> json, String key) {
  final value = json[key];
  if (value == null) return null;
  if (value is! String) throw const FormatException('Invalid string');
  return value;
}

int _int(Map<Object?, Object?> json, String key) {
  final value = json[key];
  if (value is! int) throw const FormatException('Invalid integer');
  return value;
}

bool _bool(Map<Object?, Object?> json, String key) {
  final value = json[key];
  if (value is! bool) throw const FormatException('Invalid boolean');
  return value;
}

DateTime _date(Map<Object?, Object?> json, String key) {
  final value = json[key];
  if (value is! String) throw const FormatException('Invalid date');
  return DateTime.parse(value).toUtc();
}

Map<String, Object?> _stringMap(Map<Object?, Object?> value) {
  final result = <String, Object?>{};
  for (final entry in value.entries) {
    final key = entry.key;
    if (key is! String) throw const FormatException('Invalid map key');
    result[key] = _normalize(entry.value);
  }
  return result;
}

Object? _normalize(Object? value) {
  if (value == null || value is bool || value is num || value is String) {
    return value;
  }
  if (value is List) return value.map(_normalize).toList(growable: false);
  if (value is Map) return _stringMap(value);
  throw const FormatException('Invalid payload value');
}

const _forbiddenFragments = <String>[
  'accesstoken',
  'refreshtoken',
  'idtoken',
  'authorization',
  'password',
  'secret',
  'credential',
  'session',
];

bool _containsForbiddenMaterial(Object? value) => switch (value) {
  Map<Object?, Object?> map => map.entries.any(
    (entry) =>
        _forbiddenFragments.any(
          entry.key
              .toString()
              .toLowerCase()
              .replaceAll(RegExp(r'[_-]'), '')
              .contains,
        ) ||
        _containsForbiddenMaterial(entry.value),
  ),
  Iterable<Object?> values => values.any(_containsForbiddenMaterial),
  _ => false,
};
