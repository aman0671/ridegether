import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/core/widgets/brand_icon_chip.dart';
import 'package:ridegether_v2/features/group_riding/application/group_ride_controller.dart';
import 'package:ridegether_v2/features/group_riding/application/live_state_publisher.dart';
import 'package:ridegether_v2/features/group_riding/data/realtime_ride_channel.dart';
import 'package:ridegether_v2/features/group_riding/domain/live_rider_state.dart';
import 'package:ridegether_v2/features/navigation/application/location_permission_service.dart';
import 'package:ridegether_v2/features/navigation/application/navigation_service.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_location.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_gps_health.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_status.dart';
import 'package:ridegether_v2/features/navigation/presentation/live_navigation_screen.dart';
import 'package:ridegether_v2/features/ride_alerts/application/ride_alert_platform.dart';
import 'package:ridegether_v2/features/ride_alerts/application/ride_alert_runtime_controller.dart';
import 'package:ridegether_v2/features/ride_alerts/domain/pending_sos_acknowledgement.dart';
import 'package:ridegether_v2/features/ride_events/domain/ride_event.dart';
import 'package:ridegether_v2/features/rides/application/ride_session_controller.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';
import 'package:ridegether_v2/features/rides/domain/canonical_route.dart';
import 'package:ridegether_v2/features/rides/domain/ride_member.dart';

import '../rides/ride_session_controller_test.dart' as ride_fixtures;

class _FakePlatform implements RideAlertPlatform {
  final actionController = StreamController<RideAlertAction>.broadcast();
  final activeSosIds = <String>{};
  final played = <String>[];
  final commands = <String>[];
  final pending = <String, PendingSosAcknowledgement>{};
  ({String rideId, String memberId})? recoveryIdentity;

  @override
  Stream<RideAlertAction> get actions => actionController.stream;
  @override
  Future<void> prepareRideRecovery({
    required String rideId,
    required String memberId,
  }) async {
    recoveryIdentity = (rideId: rideId, memberId: memberId);
  }

  @override
  Future<void> startRide({
    required String rideId,
    required String memberId,
  }) async {}
  @override
  Future<void> stopRide() async {}
  @override
  Future<void> endRide() async {}
  @override
  Future<void> playMessage({
    required String eventId,
    required String sender,
    required String text,
  }) async {
    played.add(eventId);
  }

  @override
  Future<void> activateSos(SosAlertPresentation alert) async {
    commands.add('activate:${alert.eventId}');
    activeSosIds.add(alert.eventId);
  }

  @override
  Future<void> updateSos(SosAlertPresentation alert) async {
    commands.add('update:${alert.eventId}');
    if (alert.acknowledged) activeSosIds.remove(alert.eventId);
  }

  @override
  Future<void> acknowledgeSosLocally(
    PendingSosAcknowledgement acknowledgement,
  ) async {
    pending[acknowledgement.eventId] = acknowledgement;
    activeSosIds.remove(acknowledgement.eventId);
  }

  @override
  Future<void> resolveSos(String eventId) async {
    activeSosIds.remove(eventId);
  }

  @override
  Future<List<PendingSosAcknowledgement>> pendingAcknowledgements() async =>
      pending.values.toList();
  @override
  Future<void> completeAcknowledgement(
    PendingSosAcknowledgement acknowledgement,
  ) async {
    pending.remove(acknowledgement.eventId);
  }

  @override
  Future<RideAlertSnapshot?> loadSnapshot() async => null;
  @override
  Future<void> saveSnapshot(RideAlertSnapshot snapshot) async {}
}

class _FakeChannel implements RealtimeRideChannel {
  final eventsController = StreamController<RideEvent>.broadcast();
  final acknowledgementsController =
      StreamController<RideEventAcknowledgement>.broadcast();
  final statesController = StreamController<LiveRiderState>.broadcast();
  final connectionController =
      StreamController<RideChannelConnectionState>.broadcast();
  int disposeCalls = 0;
  bool connected = false;

