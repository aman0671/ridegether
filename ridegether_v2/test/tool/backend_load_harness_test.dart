import 'dart:io';

import '../../tool/backend_load_harness.dart';

void main() {
  final activeProfile = LoadProfile(
    riders: 7,
    duration: Duration(hours: 1),
    phase: LoadPhase.active,
  );
  final expected = activeProfile.expectedWorkload;
  _expectEqual(expected.positionPublishes, 10080, 'position publishes');
  _expectEqual(
    expected.peerPositionDeliveries,
    60480,
    'peer position deliveries',
  );
  _expectEqual(
    expected.persistedLocationWrites,
    2100,
    'persisted location writes',
  );
  _expectEqual(expected.statePolls, 1260, 'active state polls');
  _expectEqual(
    expected.channelReconnects,
    84,
    'five-minute channel reconnects',
  );

  final waitingProfile = LoadProfile(
    riders: 5,
    duration: Duration(minutes: 30),
    phase: LoadPhase.waiting,
  );
  _expectEqual(
    waitingProfile.expectedWorkload.statePolls,
    3000,
    'waiting state polls',
  );

  var rejectedOneRider = false;
  try {
    LoadProfile(
      riders: 1,
      duration: const Duration(minutes: 1),
      phase: LoadPhase.active,
    );
  } on ArgumentError {
    rejectedOneRider = true;
  }
  _expectEqual(rejectedOneRider, true, 'one-rider profile rejection');

  final config = LoadHarnessConfig.parse(
    const ['--riders=2', '--duration-seconds=10', '--phase=active'],
    environment: const {
      'RG_LOAD_SUPABASE_URL': 'http://127.0.0.1:54321',
      'RG_LOAD_ANON_KEY': 'test-anon-value',
      'RG_LOAD_SERVICE_ROLE_KEY': 'test-service-value',
    },
  );
  _expectEqual(config.profile.riders, 2, 'parsed rider count');
  _expectEqual(
    config.profile.duration,
    const Duration(seconds: 10),
    'parsed duration',
  );
  final safeSummary = config.safeSummary.toString();
  _expectEqual(
    safeSummary.contains('test-anon-value'),
    false,
    'anon key redaction',
  );
  _expectEqual(
    safeSummary.contains('test-service-value'),
    false,
    'service key redaction',
  );

  var rejectedRemoteTarget = false;
  try {
    LoadHarnessConfig.parse(
      const ['--riders=2', '--duration-seconds=10', '--phase=active'],
      environment: const {
        'RG_LOAD_SUPABASE_URL': 'https://production.example.invalid',
        'RG_LOAD_ANON_KEY': 'test-anon-value',
        'RG_LOAD_SERVICE_ROLE_KEY': 'test-service-value',
      },
    );
  } on StateError {
    rejectedRemoteTarget = true;
  }
  _expectEqual(
    rejectedRemoteTarget,
    true,
    'remote target requires an explicit isolated override',
  );

  final firstOperationId = newOperationId();
  final secondOperationId = newOperationId();
  _expectEqual(
    RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    ).hasMatch(firstOperationId),
    true,
    'UUIDv4 operation ID',
  );
  _expectEqual(
    firstOperationId == secondOperationId,
    false,
    'unique operation IDs',
  );

  final deliveryResult = LoadRunResult(config: config);
  deliveryResult.recordPositionDelivery({
    'loadSentAtMicros': 1000000,
    'memberId': firstOperationId,
  }, receivedAtMicros: 1002500);
  _expectEqual(
    deliveryResult.peerPositionDeliveries,
    1,
    'position delivery count',
  );
  _expectEqual(
    deliveryResult.operations['realtime_delivery']!.toJson()['p95Ms'],
    2,
    'position delivery p95 latency',
  );
  _expectEqual(
    deliveryResult.peerPositionPayloadBytes > 0,
    true,
    'position delivery payload bytes',
  );
  final classifiedMetric = OperationMetrics()
    ..record(
      const Duration(milliseconds: 5),
      succeeded: false,
      failureKind: 'channel:error',
    );
  _expectEqual(
    (classifiedMetric.toJson()['failureKinds'] as Map)['channel:error'],
    1,
    'failure classification',
  );

  stdout.writeln('backend_load_harness_test: PASS');
}

void _expectEqual(Object? actual, Object? expected, String label) {
  if (actual != expected) {
    throw StateError('$label: expected $expected, got $actual');
  }
}
