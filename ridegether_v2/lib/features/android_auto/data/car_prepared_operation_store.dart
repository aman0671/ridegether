import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../domain/car_prepared_operation.dart';

abstract interface class CarPreparedOperationStore {
  Future<CarPreparedOperationRecord?> read();
  Future<void> write(CarPreparedOperationRecord record);
  Future<void> clear();
}

final class MemoryCarPreparedOperationStore
    implements CarPreparedOperationStore {
  CarPreparedOperationRecord? value;

  @override
  Future<CarPreparedOperationRecord?> read() async => value;

  @override
  Future<void> write(CarPreparedOperationRecord record) async => value = record;

  @override
  Future<void> clear() async => value = null;
}

final class SharedPreferencesCarPreparedOperationStore
    implements CarPreparedOperationStore {
  SharedPreferencesCarPreparedOperationStore(this._preferences);

  static const key = 'android_auto.prepared_operation.v1';
  static const _legacyKey = 'android_auto.pending_operations.v1';
  final SharedPreferences _preferences;

  @override
  Future<CarPreparedOperationRecord?> read() async {
    final encoded = _preferences.getString(key);
    if (encoded != null) {
      try {
        final decoded = jsonDecode(encoded);
        if (decoded is Map) {
          return CarPreparedOperationRecord.fromJson(decoded);
        }
      } on FormatException {
        return null;
      }
      return null;
    }
    return _migrateLegacy();
  }

  Future<CarPreparedOperationRecord?> _migrateLegacy() async {
    final encoded = _preferences.getString(_legacyKey);
    if (encoded == null) return null;
    try {
      final decoded = jsonDecode(encoded);
      if (decoded is! List || decoded.isEmpty || decoded.first is! Map) {
        return null;
      }
      final raw = decoded.first as Map;
      final type = raw['type'];
      final operationType = switch (type) {
        'createRide' => CarExecutionType.create,
        'joinRide' => CarExecutionType.join,
        'startRide' => CarExecutionType.start,
        _ => throw const FormatException('Unknown legacy operation'),
      };
      final record = CarPreparedOperationRecord(
        execution: CarExecutionState(
          operationId: raw['operationId'] as String,
          operationType: operationType,
          requestHash: raw['requestHash'] as String,
          status: CarExecutionStatus.retryableFailure,
          errorCode: 'recovery_required',
          retryable: true,
          rideId: raw['rideId'] as String?,
          memberId: raw['memberId'] as String?,
        ),
      );
      await write(record);
      await _preferences.remove(_legacyKey);
      return record;
    } on Object {
      return null;
    }
  }

  @override
  Future<void> write(CarPreparedOperationRecord record) =>
      _preferences.setString(key, jsonEncode(record.toJson()));

  @override
  Future<void> clear() async {
    await _preferences.remove(key);
  }
}
