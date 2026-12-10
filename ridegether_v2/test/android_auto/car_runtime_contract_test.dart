import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/android_auto/domain/car_runtime_contract.dart';

const _operationId = '123e4567-e89b-42d3-a456-426614174000';

void main() {
  group('CarRuntimeCommand', () {
    test(
      'decodes a supported command and preserves the native operation ID',
      () {
        final command = CarRuntimeCommand.fromChannel({
          'protocolVersion': 3,
          'operationId': _operationId,
          'type': 'confirmPreparedOperation',
          'payload': {'handoffId': 'handoff-1', 'draftRevision': 3},
        });

        expect(command.operationId, _operationId);
        expect(command.type, CarRuntimeCommandType.confirmPreparedOperation);
        expect(command.payload, {'handoffId': 'handoff-1', 'draftRevision': 3});

        final response = CarRuntimeResponse.success(
          operationId: command.operationId,
          data: const {
            'items': ['one'],
          },
        ).toChannel();
        expect(response['operationId'], _operationId);
        expect(response['data'], {
          'items': ['one'],
        });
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
          'protocolVersion': 3,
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
        'protocolVersion': 3,
        'operationId': _operationId,
        'type': 'resolveOperation',
        'payload': <String, Object?>{},
      });

      expect(command.type, CarRuntimeCommandType.resolveOperation);
      expect(command.payload, isEmpty);
    });

    test('accepts typed car search and preview commands', () {
      final search = CarRuntimeCommand.fromChannel({
        'protocolVersion': 3,
        'operationId': _operationId,
        'type': 'searchPlaces',
        'payload': {'query': 'Mountain View'},
      });
      final join = CarRuntimeCommand.fromChannel({
        'protocolVersion': 3,
        'operationId': _operationId,
        'type': 'previewJoin',
        'payload': {'code': 'ABCD1234', 'displayName': 'Rider'},
      });
      final recent = CarRuntimeCommand.fromChannel({
        'protocolVersion': 3,
        'operationId': _operationId,
        'type': 'recentDestinations',
        'payload': <String, Object?>{},
      });
      final activePreview = CarRuntimeCommand.fromChannel({
        'protocolVersion': 3,
        'operationId': _operationId,
        'type': 'previewActiveRoute',
        'payload': <String, Object?>{},
      });
      final joinQr = CarRuntimeCommand.fromChannel({
        'protocolVersion': 3,
        'operationId': _operationId,
        'type': 'getJoinQr',
        'payload': <String, Object?>{},
      });
      final activeReplacement = CarRuntimeCommand.fromChannel({
        'protocolVersion': 3,
        'operationId': _operationId,
        'type': 'replaceActiveRoute',
        'payload': {'selectionId': 'route-selection'},
      });
      final activeDestinationPreview = CarRuntimeCommand.fromChannel({
        'protocolVersion': 3,
        'operationId': _operationId,
        'type': 'previewActiveRouteForDestination',
        'payload': {'selectionId': 'place-selection'},
      });
      final updateStop = CarRuntimeCommand.fromChannel({
        'protocolVersion': 3,
        'operationId': '123e4567-e89b-42d3-a456-426614174341',
        'type': 'updateRouteProgress',
        'payload': {'action': 'resume', 'routeVersion': 4, 'stopIndex': 1},
      });

      expect(search.type, CarRuntimeCommandType.searchPlaces);
      expect(join.type, CarRuntimeCommandType.previewJoin);
      expect(recent.type, CarRuntimeCommandType.recentDestinations);
      expect(activePreview.type, CarRuntimeCommandType.previewActiveRoute);
      expect(activeReplacement.type, CarRuntimeCommandType.replaceActiveRoute);
      expect(
        activeDestinationPreview.type,
        CarRuntimeCommandType.previewActiveRouteForDestination,
      );
      expect(updateStop.type, CarRuntimeCommandType.updateRouteProgress);
      expect(joinQr.type, CarRuntimeCommandType.getJoinQr);
    });

    test('route progress commands reject unbounded or unsupported actions', () {
      for (final payload in [
        {'action': 'arrive', 'routeVersion': 1, 'stopIndex': 0},
        {'action': 'skip', 'routeVersion': 0, 'stopIndex': 0},
        {'action': 'resume', 'routeVersion': 1, 'stopIndex': -1},
        {'action': 'skip', 'routeVersion': 1.5, 'stopIndex': 0},
      ]) {
        expect(
          () => CarRuntimeCommand.fromChannel({
            'protocolVersion': 3,
            'operationId': _operationId,
            'type': 'updateRouteProgress',
            'payload': payload,
          }),
          throwsA(isA<CarRuntimeContractException>()),
        );
      }
    });

    test('stop plan edits are bounded and cannot inject target or authority fields', () {
      final valid = <String, Object?>{
        'action': 'plan',
        'routeVersion': 1,
        'stopIndex': 0,
        'category': 'fuel',
        'dwellS': 300,
        'notes': 'Pump 2',
      };
      CarRuntimeCommand parse(Map<String, Object?> payload) =>
          CarRuntimeCommand.fromChannel({
            'protocolVersion': 3,
            'operationId': _operationId,
            'type': 'previewWaitingRouteEdit',
            'payload': payload,
          });
      expect(parse(valid).payload['dwellS'], 300);
      for (final payload in [
        {...valid, 'category': 'sos'},
        {...valid, 'category': null},
        {...valid, 'dwellS': -1},
        {...valid, 'dwellS': 7201},
        {...valid, 'dwellS': 1.5},
        {...valid, 'notes': 'x' * 161},
        {...valid, 'notes': null},
        {...valid, 'lat': 12.0},
        {...valid, 'role': 'leader'},
      ]) {
        expect(
          () => parse(payload),
          throwsA(isA<CarRuntimeContractException>()),
        );
      }
    });

    test('active stop edits require a bounded versioned plan or removal', () {
      final valid = <String, Object?>{
        'action': 'plan',
        'routeVersion': 4,
        'stopIndex': 1,
        'category': 'rest',
        'dwellS': 600,
        'notes': 'Meet at exit',
      };
      CarRuntimeCommand parse(Map<String, Object?> payload) =>
          CarRuntimeCommand.fromChannel({
            'protocolVersion': 3,
            'operationId': _operationId,
            'type': 'previewActiveStopPlanEdit',
            'payload': payload,
          });
      expect(
        parse(valid).type,
        CarRuntimeCommandType.previewActiveStopPlanEdit,
      );
      expect(
        parse({'action': 'remove', 'routeVersion': 4, 'stopIndex': 1})
            .payload['action'],
        'remove',
      );
      for (final payload in [
        {...valid, 'routeVersion': 0},
        {...valid, 'stopIndex': 8},
        {...valid, 'category': 'sos'},
        {...valid, 'dwellS': 7201},
        {...valid, 'notes': 'x' * 161},
        {...valid, 'lat': 12.0},
        {'action': 'skip', 'routeVersion': 4, 'stopIndex': 1},
      ]) {
        expect(
          () => parse(payload),
          throwsA(isA<CarRuntimeContractException>()),
        );
      }
    });

    test('rejects oversized searches and malformed join input', () {
      for (final payload in [
        {'query': List<String>.filled(101, 'x').join()},
        {'code': 'ABCD-1234', 'displayName': 'Rider'},
        {'code': 'ABCD1234', 'displayName': 'x' * 33},
      ]) {
        final type = payload.containsKey('query')
            ? 'searchPlaces'
            : 'previewJoin';
        expect(
          () => CarRuntimeCommand.fromChannel({
            'protocolVersion': 3,
            'operationId': _operationId,
            'type': type,
            'payload': payload,
          }),
          throwsA(isA<CarRuntimeContractException>()),
        );
      }
    });

    test('rejects unsupported commands and non-map payloads', () {
      expect(
        () => CarRuntimeCommand.fromChannel({
          'protocolVersion': 3,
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
          'protocolVersion': 3,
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

    test(
      'rejects legacy Create Join and sensitive route-selection payloads',
      () {
        for (final type in ['createRide', 'joinRide', 'selectRoute']) {
          expect(
            () => CarRuntimeCommand.fromChannel({
              'protocolVersion': 3,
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
                type == 'selectRoute'
                    ? 'invalid_payload'
                    : 'unsupported_command',
              ),
            ),
          );
        }
      },
    );

    test('rejects extra or sensitive fields recursively', () {
      expect(
        () => CarRuntimeCommand.fromChannel({
          'protocolVersion': 3,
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
      hasProfileDisplayName: true,
      availableActions: const ['getSnapshot'],
    );

    expect(snapshot.toChannel(), {
      'protocolVersion': 3,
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
        'routePoints': <List<double>>[],
        'waypointNames': <String>[],
        'routeVersion': null,
        'nextStopIndex': null,
        'routeProgressStatus': null,
        'currentMemberArrived': false,
        'arrivedMemberCount': 0,
        'memberCount': 0,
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
      'hasProfileDisplayName': true,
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
