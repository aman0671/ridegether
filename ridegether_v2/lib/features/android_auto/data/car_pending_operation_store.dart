import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

final class CarPendingOperation {
  const CarPendingOperation({
    required this.operationId,
    required this.type,
    required this.requestHash,
    this.rideId,
    this.memberId,
  });

  final String operationId;
  final String type;
  final String requestHash;
  final String? rideId;
  final String? memberId;

  Map<String, Object?> toChannel() => {
    'operationId': operationId,
    'type': type,
    'requestHash': requestHash,
    'rideId': rideId,
    'memberId': memberId,
  };

  factory CarPendingOperation.fromChannel(Map<Object?, Object?> value) {
    final operationId = value['operationId'];
    final type = value['type'];
    final requestHash = value['requestHash'];
    final rideId = value['rideId'];
    final memberId = value['memberId'];
    if (operationId is! String ||
        type is! String ||
        requestHash is! String ||
        (rideId != null && rideId is! String) ||
        (memberId != null && memberId is! String)) {
      throw const FormatException('Invalid pending car operation');
    }
    return CarPendingOperation(
      operationId: operationId,
      type: type,
      requestHash: requestHash,
      rideId: rideId as String?,
      memberId: memberId as String?,
    );
  }
}

abstract interface class CarPendingOperationStore {
  Future<List<CarPendingOperation>> readAll();
  Future<void> upsert(CarPendingOperation operation);
  Future<void> remove(String operationId);
}

final class MemoryCarPendingOperationStore implements CarPendingOperationStore {
  final Map<String, CarPendingOperation> _operations = {};

  @override
  Future<List<CarPendingOperation>> readAll() async =>
      List.unmodifiable(_operations.values);

  @override
  Future<void> upsert(CarPendingOperation operation) async {
    _operations[operation.operationId] = operation;
  }

  @override
  Future<void> remove(String operationId) async {
    _operations.remove(operationId);
  }

  List<Map<String, Object?>> debugChannelValues() =>
      _operations.values.map((operation) => operation.toChannel()).toList();
}

final class SharedPreferencesCarPendingOperationStore
    implements CarPendingOperationStore {
  SharedPreferencesCarPendingOperationStore(this._preferences);

  static const _key = 'android_auto.pending_operations.v1';
  final SharedPreferences _preferences;

  @override
  Future<List<CarPendingOperation>> readAll() async {
    final encoded = _preferences.getString(_key);
    if (encoded == null) return const [];
    try {
      final decoded = jsonDecode(encoded);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map(CarPendingOperation.fromChannel)
          .toList(growable: false);
    } on FormatException {
      return const [];
    }
  }

  @override
  Future<void> upsert(CarPendingOperation operation) async {
    final operations = {
      for (final pending in await readAll()) pending.operationId: pending,
      operation.operationId: operation,
    };
    await _write(operations.values);
  }

  @override
  Future<void> remove(String operationId) async {
    final operations = {
      for (final pending in await readAll()) pending.operationId: pending,
    }..remove(operationId);
    await _write(operations.values);
  }

  Future<void> _write(Iterable<CarPendingOperation> operations) async {
    await _preferences.setString(
      _key,
      jsonEncode(operations.map((operation) => operation.toChannel()).toList()),
    );
  }
}