  @override
  Stream<LiveRiderState> get states => statesController.stream;
  @override
  Stream<RideEvent> get events => eventsController.stream;
  @override
  Stream<RideEventAcknowledgement> get acknowledgements =>
      acknowledgementsController.stream;
  @override
  Stream<void> get membershipChanges => const Stream.empty();
  @override
  Stream<RideChannelConnectionState> get connectionStates =>
      connectionController.stream;

  @override
  Future<void> connect() async {
    connected = true;
  }

  void emit(RideChannelConnectionState state) =>
      connectionController.add(state);

  @override
  Future<void> send(LiveRiderState state) async {}

  @override
  Future<void> dispose() async {
    disposeCalls++;
    unawaited(eventsController.close());
    unawaited(acknowledgementsController.close());
    unawaited(statesController.close());
    unawaited(connectionController.close());
  }
}

class _Client implements RideApiClient {
  final calls = <Map<String, dynamic>>[];
  bool offline = false;
  Map<String, dynamic>? routeResponse;

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    calls.add(body);
    switch (body['action']) {
      case 'create_event':
        final isSos = body['type'] == 'sos';
        return {
          'event': {
            'id': body['eventId'],
            'rideId': body['rideId'],
            'memberId': 'me',
            'type': isSos ? 'sos' : 'talk',
            'status': 'open',
            'payload': isSos
                ? const {}
                : Map<String, dynamic>.from(body['payload'] as Map),
            'createdAt': '2026-09-21T10:00:00.000Z',
            'updatedAt': '2026-09-21T10:00:00.000Z',
          },
        };
      case 'acknowledge_event':
        if (offline) throw StateError('offline');
        return {
          'event': {
            'id': body['eventId'],
            'rideId': 'ride-1',
            'memberId': 'other',
            'type': 'sos',
            'status': 'open',
            'payload': const {},
            'createdAt': '2026-09-21T10:00:00.000Z',
            'updatedAt': '2026-09-21T10:00:05.000Z',
          },
          'acknowledgement': {
            'eventId': body['eventId'],
            'memberId': 'me',
            'acknowledgedAt': body['acknowledgedAt'],
          },
        };
      case 'sos_route_summary':
        final response = routeResponse;
        if (offline || response == null) throw StateError('route unavailable');
        return response;
      case 'state':
        return {
          'ride': {...ride_fixtures.rideJson, 'status': 'active'},
          'activeRoute': ride_fixtures.canonicalRouteJson,
          'members': const [],
          'locations': const [],
          'events': const [],
          'myMemberId': 'me',
        };
      default:
        return const {'ok': true};
    }
  }
}

class _NavService
    implements
        NavigationService,
        NavigationAudioController,
        NavigationGpsHealthSource {
  final locations = StreamController<NavigationLocation>.broadcast();
  final statuses = StreamController<NavigationStatus>.broadcast();
  final gps = StreamController<NavigationGpsHealth>.broadcast();
  final mutedValues = <bool>[];
  bool failNextAudio = false;
  int stopGuidanceCalls = 0;

  @override
  Stream<NavigationLocation> get snappedLocations => locations.stream;
  @override
  Stream<NavigationStatus> get status => statuses.stream;
  @override
  Stream<NavigationGpsHealth> get gpsHealth => gps.stream;
  @override
  String? get gpsHealthDiagnostic => null;
  @override
  Future<void> initialize() async {}
  @override
  Future<void> loadCanonicalRoute(CanonicalRoute route) async {}
  @override
  Future<void> loadRejoinRoute({
    required RoutePoint rejoinPoint,
    required CanonicalRoute canonicalRoute,
  }) async {}
  @override
  Future<void> startGuidance() async {}
  @override
  Future<void> stopGuidance() async {
    stopGuidanceCalls++;
  }

  @override
  Future<void> setAudioMuted(bool muted) async {
    if (failNextAudio) {
      failNextAudio = false;
      throw StateError('audio failed');
    }
    mutedValues.add(muted);
  }

  @override
  Future<void> dispose() async {
    await locations.close();
    await statuses.close();
    await gps.close();
  }
}

