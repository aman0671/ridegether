import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/android_auto/application/car_ride_coordinator.dart';
import 'package:ridegether_v2/features/android_auto/domain/car_runtime_contract.dart';
import 'package:ridegether_v2/features/android_auto/infrastructure/android_car_runtime_channel.dart';

const _operationId = '123e4567-e89b-42d3-a456-426614174000';
const _codec = StandardMethodCodec();
const _stateChannel = MethodChannel(AndroidCarRuntimeChannel.stateChannelName);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late TestDefaultBinaryMessenger messenger;
  late _Endpoint endpoint;
  late AndroidCarRuntimeChannel channel;
  late List<MethodCall> outbound;

  setUp(() {
    messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    endpoint = _Endpoint();
    channel = AndroidCarRuntimeChannel(binaryMessenger: messenger);
    outbound = [];
    messenger.setMockMethodCallHandler(_stateChannel, (call) async {
      outbound.add(call);
      return null;
    });
  });

  tearDown(() async {
    await channel.detach();
    messenger.setMockMethodCallHandler(_stateChannel, null);
  });

  test('cold getSnapshot returns the starting snapshot', () async {
    channel.attach(endpoint);

    final result = await _invokeDart(messenger, 'getSnapshot', {
      'protocolVersion': 3,
    }) as Map<Object?, Object?>;

    expect(result['runtimeStatus'], 'starting');
    expect(result['protocolVersion'], 3);
  });

  test('execute acknowledges the UUID and pushes later snapshots', () async {
    channel.attach(endpoint);
    outbound.clear();

    final result = await _invokeDart(
      messenger,
      'execute',
      _confirmArguments(),
    ) as Map<Object?, Object?>;

    expect(result['success'], isTrue);
    expect(result['operationId'], _operationId);
    expect(result['data'], {
      'items': [
        {'id': 'selection-1', 'title': 'Destination'},
      ],
    });
    expect(outbound, isNotEmpty);
    expect(outbound.every((call) => call.method == 'snapshotChanged'), isTrue);
    for (final call in outbound) {
      _expectNoSensitiveMaterial(call.arguments);
    }
  });

  test(
    'reattach replaces its subscription instead of duplicating pushes',
    () async {
      channel.attach(endpoint);
      channel.attach(endpoint);
      outbound.clear();

      await _invokeDart(messenger, 'execute', _confirmArguments());

      final revisions = outbound
          .map((call) => (call.arguments as Map)['revision'])
          .toList();
      expect(revisions.toSet(), hasLength(revisions.length));
    },
  );

  test('detach stops snapshot delivery', () async {
    channel.attach(endpoint);
    await channel.detach();
    outbound.clear();

    endpoint.publish();
    await Future<void>.delayed(Duration.zero);

    expect(outbound, isEmpty);
  });

  test('unsupported protocol and methods return stable safe errors', () async {
    channel.attach(endpoint);

    await expectLater(
      _invokeDart(messenger, 'getSnapshot', {'protocolVersion': 1}),
      throwsA(
        isA<PlatformException>().having(
          (error) => error.code,
          'code',
          'unsupported_protocol',
        ),
      ),
    );
    await expectLater(
      _invokeDart(messenger, 'unknown', {'protocolVersion': 3}),
      throwsA(
        isA<PlatformException>().having(
          (error) => error.code,
          'code',
          'unsupported_command',
        ),
      ),
    );
  });
}

Future<Object?> _invokeDart(
  TestDefaultBinaryMessenger messenger,
  String method,
  Object? arguments,
) async {
  final response = Completer<ByteData?>();
  await messenger.handlePlatformMessage(
    AndroidCarRuntimeChannel.commandChannelName,
    _codec.encodeMethodCall(MethodCall(method, arguments)),
    response.complete,
  );
  final envelope = await response.future;
  return _codec.decodeEnvelope(envelope!);
}

Map<String, Object?> _confirmArguments() => {
  'protocolVersion': 3,
  'operationId': _operationId,
  'type': 'confirmPreparedOperation',
  'payload': {'handoffId': 'handoff-1', 'draftRevision': 1},
};

void _expectNoSensitiveMaterial(Object? value) {
  const forbidden = [
    'token',
    'authorization',
    'session',
    'password',
    'secret',
    'credential',
  ];
  if (value is Map) {
    for (final entry in value.entries) {
      final key = entry.key.toString().toLowerCase();
      expect(forbidden.any(key.contains), isFalse);
      _expectNoSensitiveMaterial(entry.value);
    }
  } else if (value is Iterable) {
    for (final item in value) {
      _expectNoSensitiveMaterial(item);
    }
  } else if (value is String) {
    final normalized = value.toLowerCase();
    expect(forbidden.any(normalized.contains), isFalse);
  }
}

final class _Endpoint implements CarRuntimeEndpoint {
  final controller = StreamController<CarRuntimeSnapshot>.broadcast(sync: true);
  var current = const CarRuntimeSnapshot.initial();

  @override
  CarRuntimeSnapshot get snapshot => current;

  @override
  Stream<CarRuntimeSnapshot> get snapshots => controller.stream;

  @override
  Future<CarRuntimeResponse> execute(CarRuntimeCommand command) async {
    publish();
    return CarRuntimeResponse.success(
      operationId: command.operationId,
      data: const {
        'items': [
          {'id': 'selection-1', 'title': 'Destination'},
        ],
      },
    );
  }

  void publish() {
    current = CarRuntimeSnapshot(
      revision: current.revision + 1,
      runtimeStatus: CarRuntimeStatus.ready,
      authStatus: CarAuthStatus.anonymous,
      rideStatus: CarRideStatus.none,
      ride: null,
      operation: null,
      preparedOperation: null,
      phoneSetup: const CarPhoneSetupState.ready(),
      availableActions: const [],
    );
    controller.add(current);
  }
}
