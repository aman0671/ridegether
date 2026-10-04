import 'dart:async';

import 'package:flutter/services.dart';

import '../application/car_ride_coordinator.dart';
import '../domain/car_runtime_contract.dart';

final class AndroidCarRuntimeChannel {
  AndroidCarRuntimeChannel({BinaryMessenger? binaryMessenger})
    : _commandChannel = MethodChannel(
        commandChannelName,
        const StandardMethodCodec(),
        binaryMessenger,
      ),
      _stateChannel = MethodChannel(
        stateChannelName,
        const StandardMethodCodec(),
        binaryMessenger,
      );

  static const commandChannelName =
      'app.ridegether.mobile/car_runtime_commands';
  static const stateChannelName = 'app.ridegether.mobile/car_runtime_state';

  final MethodChannel _commandChannel;
  final MethodChannel _stateChannel;
  StreamSubscription<CarRuntimeSnapshot>? _snapshotSubscription;
  CarRuntimeEndpoint? _endpoint;

  void attach(CarRuntimeEndpoint endpoint) {
    unawaited(_snapshotSubscription?.cancel());
    _endpoint = endpoint;
    _commandChannel.setMethodCallHandler(_handleMethodCall);
    _snapshotSubscription = endpoint.snapshots.listen(
      (snapshot) => unawaited(_publish(snapshot)),
    );
    unawaited(_publish(endpoint.snapshot));
  }

  Future<void> detach() async {
    _endpoint = null;
    await _snapshotSubscription?.cancel();
    _snapshotSubscription = null;
    _commandChannel.setMethodCallHandler(null);
  }

  Future<Object?> _handleMethodCall(MethodCall call) async {
    final endpoint = _endpoint;
    if (endpoint == null) {
      throw PlatformException(code: 'runtime_unavailable');
    }
    try {
      switch (call.method) {
        case 'getSnapshot':
          _validateProtocol(call.arguments);
          return endpoint.snapshot.toChannel();
        case 'execute':
          final command = CarRuntimeCommand.fromChannel(call.arguments);
          return (await endpoint.execute(command)).toChannel();
        default:
          throw PlatformException(code: 'unsupported_command');
      }
    } on CarRuntimeContractException catch (error) {
      throw PlatformException(code: error.code);
    } on PlatformException {
      rethrow;
    } on Object {
      throw PlatformException(code: 'runtime_unavailable');
    }
  }

  void _validateProtocol(Object? arguments) {
    if (arguments is! Map ||
        arguments['protocolVersion'] != carRuntimeProtocolVersion) {
      throw const CarRuntimeContractException('unsupported_protocol');
    }
  }

  Future<void> _publish(CarRuntimeSnapshot snapshot) async {
    try {
      await _stateChannel.invokeMethod<void>(
        'snapshotChanged',
        snapshot.toChannel(),
      );
    } on MissingPluginException {
      // Native bridge is not attached yet.
    } on PlatformException {
      // A detached car host must not affect the application runtime.
    }
  }
}