class _GrantedPermissions implements LocationPermissionAdapter {
  @override
  Future<LocationPermissionState> requestForeground() async =>
      LocationPermissionState.granted;

  @override
  Future<LocationPermissionState> backgroundStatus() async =>
      LocationPermissionState.granted;

  @override
  Future<LocationPermissionState> requestBackground() async =>
      LocationPermissionState.granted;
}

class _DeniedPermissions implements LocationPermissionAdapter {
  @override
  Future<LocationPermissionState> requestForeground() async =>
      LocationPermissionState.denied;
  @override
  Future<LocationPermissionState> backgroundStatus() async =>
      LocationPermissionState.denied;
  @override
  Future<LocationPermissionState> requestBackground() async =>
      LocationPermissionState.denied;
}

const _route = CanonicalRoute(
  version: 1,
  routeToken: 'route-token',
  encodedPolyline: '???_pR',
  distanceM: 1112,
  durationS: 120,
  originLat: 0,
  originLng: 0,
  destinationLat: 0,
  destinationLng: 0.01,
);

final _joinedAt = DateTime.utc(2026, 9, 21);

Map<String, dynamic> _sosJson(
  String id, {
  String sender = 'other',
  String status = 'open',
}) => {
  'id': id,
  'rideId': 'ride-1',
  'memberId': sender,
  'type': 'sos',
  'status': status,
  'createdAt': '2026-09-21T10:00:00.000Z',
  'updatedAt': '2026-09-21T10:00:00.000Z',
  'payload': const {},
  'latitude': 12.9,
  'longitude': 77.5,
};

Map<String, dynamic> _messageJson(String id, {String sender = 'other'}) => {
  'id': id,
  'rideId': 'ride-1',
  'memberId': sender,
  'type': 'talk',
  'status': 'open',
  'createdAt': '2026-09-21T10:00:00.000Z',
  'updatedAt': '2026-09-21T10:00:00.000Z',
  'payload': const {'text': 'Slow down'},
};

Future<void> _pumpUntil(WidgetTester tester, bool Function() condition) async {
  await tester.runAsync(() async {
    for (var attempt = 0; attempt < 300 && !condition(); attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  });
  await tester.pump();
  expect(condition(), isTrue);
}

Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump();
  await tester.pump();
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(milliseconds: 30));
  });
}

Timer _oneShotTimer(Duration duration, void Function(Timer timer) callback) {
  late final Timer timer;
  timer = Timer(const Duration(milliseconds: 1), () => callback(timer));
  return timer;
}

Widget _harness({
  required _Client client,
  required _FakePlatform platform,
  required _FakeChannel channel,
  required _NavService navigation,
  List<RideEvent> events = const [],
  bool currentIsLeader = false,
  LocationPermissionAdapter? permissions,
  RideSessionController? sessionController,
  RideAlertRuntimeController? alertRuntimeController,
}) => MaterialApp(
  home: LiveNavigationScreen(
    route: _route,
    rideId: 'ride-1',
    currentMemberId: 'me',
    rideApi: RideApi(client),
    alertPlatform: platform,
    sessionController: sessionController,
    alertRuntimeController: alertRuntimeController,
    channelFactory: ({required rideId, required memberId}) => channel,
    navigationService: navigation,
    permissionService: LocationPermissionService(
      permissions ?? _GrantedPermissions(),
    ),
    navigationHostBuilder: (_, _) => const SizedBox(),
    locationServiceEnabledCheck: () async => true,
    groupControllerFactory:
        ({
          required myMemberId,
          required members,
          required snapshots,
          required remoteStates,
          required connectionStates,
        }) => GroupRideController(
          myMemberId: myMemberId,
          members: members,
          snapshots: snapshots,
          remoteStates: remoteStates,
          connectionStates: connectionStates,
          timerFactory: _oneShotTimer,
        ),
    publisherFactory:
        ({
          required rideId,
          required memberId,
          required channel,
          required snapshots,
        }) => LiveStatePublisher(
          rideId: rideId,
          memberId: memberId,
          channel: channel,
          snapshots: snapshots,
          timerFactory: _oneShotTimer,
        ),
    members: [
      if (currentIsLeader)
        RideMember(
          id: 'me',
          rideId: 'ride-1',
          userId: 'u-me',
          displayName: 'Me',
          role: 'leader',
          joinedAt: _joinedAt,
        ),
      RideMember(
        id: 'other',
        rideId: 'ride-1',
        userId: 'u-other',
        displayName: 'Aman Kumar',
        role: 'rider',
        joinedAt: _joinedAt,
      ),
    ],
    events: events,
  ),
);

