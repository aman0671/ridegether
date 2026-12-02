import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

// The VM-only harness intentionally uses the pure-Dart package already pinned
// transitively by supabase_flutter, avoiding Flutter engine initialization.
// ignore: depend_on_referenced_packages
import 'package:supabase/supabase.dart';

enum LoadPhase { waiting, active }

final _secureRandom = Random.secure();

String newOperationId() {
  final bytes = List<int>.generate(16, (_) => _secureRandom.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((value) => value.toRadixString(16).padLeft(2, '0'));
  final value = hex.join();
  return '${value.substring(0, 8)}-${value.substring(8, 12)}-'
      '${value.substring(12, 16)}-${value.substring(16, 20)}-'
      '${value.substring(20)}';
}

final class ExpectedWorkload {
  const ExpectedWorkload({
    required this.positionPublishes,
    required this.peerPositionDeliveries,
    required this.persistedLocationWrites,
    required this.statePolls,
    required this.channelReconnects,
  });

  final int positionPublishes;
  final int peerPositionDeliveries;
  final int persistedLocationWrites;
  final int statePolls;
  final int channelReconnects;
}

final class LoadProfile {
  LoadProfile({
    required this.riders,
    required this.duration,
    required this.phase,
  }) {
    if (riders < 2) {
      throw ArgumentError.value(riders, 'riders', 'must be at least 2');
    }
    if (duration <= Duration.zero) {
      throw ArgumentError.value(duration, 'duration', 'must be positive');
    }
  }

  final int riders;
  final Duration duration;
  final LoadPhase phase;

  ExpectedWorkload get expectedWorkload {
    final positionPublishes =
        riders * _ticks(const Duration(milliseconds: 2500));
    return ExpectedWorkload(
      positionPublishes: positionPublishes,
      peerPositionDeliveries: positionPublishes * (riders - 1),
      persistedLocationWrites: riders * _ticks(const Duration(seconds: 12)),
      statePolls:
          riders *
          _ticks(
            phase == LoadPhase.waiting
                ? const Duration(seconds: 3)
                : const Duration(seconds: 20),
          ),
      channelReconnects: riders * _ticks(const Duration(minutes: 5)),
    );
  }

  int _ticks(Duration interval) =>
      duration.inMicroseconds ~/ interval.inMicroseconds;
}

final class LoadHarnessConfig {
  LoadHarnessConfig._({
    required this.profile,
    required this.supabaseUrl,
    required this.anonKey,
    required this.serviceRoleKey,
  });

  final LoadProfile profile;
  final String supabaseUrl;
  final String anonKey;
  final String serviceRoleKey;

  factory LoadHarnessConfig.parse(
    List<String> arguments, {
    required Map<String, String> environment,
  }) {
    final options = <String, String>{};
    for (final argument in arguments) {
      final match = RegExp(r'^--([a-z-]+)=(.+)$').firstMatch(argument);
      if (match == null) {
        throw FormatException('Unsupported argument: $argument');
      }
      options[match.group(1)!] = match.group(2)!;
    }

    final riders = int.tryParse(options['riders'] ?? '');
    final durationSeconds = int.tryParse(options['duration-seconds'] ?? '');
    final phase = switch (options['phase']) {
      'waiting' => LoadPhase.waiting,
      'active' => LoadPhase.active,
      _ => throw const FormatException('--phase must be waiting or active'),
    };
    if (riders == null || durationSeconds == null) {
      throw const FormatException(
        '--riders and --duration-seconds must be integers',
      );
    }

    String requireEnvironment(String name) {
      final value = environment[name]?.trim() ?? '';
      if (value.isEmpty) {
        throw StateError('Missing required environment variable $name');
      }
      return value;
    }

    final supabaseUrl = requireEnvironment('RG_LOAD_SUPABASE_URL');
    final target = Uri.tryParse(supabaseUrl);
    if (target == null || !target.hasScheme || target.host.isEmpty) {
      throw StateError('RG_LOAD_SUPABASE_URL must be an absolute URL');
    }
    final isLoopback =
        target.host == '127.0.0.1' ||
        target.host == 'localhost' ||
        target.host == '::1';
    final allowRemoteIsolated =
        environment['RG_LOAD_ALLOW_REMOTE_ISOLATED'] == 'true';
    if (!isLoopback && !allowRemoteIsolated) {
      throw StateError(
        'Remote targets require RG_LOAD_ALLOW_REMOTE_ISOLATED=true',
      );
    }

    return LoadHarnessConfig._(
      profile: LoadProfile(
        riders: riders,
        duration: Duration(seconds: durationSeconds),
        phase: phase,
      ),
      supabaseUrl: supabaseUrl,
      anonKey: requireEnvironment('RG_LOAD_ANON_KEY'),
      serviceRoleKey: requireEnvironment('RG_LOAD_SERVICE_ROLE_KEY'),
    );
  }

  Map<String, Object> get safeSummary => {
    'riders': profile.riders,
    'durationSeconds': profile.duration.inSeconds,
    'phase': profile.phase.name,
    'target': Uri.parse(supabaseUrl).host,
  };
}

final class OperationMetrics {
  int attempts = 0;
  int successes = 0;
  int failures = 0;
  final List<int> _latencyMs = [];
  final Map<String, int> _failureKinds = {};

  void record(
    Duration latency, {
    required bool succeeded,
    String? failureKind,
  }) {
    attempts++;
    succeeded ? successes++ : failures++;
    if (!succeeded && failureKind != null) {
      _failureKinds.update(
        failureKind,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
    }
    _latencyMs.add(latency.inMilliseconds);
  }

  Map<String, Object> toJson() {
    final sorted = [..._latencyMs]..sort();
    int percentile(double value) {
      if (sorted.isEmpty) return 0;
      final index = ((sorted.length - 1) * value).ceil();
      return sorted[index];
    }

    return {
      'attempts': attempts,
      'successes': successes,
      'failures': failures,
      'p50Ms': percentile(0.50),
      'p95Ms': percentile(0.95),
      'maxMs': sorted.isEmpty ? 0 : sorted.last,
      'failureKinds': _failureKinds,
    };
  }
}

final class LoadRunResult {
  LoadRunResult({required this.config});

  final LoadHarnessConfig config;
  final Map<String, OperationMetrics> operations = {};
  int positionPublishes = 0;
  int peerPositionDeliveries = 0;
  int positionPayloadBytes = 0;
  int peerPositionPayloadBytes = 0;
  int malformedPositionDeliveries = 0;
  int cleanupFailures = 0;
  int peakClientRssBytes = ProcessInfo.currentRss;
  bool exactCreateReplay = false;
  bool membershipReuse = false;
  bool waitingToActiveOnce = false;
  bool ended = false;
  DateTime? startedAt;
  DateTime? completedAt;

  OperationMetrics metric(String name) =>
      operations.putIfAbsent(name, OperationMetrics.new);

  void recordPositionDelivery(
    Map<String, dynamic> payload, {
    int? receivedAtMicros,
  }) {
    final sentAt = payload['loadSentAtMicros'];
    if (sentAt is! int) {
      malformedPositionDeliveries++;
      return;
    }
    final receivedAt =
        receivedAtMicros ?? DateTime.now().microsecondsSinceEpoch;
    if (sentAt > receivedAt) {
      malformedPositionDeliveries++;
      return;
    }
    peerPositionDeliveries++;
    peerPositionPayloadBytes += utf8.encode(jsonEncode(payload)).length;
    metric('realtime_delivery')
        .record(Duration(microseconds: receivedAt - sentAt), succeeded: true);
  }

  Map<String, Object?> toJson() => {
    'configuration': config.safeSummary,
    'startedAt': startedAt?.toUtc().toIso8601String(),
    'completedAt': completedAt?.toUtc().toIso8601String(),
    'expected': {
      'positionPublishes': config.profile.expectedWorkload.positionPublishes,
      'peerPositionDeliveries':
          config.profile.expectedWorkload.peerPositionDeliveries,
      'persistedLocationWrites':
          config.profile.expectedWorkload.persistedLocationWrites,
      'statePolls': config.profile.expectedWorkload.statePolls,
      'channelReconnects': config.profile.expectedWorkload.channelReconnects,
    },
    'observed': {
      'positionPublishes': positionPublishes,
      'peerPositionDeliveries': peerPositionDeliveries,
      'positionPayloadBytes': positionPayloadBytes,
      'peerPositionPayloadBytes': peerPositionPayloadBytes,
      'malformedPositionDeliveries': malformedPositionDeliveries,
      'cleanupFailures': cleanupFailures,
      'peakClientRssBytes': peakClientRssBytes,
      'exactCreateReplay': exactCreateReplay,
      'membershipReuse': membershipReuse,
      'waitingToActiveOnce': waitingToActiveOnce,
      'ended': ended,
    },
    'operations': {
      for (final entry in operations.entries) entry.key: entry.value.toJson(),
    },
  };
}

final class _Participant {
  _Participant({
    required this.userId,
    required this.email,
    required this.password,
    required this.client,
  });

  final String userId;
  final String email;
  final String password;
  final SupabaseClient client;
  String? memberId;
  RealtimeChannel? channel;
}

final class BackendLoadRunner {
  BackendLoadRunner(this.config)
    : _admin = SupabaseClient(config.supabaseUrl, config.serviceRoleKey);

  final LoadHarnessConfig config;
  final SupabaseClient _admin;
  final List<_Participant> _participants = [];

  Future<LoadRunResult> run() async {
    final result = LoadRunResult(config: config)..startedAt = DateTime.now();
    String? rideId;
    try {
      await _createParticipants();
      final leader = _participants.first;
      final createOperationId = newOperationId();
      final createBody = _createBody(createOperationId);
      final created = await _invoke(leader, 'create', createBody, result);
      final replayed = await _invoke(leader, 'create', createBody, result);
      final ride = _asMap(created['ride'], 'create ride');
      final replayRide = _asMap(replayed['ride'], 'create replay ride');
      final member = _asMap(created['member'], 'create member');
      rideId = ride['id'] as String;
      final rideCode = ride['code'] as String;
      leader.memberId = member['id'] as String;
      result.exactCreateReplay = replayRide['id'] == rideId;

      var reusedMemberships = true;
      for (var index = 1; index < _participants.length; index++) {
        final participant = _participants[index];
        final operationId = newOperationId();
        final joinBody = {
          'action': 'join',
          'operationId': operationId,
          'code': rideCode,
          'displayName': 'Load Rider ${index + 1}',
        };
        final joined = await _invoke(participant, 'join', joinBody, result);
        final replayedJoin = await _invoke(
          participant,
          'join',
          joinBody,
          result,
        );
        participant.memberId = joined['myMemberId'] as String;
        reusedMemberships =
            reusedMemberships &&
            replayedJoin['myMemberId'] == participant.memberId;
      }
      result.membershipReuse = reusedMemberships;

      if (config.profile.phase == LoadPhase.active) {
        final startOperationId = newOperationId();
        final startBody = {
          'action': 'start',
          'rideId': rideId,
          'operationId': startOperationId,
        };
        final started = await _invoke(leader, 'start', startBody, result);
        final replayedStart = await _invoke(leader, 'start', startBody, result);
        result.waitingToActiveOnce =
            _asMap(started['ride'], 'started ride')['status'] == 'active' &&
            _asMap(replayedStart['ride'], 'start replay ride')['status'] ==
                'active';
      }

      await _subscribeAll(rideId, result);
      await _runTimedWorkload(rideId, result);
      if (config.profile.phase == LoadPhase.active) {
        await _runEventBurst(rideId, result);
      }

      final ended = await _invoke(leader, 'end', {
        'action': 'end',
        'rideId': rideId,
      }, result);
      result.ended = _asMap(ended['ride'], 'ended ride')['status'] == 'ended';
      return result;
    } finally {
      result.completedAt = DateTime.now();
      result.peakClientRssBytes = max(
        result.peakClientRssBytes,
        ProcessInfo.currentRss,
      );
      await _cleanup(rideId, result);
      await _admin.dispose();
    }
  }

  Future<void> _createParticipants() async {
    final runId = newOperationId().replaceAll('-', '');
    for (var index = 0; index < config.profile.riders; index++) {
      final email = 'load-$runId-$index@ridegether.invalid';
      final password = '${newOperationId()}Aa1!';
      final response = await _admin.auth.admin.createUser(
        AdminUserAttributes(
          email: email,
          password: password,
          emailConfirm: true,
          userMetadata: {'load_test': true},
        ),
      );
      final user = response.user;
      if (user == null) throw StateError('Could not create load-test user');
      final client = SupabaseClient(config.supabaseUrl, config.anonKey);
      await client.auth.signInWithPassword(email: email, password: password);
      _participants.add(
        _Participant(
          userId: user.id,
          email: email,
          password: password,
          client: client,
        ),
      );
    }
  }

  Map<String, Object?> _createBody(String operationId) => {
    'action': 'create',
    'operationId': operationId,
    'displayName': 'Load Leader',
    'name': 'Isolated load test',
    'originPlaceId': 'load-origin',
    'originName': 'Load Origin',
    'originLat': 12.9716,
    'originLng': 77.5946,
    'destinationPlaceId': 'load-destination',
    'destinationName': 'Load Destination',
    'destinationLat': 12.9352,
    'destinationLng': 77.6245,
    'travelMode': 'TWO_WHEELER',
    'behindThresholdM': 800,
    'selectedRoute': {
      'routeToken': 'isolated-load-route',
      'encodedPolyline': '_p~iF~ps|U_ulLnnqC_mqNvxq`@',
      'distanceM': 8000,
      'durationS': 1200,
    },
  };

  Future<Map<String, dynamic>> _invoke(
    _Participant participant,
    String metricName,
    Map<String, Object?> body,
    LoadRunResult result,
  ) async {
    final stopwatch = Stopwatch()..start();
    try {
      final response = await participant.client.functions.invoke(
        'ride-api-v2',
        body: body,
      );
      final data = _asMap(response.data, '$metricName response');
      if (data['error'] != null) {
        throw StateError('$metricName failed with ${data['error']}');
      }
      result.metric(metricName).record(stopwatch.elapsed, succeeded: true);
      return data;
    } catch (error) {
      result
          .metric(metricName)
          .record(
            stopwatch.elapsed,
            succeeded: false,
            failureKind: _failureKind(error),
          );
      rethrow;
    }
  }

  Future<void> _subscribeAll(String rideId, LoadRunResult result) async {
    for (final participant in _participants) {
      await _replaceSubscription(participant, rideId, result, initial: true);
    }
  }

  Future<void> _replaceSubscription(
    _Participant participant,
    String rideId,
    LoadRunResult result, {
    required bool initial,
  }) async {
    final stopwatch = Stopwatch()..start();
    final oldChannel = participant.channel;
    participant.channel = null;
    if (oldChannel != null) {
      await participant.client.removeChannel(oldChannel);
    }
    try {
      final subscribed = Completer<void>();
      final channel = participant.client
          .channel(
            'ride:$rideId:live',
            opts: const RealtimeChannelConfig(
              private: true,
              ack: true,
              self: false,
            ),
          )
          .onBroadcast(
            event: 'position',
            callback: result.recordPositionDelivery,
          );
      participant.channel = channel;
      channel.subscribe((status, error) {
        if (status == RealtimeSubscribeStatus.subscribed &&
            !subscribed.isCompleted) {
          subscribed.complete();
        } else if ((status == RealtimeSubscribeStatus.channelError ||
                status == RealtimeSubscribeStatus.timedOut) &&
            !subscribed.isCompleted) {
          subscribed.completeError(
            StateError('Realtime subscription failed: $status'),
          );
        }
      });
      await subscribed.future.timeout(const Duration(seconds: 15));
      if (!initial) {
        result
            .metric('realtime_reconnect')
            .record(stopwatch.elapsed, succeeded: true);
      }
    } catch (error) {
      if (!initial) {
        result
            .metric('realtime_reconnect')
            .record(
              stopwatch.elapsed,
              succeeded: false,
              failureKind: _failureKind(error),
            );
      }
      rethrow;
    }
  }

  Future<void> _runTimedWorkload(String rideId, LoadRunResult result) async {
    final tasks = <Future<void>>[];
    for (var index = 0; index < _participants.length; index++) {
      final participant = _participants[index];
      tasks.add(
        _periodically(
          config.profile.duration,
          const Duration(milliseconds: 2500),
          (sequence) async {
            final payload = _locationPayload(participant, index, sequence);
            final stopwatch = Stopwatch()..start();
            try {
              final channel = participant.channel;
              if (channel == null) {
                throw StateError('Realtime channel is reconnecting');
              }
              final response = await channel.sendBroadcastMessage(
                event: 'position',
                payload: payload,
              );
              final succeeded = response == ChannelResponse.ok;
              result
                  .metric('realtime_position')
                  .record(
                    stopwatch.elapsed,
                    succeeded: succeeded,
                    failureKind: succeeded ? null : 'channel:${response.name}',
                  );
              if (succeeded) {
                result.positionPublishes++;
                result.positionPayloadBytes += utf8
                    .encode(jsonEncode(payload))
                    .length;
                result.peakClientRssBytes = max(
                  result.peakClientRssBytes,
                  ProcessInfo.currentRss,
                );
              }
            } catch (error) {
              result
                  .metric('realtime_position')
                  .record(
                    stopwatch.elapsed,
                    succeeded: false,
                    failureKind: _failureKind(error),
                  );
            }
          },
        ),
      );
      tasks.add(
        _periodically(config.profile.duration, const Duration(seconds: 12), (
          sequence,
        ) async {
          final payload = _locationPayload(participant, index, sequence);
          payload.remove('loadSentAtMicros');
          try {
            await _invoke(participant, 'location', {
              'action': 'location',
              'rideId': rideId,
              ...payload,
            }, result);
          } catch (_) {}
        }),
      );
      tasks.add(
        _periodically(
          config.profile.duration,
          config.profile.phase == LoadPhase.waiting
              ? const Duration(seconds: 3)
              : const Duration(seconds: 20),
          (_) async {
            try {
              await _invoke(participant, 'state', {
                'action': 'state',
                'rideId': rideId,
              }, result);
            } catch (_) {}
          },
        ),
      );
      tasks.add(
        _periodically(config.profile.duration, const Duration(minutes: 5), (
          _,
        ) async {
          try {
            await _replaceSubscription(
              participant,
              rideId,
              result,
              initial: false,
            );
          } catch (_) {}
        }),
      );
    }
    await Future.wait(tasks);
  }

  Map<String, Object?> _locationPayload(
    _Participant participant,
    int riderIndex,
    int sequence,
  ) => {
    'memberId': participant.memberId,
    'latitude': 12.9716 + riderIndex * 0.00001,
    'longitude': 77.5946 + sequence * 0.00001,
    'speedMps': 12.0,
    'headingDeg': 90.0,
    'accuracyM': 5.0,
    'routeProgressM': sequence * 30.0,
    'navigationState': 'onRoute',
    'routeVersion': 1,
    'recordedAt': DateTime.now().toUtc().toIso8601String(),
    'loadSentAtMicros': DateTime.now().microsecondsSinceEpoch,
  };

  Future<void> _runEventBurst(String rideId, LoadRunResult result) async {
    final messageTasks = <Future<void>>[];
    for (final participant in _participants.take(5)) {
      messageTasks.add(
        _invoke(participant, 'group_message', {
          'action': 'create_event',
          'rideId': rideId,
          'eventId': newOperationId(),
          'type': 'groupMessage',
          'payload': {'presetCode': 'all_good', 'text': null},
        }, result).then<void>((_) {}).catchError((_) {}),
      );
    }
    await Future.wait(messageTasks);

    final sender = _participants.last;
    final sos = await _invoke(sender, 'sos', {
      'action': 'create_event',
      'rideId': rideId,
      'eventId': newOperationId(),
      'type': 'sos',
      'payload': {'severity': 'urgent'},
      'latitude': 12.9716,
      'longitude': 77.5946,
      'accuracyM': 5.0,
      'routeProgressM': 0.0,
      'routeVersion': 1,
    }, result);
    final eventId = _asMap(sos['event'], 'sos event')['id'] as String;
    await Future.wait(
      _participants.where((entry) => entry != sender).map((participant) async {
        try {
          await _invoke(participant, 'sos_acknowledgement', {
            'action': 'acknowledge_event',
            'rideId': rideId,
            'eventId': eventId,
            'acknowledgedAt': DateTime.now().toUtc().toIso8601String(),
          }, result);
        } catch (_) {}
      }),
    );
  }

  Future<void> _cleanup(String? rideId, LoadRunResult result) async {
    if (rideId != null && _participants.isNotEmpty && !result.ended) {
      try {
        await _invoke(_participants.first, 'cleanup_end', {
          'action': 'end',
          'rideId': rideId,
        }, result);
      } catch (_) {
        result.cleanupFailures++;
      }
    }
    for (final participant in _participants) {
      try {
        final channel = participant.channel;
        if (channel != null) await participant.client.removeChannel(channel);
        await participant.client.auth.signOut();
        await participant.client.dispose();
        await _admin.auth.admin.deleteUser(participant.userId);
      } catch (_) {
        result.cleanupFailures++;
      }
    }
  }
}

Future<void> _periodically(
  Duration duration,
  Duration interval,
  Future<void> Function(int sequence) action,
) async {
  final started = DateTime.now();
  final ticks = duration.inMicroseconds ~/ interval.inMicroseconds;
  for (var sequence = 0; sequence < ticks; sequence++) {
    final scheduled = started.add(interval * (sequence + 1));
    final delay = scheduled.difference(DateTime.now());
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    await action(sequence);
  }
}

Map<String, dynamic> _asMap(Object? value, String label) {
  if (value is Map) return Map<String, dynamic>.from(value);
  throw StateError('$label was not an object');
}

String _failureKind(Object error) {
  if (error is FunctionException) {
    final details = error.details;
    final backendCode = details is Map ? details['error'] : null;
    if (backendCode is String &&
        RegExp(r'^[a-z0-9_]{1,80}$').hasMatch(backendCode)) {
      return 'backend:$backendCode';
    }
    return 'function_http:${error.status}';
  }
  if (error is AuthException) return 'auth';
  if (error is TimeoutException) return 'timeout';
  return error.runtimeType.toString();
}

Future<void> main(List<String> arguments) async {
  try {
    final config = LoadHarnessConfig.parse(
      arguments,
      environment: Platform.environment,
    );
    stdout.writeln(jsonEncode({'event': 'load_start', ...config.safeSummary}));
    final result = await BackendLoadRunner(config).run();
    stdout.writeln(jsonEncode({'event': 'load_complete', ...result.toJson()}));
    final failedOperations = result.operations.values.fold<int>(
      0,
      (sum, metric) => sum + metric.failures,
    );
    if (failedOperations > 0 ||
        !result.exactCreateReplay ||
        !result.membershipReuse ||
        !result.ended) {
      exitCode = 1;
    }
  } catch (error, stackTrace) {
    stderr.writeln(
      jsonEncode({
        'event': 'load_failed',
        'errorType': error.runtimeType.toString(),
        'message': error.toString(),
      }),
    );
    if (Platform.environment['RG_LOAD_VERBOSE_STACKS'] == 'true') {
      stderr.writeln(stackTrace);
    }
    exitCode = 1;
  }
}
