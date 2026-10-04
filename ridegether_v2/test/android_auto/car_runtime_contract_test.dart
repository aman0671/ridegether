import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/android_auto/domain/car_runtime_contract.dart';

const _operationId = '123e4567-e89b-42d3-a456-426614174000';

void main() {
  group('CarRuntimeCommand', () {
    test(
      'decodes a supported command and preserves the native operation ID',
      () {
        final command = CarRuntimeCommand.fromChannel({
          'protocolVersion': 2,
          'operationId': _operationId,
          'type': 'confirmPreparedOperation',
          'payload': {'handoffId': 'handoff-1', 'draftRevision': 3},
        });

        expect(command.operationId, _operationId);
        expect(command.type, CarRuntimeCommandType.confirmPreparedOperation);
        expect(command.payload, {'handoffId': 'handoff-1', 'draftRevision': 3});

        final response = CarRuntimeResponse.success(
          operationId: command.operationId,
        ).toChannel();
        expect(response['operationId'], _operationId);
      },
    );

    test('rejects a missing or unsupported protocol version', () {
      final missingProtocol = <String, Object?>{
        'operationId': _operationId,
        'type': 'createRide',
        'payload': <String, Object?>{},
      };
      expect(
        () => CarRuntimeCommand.fromChannel(missingProtocol),
        throwsA(
          isA<CarRuntimeContractException>().having(
            (error) => error.code,
            'code',
            'unsupported_protocol',
          ),
        ),
      );

      for (final value in <Object>[0, 1, '2']) {
        expect(
          () => CarRuntimeCommand.fromChannel({
            'protocolVersion': value,
            'operationId': _operationId,
            'type': 'confirmPreparedOperation',
            'payload': <String, Object?>{},
          }),
          throwsA(
            isA<CarRuntimeContractException>().having(
              (error) => error.code,
              'code',
              'unsupported_protocol',
            ),
          ),
        );
      }
    });

    test('rejects malformed operation IDs', () {
      expect(
        () => CarRuntimeCommand.fromChannel({
          'protocolVersion': 2,
          'operationId': 'not-a-uuid',
          'type': 'startRide',
          'payload': {'rideId': 'ride-1'},
        }),
        throwsA(
          isA<CarRuntimeContractException>().having(
            (error) => error.code,
            'code',
            'invalid_payload',
          ),
        ),
      );
    });

    test('accepts typed Start recovery without a handoff payload', () {
      final command = CarRuntimeCommand.fromChannel({
        'protocolVersion': 2,
        'operationId': _operationId,
        'type': 'resolveOperation',
        'payload': <String, Object?>{},
      });

      expect(command.type, CarRuntimeCommandType.resolveOperation);
      expect(command.payload, isEmpty);
    });

    test('rejects unsupported commands and non-map payloads', () {
      expect(
        () => CarRuntimeCommand.fromChannel({
          'protocolVersion': 2,
          'operationId': _operationId,
          'type': 'deleteAccount',
          'payload': <String, Object?>{},
        }),
        throwsA(
          isA<CarRuntimeContractException>().having(
            (error) => error.code,
            'code',
            'unsupported_command',
          ),
        ),
      );
      expect(
        () => CarRuntimeCommand.fromChannel({
          'protocolVersion': 2,
          'operationId': _operationId,
          'type': 'startRide',
          'payload': 'invalid',
        }),
        throwsA(
          isA<CarRuntimeContractException>().having(
            (error) => error.code,
            'code',
            'invalid_payload',
          ),
        ),
      );
    });

    test('rejects direct Create Join and route-selection payloads', () {
      for (final type in ['createRide', 'joinRide', 'selectRoute']) {
        expect(
          () => CarRuntimeCommand.fromChannel({
            'protocolVersion': 2,
            'operationId': _operationId,
            'type': type,
            'payload': {
              'displayName': 'Rider',
              'joinCode': 'ABCD-1234',
              'originLat': 1.0,
              'encodedPolyline': 'encoded',
              'routeToken': 'route-token',
            },
          }),
          throwsA(
            isA<CarRuntimeContractException>().having(
              (error) => error.code,
              'code',
              'unsupported_command',
            ),
          ),
        );
      }
    });

    test('rejects extra or sensitive fields recursively', () {
      expect(
        () => CarRuntimeCommand.fromChannel({
          'protocolVersion': 2,
          'operationId': _operationId,
          'type': 'confirmPreparedOperation',
          'payload': {
            'handoffId': 'handoff-1',
            'draftRevision': 3,
            'nested': {'accessToken': 'forbidden'},
          },
        }),
        throwsA(
          isA<CarRuntimeContractException>().having(
            (error) => error.code,
            'code',
            'invalid_payload',
          ),
        ),
      );
    });
  });

  test('snapshot serializes the approved protocol exactly', () {
    final snapshot = CarRuntimeSnapshot(
      revision: 7,
      runtimeStatus: CarRuntimeStatus.ready,
      authStatus: CarAuthStatus.linked,
      rideStatus: CarRideStatus.active,
      ride: const CarRideState(
        rideId: 'ride-1',
        joinCode: 'ABC123',
        memberId: 'member-1',
        role: 'leader',
        rideStatus: 'active',
        originName: 'Origin',
        destinationName: 'Destination',
        activeRouteAvailable: true,
      ),
      operation: const CarOperationState(
        operationId: _operationId,
        type: 'createRide',
        status: CarOperationStatus.succeeded,
        errorCode: null,
        retryable: false,
      ),
      preparedOperation: const CarPreparedOperationState(
        handoffId: 'handoff-1',
        draftRevision: 3,
        kind: 'create',
        state: 'carReady',
        expiresAt: '2026-09-30T10:15:00.000Z',
        title: 'Create ride',
        primaryText: 'Origin to Destination',
        secondaryText: '10 min',
        rideStatus: null,
        executionOperationId: null,
        executionType: null,
        executionStatus: null,
        errorCode: null,
        retryable: false,
      ),
      phoneSetup: const CarPhoneSetupState(
        required: true,
        reasons: ['backgroundLocation'],
      ),
      availableActions: const ['getSnapshot'],
    );

    expect(snapshot.toChannel(), {
      'protocolVersion': 2,
      'revision': 7,
      'runtimeStatus': 'ready',
      'authStatus': 'linked',
      'rideStatus': 'active',
      'ride': {
        'rideId': 'ride-1',
        'joinCode': 'ABC123',
        'memberId': 'member-1',
        'role': 'leader',
        'rideStatus': 'active',
        'originName': 'Origin',
        'destinationName': 'Destination',
        'activeRouteAvailable': true,
      },
      'operation': {
        'operationId': _operationId,
        'type': 'createRide',
        'status': 'succeeded',
        'errorCode': null,
        'retryable': false,
      },
      'preparedOperation': {
        'handoffId': 'handoff-1',
        'draftRevision': 3,
        'kind': 'create',
        'state': 'carReady',
        'expiresAt': '2026-09-30T10:15:00.000Z',
        'summary': {
          'title': 'Create ride',
          'primaryText': 'Origin to Destination',
          'secondaryText': '10 min',
          'rideStatus': null,
        },
        'execution': null,
        'errorCode': null,
        'retryable': false,
      },
      'phoneSetup': {
        'required': true,
        'reasons': ['backgroundLocation'],
        'message': 'Complete setup on phone',
      },
      'availableActions': ['getSnapshot'],
    });
  });

  test(
    'serialized channel values never contain authentication material keys',
    () {
      final values = <Object?>[
        CarRuntimeSnapshot.initial().toChannel(),
        CarRuntimeResponse.failure(
          operationId: _operationId,
          errorCode: 'runtime_unavailable',
          retryable: true,
        ).toChannel(),
      ];

      for (final value in values) {
        _expectNoSensitiveKeys(value);
      }
    },
  );
}

void _expectNoSensitiveKeys(Object? value) {
  const forbidden = <String>{
    'token',
    'authorization',
    'session',
    'password',
    'secret',
    'credential',
  };
  if (value is Map) {
    for (final entry in value.entries) {
      final key = entry.key.toString().toLowerCase();
      expect(forbidden.any(key.contains), isFalse, reason: 'unsafe key: $key');
      _expectNoSensitiveKeys(entry.value);
    }
  } else if (value is Iterable) {
    for (final item in value) {
      _expectNoSensitiveKeys(item);
    }
  }
}