void main() {
  testWidgets(
    'phone navigation borrows the runtime channel and preserves it on dispose',
    (tester) async {
      final client = _Client();
      final api = RideApi(client);
      final session = RideSessionController(api);
      await session.restoreActiveRide('ride-1', 'me');
      final platform = _FakePlatform();
      final runtimeChannel = _FakeChannel();
      final screenChannel = _FakeChannel();
      final runtime = RideAlertRuntimeController(
        sessionController: session,
        rideApi: api,
        platform: platform,
        channelFactory: ({required rideId, required memberId}) =>
            runtimeChannel,
      );
      await tester.runAsync(runtime.start);
      addTearDown(() async {
        await tester.runAsync(
          () => runtime.dispose().timeout(const Duration(seconds: 5)),
        );
        session.dispose();
        await platform.actionController.close();
      });

      await tester.pumpWidget(
        _harness(
          client: client,
          platform: platform,
          channel: screenChannel,
          navigation: _NavService(),
          sessionController: session,
          alertRuntimeController: runtime,
        ),
      );
      await _pumpUntil(tester, () => runtimeChannel.connected);
      runtimeChannel.emit(RideChannelConnectionState.subscribed);
      await _pumpUntil(
        tester,
        () => !find.text('Starting group ride…').evaluate().isNotEmpty,
      );

      await _finish(tester);
      await tester.runAsync(() async {
        for (
          var attempt = 0;
          attempt < 100 &&
              find.byType(LiveNavigationScreen).evaluate().isNotEmpty;
          attempt++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      runtimeChannel.eventsController.add(
        RideEvent.fromJson(_messageJson('after-phone-dispose')),
      );
      await tester.runAsync(() async {
        await Future<void>.delayed(Duration.zero);
        await runtime.settled.timeout(const Duration(seconds: 5));
      });

      expect(platform.played, contains('after-phone-dispose'));
      expect(screenChannel.connected, isFalse);
      expect(screenChannel.disposeCalls, 0);
      expect(runtimeChannel.disposeCalls, 0);
    },
  );

  testWidgets('ride recovery identity is saved before location permission', (
    tester,
  ) async {
    final platform = _FakePlatform();
    await tester.pumpWidget(
      _harness(
        client: _Client(),
        platform: platform,
        channel: _FakeChannel(),
        navigation: _NavService(),
        permissions: _DeniedPermissions(),
      ),
    );

    await _pumpUntil(tester, () => platform.recoveryIdentity != null);

    expect(platform.recoveryIdentity, (rideId: 'ride-1', memberId: 'me'));
    expect(
      find.text('Location permission is needed for navigation.'),
      findsOneWidget,
    );
    await _finish(tester);
  });

  testWidgets('authoritative widget refresh reaches alerts without Realtime', (
    tester,
  ) async {
    final client = _Client();
    final platform = _FakePlatform();
    final channel = _FakeChannel();
    final navigation = _NavService();
    await tester.pumpWidget(
      _harness(
        client: client,
        platform: platform,
        channel: channel,
        navigation: navigation,
      ),
    );
    await tester.pump();
    channel.emit(RideChannelConnectionState.subscribed);
    await _pumpUntil(tester, () => client.calls.isNotEmpty);

    await tester.pumpWidget(
      _harness(
        client: client,
        platform: platform,
        channel: channel,
        navigation: navigation,
        events: [RideEvent.fromJson(_messageJson('polled'))],
      ),
    );
    await _pumpUntil(tester, () => platform.played.contains('polled'));
    await _finish(tester);
  });

  testWidgets('legacy acknowledged SOS remains independently acknowledgeable', (
    tester,
  ) async {
    final client = _Client();
    final platform = _FakePlatform();
    final channel = _FakeChannel();
    await tester.pumpWidget(
      _harness(
        client: client,
        platform: platform,
        channel: channel,
        navigation: _NavService(),
        events: [
          RideEvent.fromJson(_sosJson('legacy', status: 'acknowledged')),
        ],
      ),
    );
    await tester.pump();
    channel.emit(RideChannelConnectionState.subscribed);
    await _pumpUntil(
      tester,
      () => find.byKey(const Key('acknowledgeSosButton')).evaluate().isNotEmpty,
    );
    expect(find.byKey(const Key('acknowledgeSosButton')), findsOneWidget);
    await _finish(tester);
  });

  testWidgets(
    'a remote message produces one chime and an own message produces none',
    (tester) async {
      final client = _Client();
      final platform = _FakePlatform();
      final channel = _FakeChannel();
      final navigation = _NavService();
      await tester.pumpWidget(
        _harness(
          client: client,
          platform: platform,
          channel: channel,
          navigation: navigation,
        ),
      );
      await tester.pump();
      channel.emit(RideChannelConnectionState.subscribed);
      await _pumpUntil(tester, () => client.calls.isNotEmpty);

      channel.eventsController.add(RideEvent.fromJson(_messageJson('m1')));
      channel.eventsController.add(
        RideEvent.fromJson(_messageJson('m2', sender: 'me')),
      );
      navigation.gps.add(NavigationGpsHealth.lost);
      navigation.gps.add(NavigationGpsHealth.available);
      await _pumpUntil(tester, () => platform.played.isNotEmpty);

      expect(platform.played, ['m1']);

      await _finish(tester);
    },
  );

  testWidgets(
    'an incoming SOS shows the sender and activates the native alarm',
    (tester) async {
      final client = _Client();
      final platform = _FakePlatform();
      final channel = _FakeChannel();
      final navigation = _NavService();
      await tester.pumpWidget(
        _harness(
          client: client,
          platform: platform,
          channel: channel,
          navigation: navigation,
        ),
      );
      await tester.pump();
      channel.emit(RideChannelConnectionState.subscribed);
      await _pumpUntil(tester, () => client.calls.isNotEmpty);

      channel.eventsController.add(RideEvent.fromJson(_sosJson('sos-1')));
      await _pumpUntil(tester, () => platform.activeSosIds.isNotEmpty);

      expect(find.textContaining('SOS from Aman Kumar'), findsOneWidget);
      expect(platform.activeSosIds, contains('sos-1'));
      expect(find.byKey(const Key('viewSosRiderButton')), findsOneWidget);
      expect(find.byKey(const Key('acknowledgeSosButton')), findsOneWidget);
      expect(find.byKey(const Key('resolveSosButton')), findsNothing);
      expect(find.text('Needs help'), findsOneWidget);

      navigation.gps.add(NavigationGpsHealth.lost);
      navigation.gps.add(NavigationGpsHealth.available);
      await tester.pump();
      expect(platform.activeSosIds, contains('sos-1'));

      await _finish(tester);
    },
  );

  testWidgets('SOS sender sees only a clearly labelled resolve action', (
    tester,
  ) async {
    final client = _Client();
    final platform = _FakePlatform();
    final channel = _FakeChannel();
    await tester.pumpWidget(
      _harness(
        client: client,
        platform: platform,
        channel: channel,
        navigation: _NavService(),
        events: [RideEvent.fromJson(_sosJson('own', sender: 'me'))],
      ),
    );
    await tester.pump();
    channel.emit(RideChannelConnectionState.subscribed);
    await _pumpUntil(
      tester,
      () => find.byKey(const Key('resolveSosButton')).evaluate().isNotEmpty,
    );

    expect(find.byKey(const Key('viewSosRiderButton')), findsNothing);
    expect(find.byKey(const Key('acknowledgeSosButton')), findsNothing);
    expect(find.text('Resolve SOS'), findsOneWidget);
    await _finish(tester);
  });

  testWidgets(
    'ride leader can acknowledge, view, and resolve another rider SOS',
    (tester) async {
      final client = _Client();
      final platform = _FakePlatform();
      final channel = _FakeChannel();
      await tester.pumpWidget(
        _harness(
          client: client,
          platform: platform,
          channel: channel,
          navigation: _NavService(),
          currentIsLeader: true,
          events: [RideEvent.fromJson(_sosJson('sos-1'))],
        ),
      );
      await tester.pump();
      channel.emit(RideChannelConnectionState.subscribed);
      await _pumpUntil(
        tester,
        () => find.byKey(const Key('resolveSosButton')).evaluate().isNotEmpty,
      );

      expect(find.byKey(const Key('viewSosRiderButton')), findsOneWidget);
      expect(find.byKey(const Key('acknowledgeSosButton')), findsOneWidget);
      expect(find.text('Resolve'), findsOneWidget);
      await _finish(tester);
    },
  );

  testWidgets(
    'route distance and ETA are shown once the server responds, formatted below 10 km',
    (tester) async {
      final client = _Client()
        ..routeResponse = {
          'routeSummary': {
            'eventId': 'sos-1',
            'distanceM': 7400,
            'durationS': 500,
            'sosLocationRecordedAt': '2026-09-21T10:00:00.000Z',
            'receiverLocationRecordedAt': '2026-09-21T10:00:00.000Z',
            'calculatedAt': '2026-09-21T10:00:01.000Z',
          },
        };
      final platform = _FakePlatform();
      final channel = _FakeChannel();
      final navigation = _NavService();
      await tester.pumpWidget(
        _harness(
          client: client,
          platform: platform,
          channel: channel,
          navigation: navigation,
        ),
      );
      await tester.pump();
      channel.emit(RideChannelConnectionState.subscribed);
      await _pumpUntil(tester, () => client.calls.isNotEmpty);
      navigation.locations.add(
        NavigationLocation(
          latitude: 12.95,
          longitude: 77.55,
          recordedAt: DateTime.now().toUtc(),
        ),
      );
      await tester.pump();
      channel.eventsController.add(RideEvent.fromJson(_sosJson('sos-1')));
      await _pumpUntil(
        tester,
        () => client.calls.any((call) => call['action'] == 'sos_route_summary'),
      );
      await _pumpUntil(
        tester,
        () => find.textContaining('7.4 km').evaluate().isNotEmpty,
      );

      expect(find.textContaining('7.4 km'), findsOneWidget);
      expect(find.textContaining('8 min'), findsOneWidget);

      await _finish(tester);
    },
  );

  testWidgets('missing route summary shows the explicit unavailable label', (
    tester,
  ) async {
    final client = _Client();
    final platform = _FakePlatform();
    final channel = _FakeChannel();
    await tester.pumpWidget(
      _harness(
        client: client,
        platform: platform,
        channel: channel,
        navigation: _NavService(),
      ),
    );
    await tester.pump();
    channel.emit(RideChannelConnectionState.subscribed);
    await _pumpUntil(tester, () => client.calls.isNotEmpty);

    channel.eventsController.add(RideEvent.fromJson(_sosJson('sos-1')));
    await _pumpUntil(tester, () => platform.activeSosIds.isNotEmpty);

    expect(find.textContaining('Route distance unavailable'), findsOneWidget);

    await _finish(tester);
  });

  testWidgets(
    'acknowledging offline stops the local alarm and shows the waiting-to-sync label',
    (tester) async {
      final client = _Client()..offline = true;
      final platform = _FakePlatform();
      final channel = _FakeChannel();
      await tester.pumpWidget(
        _harness(
          client: client,
          platform: platform,
          channel: channel,
          navigation: _NavService(),
        ),
      );
      await tester.pump();
      channel.emit(RideChannelConnectionState.subscribed);
      await _pumpUntil(tester, () => client.calls.isNotEmpty);

      channel.eventsController.add(RideEvent.fromJson(_sosJson('sos-1')));
      await _pumpUntil(tester, () => platform.activeSosIds.isNotEmpty);

      await tester.tap(find.byKey(const Key('acknowledgeSosButton')));
      await _pumpUntil(tester, () => platform.activeSosIds.isEmpty);

      expect(find.text('Acknowledged — waiting to sync'), findsOneWidget);

      await _finish(tester);
    },
  );

  testWidgets('navigation mute never issues a ride-alert platform command', (
    tester,
  ) async {
    final client = _Client();
    final platform = _FakePlatform();
    final channel = _FakeChannel();
    final navigation = _NavService();
    await tester.pumpWidget(
      _harness(
        client: client,
        platform: platform,
        channel: channel,
        navigation: navigation,
      ),
    );
    await tester.pump();
    channel.emit(RideChannelConnectionState.subscribed);
    await _pumpUntil(tester, () => client.calls.isNotEmpty);
    await _pumpUntil(tester, () {
      final buttons = tester.widgetList<BrandIconChip>(
        find.byKey(const Key('navigationAudioButton')),
      );
      return buttons.isNotEmpty && buttons.first.onPressed != null;
    });
    final before = List<String>.from(platform.commands);

    await tester.tap(find.byKey(const Key('navigationAudioButton')));
    await _pumpUntil(
      tester,
      () => navigation.mutedValues.isNotEmpty && !navigation.mutedValues.last,
    );

    expect(navigation.mutedValues.last, isFalse);
    expect(platform.commands, before);

    await _finish(tester);
  });

  testWidgets(
    'Android Auto audio state and end navigation update the phone controller',
    (tester) async {
      final client = _Client();
      final platform = _FakePlatform();
      final channel = _FakeChannel();
      final navigation = _NavService();
      await tester.pumpWidget(
        _harness(
          client: client,
          platform: platform,
          channel: channel,
          navigation: navigation,
        ),
      );
      await tester.pump();
      channel.emit(RideChannelConnectionState.subscribed);
      await _pumpUntil(tester, () => client.calls.isNotEmpty);

      platform.actionController.add(const SetNavigationAudioMuted(false));
      await _pumpUntil(
        tester,
        () =>
            navigation.mutedValues.isNotEmpty &&
            navigation.mutedValues.last == false,
      );
      expect(find.byIcon(Icons.volume_up), findsOneWidget);

      navigation.failNextAudio = true;
      platform.actionController.add(const SetNavigationAudioMuted(true));
      await _pumpUntil(
        tester,
        () => find
            .text('Could not update navigation audio.')
            .evaluate()
            .isNotEmpty,
      );
      expect(find.byIcon(Icons.volume_up), findsOneWidget);

      platform.actionController.add(const SetNavigationAudioMuted(true));
      await _pumpUntil(tester, () => navigation.mutedValues.last == true);
      expect(find.byIcon(Icons.volume_off), findsOneWidget);

      platform.actionController.add(const EndNavigation());
      await _pumpUntil(tester, () => navigation.stopGuidanceCalls == 1);

      await _finish(tester);
    },
  );
}
