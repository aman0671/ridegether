import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:google_navigation_flutter/google_navigation_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:ridegether_v2/features/navigation/application/location_permission_service.dart';
import 'package:ridegether_v2/features/navigation/application/navigation_service.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_location.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_gps_health.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_progress_sample.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_status.dart';
import 'package:ridegether_v2/features/navigation/presentation/live_navigation_screen.dart';
import 'package:ridegether_v2/features/rides/domain/canonical_route.dart';
import 'package:ridegether_v2/features/rides/application/ride_session_controller.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';
import 'package:ridegether_v2/features/group_riding/application/live_state_publisher.dart';
import 'package:ridegether_v2/features/group_riding/application/group_ride_controller.dart';
import 'package:ridegether_v2/features/group_riding/data/realtime_ride_channel.dart';
import 'package:ridegether_v2/features/group_riding/domain/live_rider_state.dart';
import 'package:ridegether_v2/features/group_riding/domain/rider_marker_state.dart';
import 'package:ridegether_v2/features/group_riding/presentation/google_group_overlay_controller.dart';
import 'package:ridegether_v2/features/ride_events/domain/ride_event.dart';
import 'package:ridegether_v2/features/rides/domain/ride_location_snapshot.dart';
import 'package:ridegether_v2/features/rides/domain/ride_member.dart';
import 'package:ridegether_v2/core/widgets/brand_danger_button.dart';

import '../rides/ride_session_controller_test.dart' as ride_fixtures;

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

class _CancelledPermissions implements LocationPermissionAdapter {
  final calls = <String>[];

  @override
  Future<LocationPermissionState> requestForeground() async {
    calls.add('foreground');
    return LocationPermissionState.granted;
  }

  @override
  Future<LocationPermissionState> backgroundStatus() async {
    calls.add('backgroundStatus');
    return LocationPermissionState.denied;
  }

  @override
  Future<LocationPermissionState> requestBackground() async {
    calls.add('backgroundRequest');
    return LocationPermissionState.granted;
  }
}

class _TermsRequiredNavigationService implements NavigationService {
  final locations = StreamController<NavigationLocation>.broadcast();
  final statuses = StreamController<NavigationStatus>.broadcast();

  @override
  Stream<NavigationLocation> get snappedLocations => locations.stream;

  @override
  Stream<NavigationStatus> get status => statuses.stream;

  @override
  Future<void> initialize() async {
    throw const NavigationException(
      NavigationErrorCode.termsNotAccepted,
      'Review and accept the navigation terms to continue.',
    );
  }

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
  Future<void> stopGuidance() async {}

  @override
  Future<void> dispose() async {
    await locations.close();
    await statuses.close();
  }
}

class _DiagnosticNavigationService extends _TermsRequiredNavigationService {
  @override
  Future<void> initialize() async {
    throw const NavigationException(
      NavigationErrorCode.initializationFailed,
      'Navigation SDK initialization failed. Raw diagnostics are shown below.',
      diagnostics: NavigationDiagnostics(
        stage: 'NAVIGATION_SESSION_INITIALIZATION',
        sdkStatus: 'NETWORK_ERROR',
        exceptionType: 'PlatformException',
        exceptionMessage: 'PlatformException(networkError, offline)',
        packageName: 'app.ridegether.mobile',
        fineLocationGranted: true,
        coarseLocationGranted: true,
        backgroundLocationGranted: false,
        termsCheckCompleted: true,
        termsAcceptedBeforePrompt: true,
        termsDialogCompleted: false,
        termsDialogResult: null,
        termsAcceptedAfterPrompt: true,
        sessionInitializationCompleted: false,
      ),
    );
  }
}

class _RetryTermsNavigationService extends _TermsRequiredNavigationService {
  int initializationCount = 0;

  @override
  Future<void> initialize() async {
    initializationCount++;
    await super.initialize();
  }

  @override
  Future<void> dispose() async {}
}

class _ControllableChannel implements RealtimeRideChannel {
  _ControllableChannel({this.lifecycleEvents});

  final List<String>? lifecycleEvents;
  final statesController = StreamController<LiveRiderState>.broadcast();
  final connectionController =
      StreamController<RideChannelConnectionState>.broadcast();
  final actions = <String>[];
  final eventController = StreamController<RideEvent>.broadcast();

  @override
  Stream<LiveRiderState> get states => statesController.stream;

  @override
  Stream<RideEvent> get events => eventController.stream;

  @override
  Stream<RideEventAcknowledgement> get acknowledgements => const Stream.empty();

  @override
  Stream<void> get membershipChanges => const Stream.empty();

  @override
  Stream<RideChannelConnectionState> get connectionStates =>
      connectionController.stream;

  @override
  Future<void> connect() async {
    actions.add('channel.connect');
    lifecycleEvents?.add('channel.connect');
  }

  void emit(RideChannelConnectionState state) {
    actions.add('channel.$state');
    if (!connectionController.isClosed) connectionController.add(state);
  }

  @override
  Future<void> send(LiveRiderState state) async => actions.add('channel.send');

  @override
  Future<void> dispose() async {
    actions.add('channel.dispose');
    lifecycleEvents?.add('channel.dispose');
    unawaited(statesController.close());
    unawaited(connectionController.close());
    unawaited(eventController.close());
  }
}

class _NoopSnapshots implements LiveStateSnapshotPublisher {
  @override
  Future<void> publishLocation(String rideId, LiveRiderState state) async {}
}

class _RecordingPublisher extends LiveStatePublisher {
  // The recording seam intentionally fixes a deterministic timer factory.
  // ignore: use_super_parameters
  _RecordingPublisher(this.events, RealtimeRideChannel channel)
    : super(
        rideId: 'ride-1',
        memberId: 'member-1',
        channel: channel,
        snapshots: _NoopSnapshots(),
        timerFactory: _oneShotTimer,
      );

  final List<String> events;
  final startedProgressSamples = <Stream<NavigationProgressSample>>[];

  @override
  void start(Stream<NavigationProgressSample> progressSamples) {
    events.add('publisher.start');
    startedProgressSamples.add(progressSamples);
    super.start(progressSamples);
  }

  @override
  Future<void> stop() async {
    events.add('publisher.stop');
    await super.stop();
  }

  @override
  void pause() {
    events.add('publisher.pause');
    super.pause();
  }

  @override
  void resume() {
    events.add('publisher.resume');
    super.resume();
  }

  @override
  Future<void> dispose() async {
    events.add('publisher.dispose');
    await super.stop();
  }
}

class _RecordingGroupController extends GroupRideController {
  _RecordingGroupController({
    required super.myMemberId,
    required super.members,
    required super.snapshots,
    required super.remoteStates,
    required super.connectionStates,
    required this.events,
  }) : super(timerFactory: _oneShotTimer);

  final List<String> events;

  @override
  void replaceAuthoritativeState({
    required List<RideMember> members,
    required List<RideLocationSnapshot> snapshots,
  }) {
    events.add('group.replace');
    super.replaceAuthoritativeState(members: members, snapshots: snapshots);
  }

  @override
  Future<void> dispose() async {
    events.add('group.dispose');
  }
}

class _RecordingOverlay extends GoogleGroupOverlayController {
  _RecordingOverlay({
    required super.map,
    required super.render,
    required super.myMemberId,
    required this.events,
    this.appliedStates,
    this.applyBehavior,
  });

  final List<String> events;
  final List<List<RiderMarkerState>>? appliedStates;
  final Future<void> Function()? applyBehavior;

  @override
  Future<void> apply(List<RiderMarkerState> states) {
    events.add('overlay.apply:${states.length}');
    appliedStates?.add(states);
    return applyBehavior?.call() ?? super.apply(states);
  }

  @override
  Future<void> clear() async {
    events.add('overlay.clear');
    await super.clear();
  }
}

Timer _oneShotTimer(Duration duration, void Function(Timer timer) callback) {
  late final Timer timer;
  timer = Timer(const Duration(milliseconds: 1), () => callback(timer));
  return timer;
}

Future<void> _pumpUntil(WidgetTester tester, bool Function() condition) async {
  await tester.runAsync(() async {
    for (var attempt = 0; attempt < 100 && !condition(); attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  });
  await tester.pump();
  expect(condition(), isTrue);
}

class _ActiveNavigationService
    implements
        NavigationService,
        NavigationAudioController,
        NavigationGpsHealthSource {
  _ActiveNavigationService({this.autoEmitLocation = true});

  final bool autoEmitLocation;
  final locations = StreamController<NavigationLocation>.broadcast();
  final statuses = StreamController<NavigationStatus>.broadcast();
  final gps = StreamController<NavigationGpsHealth>.broadcast();
  final mutedValues = <bool>[];
  final calls = <String>[];

  @override
  Stream<NavigationLocation> get snappedLocations => locations.stream;

  @override
  Stream<NavigationStatus> get status => statuses.stream;

  @override
  Stream<NavigationGpsHealth> get gpsHealth => gps.stream;

  @override
  String? get gpsHealthDiagnostic => null;

  @override
  Future<void> initialize() async {
    calls.add('initialize');
    if (autoEmitLocation) scheduleMicrotask(() => emitLocation());
  }

  void emitLocation() => locations.add(
    NavigationLocation(
      latitude: 12.97,
      longitude: 77.59,
      recordedAt: DateTime.utc(2026, 9, 18),
    ),
  );

  @override
  Future<void> loadCanonicalRoute(CanonicalRoute route) async {
    calls.add('loadRoute');
  }

  @override
  Future<void> loadRejoinRoute({
    required RoutePoint rejoinPoint,
    required CanonicalRoute canonicalRoute,
  }) async {
    calls.add('loadRejoinRoute');
  }

  @override
  Future<void> startGuidance() async {
    calls.add('startGuidance');
  }

  @override
  Future<void> stopGuidance() async {
    calls.add('stopGuidance');
  }

  @override
  Future<void> setAudioMuted(bool muted) async => mutedValues.add(muted);

  @override
  Future<void> dispose() async {
    calls.add('dispose');
    await locations.close();
    await statuses.close();
    await gps.close();
  }
}

class _BlockingLeaveClient implements RideApiClient {
  _BlockingLeaveClient(this.stateResponse);

  final Map<String, dynamic> stateResponse;
  final leaveResponse = Completer<Map<String, dynamic>>();

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) {
    switch (body['action']) {
      case 'join':
      case 'state':
        return Future<Map<String, dynamic>>.value(stateResponse);
      case 'leave':
        return leaveResponse.future;
      default:
        return Future<Map<String, dynamic>>.value(const {'ok': true});
    }
  }
}

class _QueuedRefreshClient implements RideApiClient {
  _QueuedRefreshClient(this.stateResponse);

  final Map<String, dynamic> stateResponse;
  final refreshes = <Completer<Map<String, dynamic>>>[];
  var stateCalls = 0;

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) {
    if (body['action'] == 'join') {
      return Future<Map<String, dynamic>>.value(stateResponse);
    }
    if (body['action'] == 'state') {
      stateCalls++;
      if (stateCalls == 1) {
        return Future<Map<String, dynamic>>.value(stateResponse);
      }
      final refresh = Completer<Map<String, dynamic>>();
      refreshes.add(refresh);
      return refresh.future;
    }
    return Future<Map<String, dynamic>>.value(const {'ok': true});
  }
}

class _EventClient implements RideApiClient {
  final calls = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    calls.add(body);
    if (body['action'] == 'create_event') {
      final isSos = body['type'] == 'sos';
      final payload = Map<String, dynamic>.from(body['payload'] as Map);
      final preset = payload['presetCode'];
      return {
        'event': {
          'id': body['eventId'],
          'rideId': body['rideId'],
          'memberId': 'member-1',
          'type': isSos ? 'sos' : 'talk',
          'status': 'open',
          'payload': isSos
              ? {'severity': 'urgent'}
              : {
                  ...payload,
                  if (preset == 'break_5') ...{
                    'text': 'Break — 5 minutes',
                    'category': 'break',
                  },
                },
          'createdAt': '2026-09-19T10:00:00Z',
          'updatedAt': '2026-09-19T10:00:00Z',
        },
      };
    }
    if (body['action'] == 'resolve_event') {
      return {
        'event': {
          'id': body['eventId'],
          'rideId': body['rideId'],
          'memberId': 'member-1',
          'type': 'sos',
          'status': 'resolved',
          'payload': const {'severity': 'urgent'},
          'createdAt': '2026-09-19T10:00:00Z',
          'updatedAt': '2026-09-19T10:01:00Z',
          'resolvedAt': '2026-09-19T10:01:00Z',
          'resolvedByMemberId': 'member-1',
        },
      };
    }
    return const {'ok': true};
  }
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

void main() {
  testWidgets('shows the route safety notice when guidance starts', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LiveNavigationScreen(
          route: _route,
          navigationService: _ActiveNavigationService(),
          permissionService: LocationPermissionService(_GrantedPermissions()),
          navigationHostBuilder: (_, _) => const SizedBox(),
        ),
      ),
    );
    await _pumpUntil(
      tester,
      () => find
          .text(
            'Routes may not reflect every restriction. '
            'Follow local signs and traffic rules.',
          )
          .evaluate()
          .isNotEmpty,
    );

    expect(
      find.text(
        'Routes may not reflect every restriction. '
        'Follow local signs and traffic rules.',
      ),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('Not now does not initialize navigation or publish location', (
    tester,
  ) async {
    final navigation = _ActiveNavigationService();
    final permissions = _CancelledPermissions();
    final disclosures = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        home: LiveNavigationScreen(
          route: _route,
          navigationService: navigation,
          permissionService: LocationPermissionService(permissions),
          requestBackgroundLocationDisclosure: () async {
            disclosures.add('shown');
            return false;
          },
          navigationHostBuilder: (_, _) => const SizedBox(),
        ),
      ),
    );
    await _pumpUntil(
      tester,
      () => find
          .text('Background location is needed to continue navigation.')
          .evaluate()
          .isNotEmpty,
    );

    expect(permissions.calls, ['foreground', 'backgroundStatus']);
    expect(disclosures, ['shown']);
    expect(navigation.calls, isEmpty);
    expect(
      find.text(
        'Routes may not reflect every restriction. '
        'Follow local signs and traffic rules.',
      ),
      findsNothing,
    );

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('shows the join code and toggles spoken guidance', (
    tester,
  ) async {
    final navigation = _ActiveNavigationService();

    await tester.pumpWidget(
      MaterialApp(
        home: LiveNavigationScreen(
          route: _route,
          joinCode: 'ABCD-1234',
          navigationService: navigation,
          permissionService: LocationPermissionService(_GrantedPermissions()),
          navigationHostBuilder: (_, _) => const SizedBox(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('showJoinCodeButton')));
    await tester.pumpAndSettle();
    expect(find.text('Join code'), findsOneWidget);
    expect(find.text('ABCD-1234'), findsOneWidget);
    final qr = tester.widget<QrImageView>(find.byType(QrImageView));
    expect(qr.backgroundColor, Colors.white);
    expect(qr.padding, const EdgeInsets.all(32));
    expect(qr.eyeStyle.color, Colors.black);
    expect(qr.dataModuleStyle.color, Colors.black);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('navigationAudioButton')));
    await tester.pumpAndSettle();
    expect(navigation.mutedValues.last, isFalse);
    expect(find.byIcon(Icons.volume_up), findsOneWidget);

    await tester.tap(find.byKey(const Key('navigationAudioButton')));
    await tester.pumpAndSettle();
    expect(navigation.mutedValues.last, isTrue);
    expect(find.byIcon(Icons.volume_off), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('shows GPS search, loss, settings, and automatic recovery', (
    tester,
  ) async {
    final navigation = _ActiveNavigationService(autoEmitLocation: false);
    var openedSettings = false;
    await tester.pumpWidget(
      MaterialApp(
        home: LiveNavigationScreen(
          route: _route,
          navigationService: navigation,
          permissionService: LocationPermissionService(_GrantedPermissions()),
          navigationHostBuilder: (_, _) => const SizedBox(),
          locationServiceEnabledCheck: () async => false,
          openLocationSettings: () async {
            openedSettings = true;
            return true;
          },
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('gpsHealthBanner')), findsOneWidget);
    expect(find.text('Searching for GPS…'), findsOneWidget);

    navigation.emitLocation();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('gpsHealthBanner')), findsNothing);

    navigation.gps.add(NavigationGpsHealth.lost);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('gpsHealthBanner')), findsOneWidget);
    expect(find.textContaining('GPS signal lost'), findsOneWidget);
    expect(find.byKey(const Key('sosButton')), findsOneWidget);
    expect(find.byKey(const Key('navigationAudioButton')), findsOneWidget);
    expect(find.byKey(const Key('openLocationSettingsButton')), findsOneWidget);

    final settingsButton = tester.widget<TextButton>(
      find.byKey(const Key('openLocationSettingsButton')),
    );
    settingsButton.onPressed!();
    await tester.pump();
    expect(openedSettings, isTrue);

    navigation.gps.add(NavigationGpsHealth.available);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('gpsHealthBanner')), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('SOS requires a two-second hold and then remains visible', (
    tester,
  ) async {
    final client = _EventClient();
    await tester.pumpWidget(
      MaterialApp(
        home: LiveNavigationScreen(
          route: _route,
          rideId: 'ride-1',
          rideApi: RideApi(client),
          currentMemberId: 'member-1',
          navigationService: _ActiveNavigationService(),
          permissionService: LocationPermissionService(_GrantedPermissions()),
          navigationHostBuilder: (_, _) => const SizedBox(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('sosButton')));
    await tester.pumpAndSettle();
    final hold = find.byKey(const Key('holdSosButton'));
    expect(hold, findsOneWidget);
    final gesture = await tester.startGesture(tester.getCenter(hold));
    await tester.pump(const Duration(seconds: 2));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(
      client.calls.where((call) => call['action'] == 'create_event'),
      hasLength(1),
    );
    expect(find.byKey(const Key('activeSosBanner')), findsOneWidget);

    final resolveButton = find.byKey(const Key('resolveSosButton'));
    tester.widget<BrandDangerButton>(resolveButton).onPressed!();
    await tester.pumpAndSettle();

    expect(
      client.calls.where((call) => call['action'] == 'resolve_event'),
      hasLength(1),
    );
    expect(find.byKey(const Key('activeSosBanner')), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets(
    'Message button opens ride history and sends without closing it',
    (tester) async {
      final client = _EventClient();
      final history = RideEvent(
        id: 'message-old',
        rideId: 'ride-1',
        memberId: 'member-2',
        type: RideEventType.groupMessage,
        status: RideEventStatus.open,
        createdAt: DateTime.utc(2026, 9, 19, 9, 55),
        updatedAt: DateTime.utc(2026, 9, 19, 9, 55),
        payload: const {'text': 'Wait for me', 'senderName': 'Priya'},
      );
      await tester.pumpWidget(
        MaterialApp(
          home: LiveNavigationScreen(
            route: _route,
            rideId: 'ride-1',
            rideApi: RideApi(client),
            currentMemberId: 'member-1',
            events: [history],
            navigationService: _ActiveNavigationService(),
            permissionService: LocationPermissionService(_GrantedPermissions()),
            navigationHostBuilder: (_, _) => const SizedBox(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('messageButton')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('rideChatSheet')), findsOneWidget);
      expect(find.text('Priya'), findsOneWidget);
      expect(find.text('Wait for me'), findsOneWidget);
      await tester.tap(find.byKey(const Key('messagePreset_slow_down')));
      await tester.pumpAndSettle();

      final call = client.calls.singleWhere(
        (candidate) => candidate['action'] == 'create_event',
      );
      expect(call['type'], 'groupMessage');
      expect((call['payload'] as Map)['presetCode'], 'slow_down');
      expect(find.byKey(const Key('groupMessageBanner')), findsNothing);
      expect(find.byKey(const Key('rideChatSheet')), findsOneWidget);
      expect(
        find.byKey(Key('rideChatMessage_${call['eventId']}')),
        findsOneWidget,
      );

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );

  testWidgets('landscape ride chat keeps Send reachable', (tester) async {
    tester.view.physicalSize = const Size(2340, 1080);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final client = _EventClient();
    await tester.pumpWidget(
      MaterialApp(
        home: LiveNavigationScreen(
          route: _route,
          rideId: 'ride-1',
          rideApi: RideApi(client),
          currentMemberId: 'member-1',
          navigationService: _ActiveNavigationService(),
          permissionService: LocationPermissionService(_GrantedPermissions()),
          navigationHostBuilder: (_, _) => const SizedBox(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('messageButton')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('customMessageField')),
      'Landscape test',
    );
    await tester.pumpAndSettle();
    final send = find.byKey(const Key('sendCustomMessageButton'));
    tester.view.viewInsets = const FakeViewPadding(bottom: 480);
    await tester.pumpAndSettle();
    await tester.ensureVisible(send);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getRect(send).bottom, lessThanOrEqualTo(200));
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await tester.ensureVisible(send);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getRect(send).bottom, lessThanOrEqualTo(360));
    expect(send.hitTestable(), findsOneWidget);
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(
      client.calls.where((call) => call['action'] == 'create_event'),
      hasLength(1),
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets(
    'new remote message disappears after five seconds but remains in history',
    (tester) async {
      final navigation = _ActiveNavigationService();
      final permissions = LocationPermissionService(_GrantedPermissions());
      final message = RideEvent(
        id: 'message-new',
        rideId: 'ride-1',
        memberId: 'member-2',
        type: RideEventType.groupMessage,
        status: RideEventStatus.open,
        createdAt: DateTime.utc(2026, 9, 29, 10),
        updatedAt: DateTime.utc(2026, 9, 29, 10),
        payload: const {'text': 'Wait at the turn', 'senderName': 'Priya'},
      );

      Widget build(List<RideEvent> events) => MaterialApp(
        home: LiveNavigationScreen(
          route: _route,
          rideId: 'ride-1',
          rideApi: RideApi(_EventClient()),
          currentMemberId: 'member-1',
          members: [
            RideMember(
              id: 'member-2',
              rideId: 'ride-1',
              userId: 'user-2',
              displayName: 'Priya',
              role: 'member',
              joinedAt: DateTime.utc(2026, 9, 29),
            ),
          ],
          events: events,
          navigationService: navigation,
          permissionService: permissions,
          navigationHostBuilder: (_, _) => const SizedBox(),
        ),
      );

      await tester.pumpWidget(build(const []));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('groupMessageBanner')), findsNothing);

      await tester.pumpWidget(build([message]));
      await tester.pump();
      expect(find.byKey(const Key('groupMessageBanner')), findsOneWidget);
      expect(find.text('Priya: Wait at the turn'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 4999));
      expect(find.byKey(const Key('groupMessageBanner')), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.byKey(const Key('groupMessageBanner')), findsNothing);

      await tester.tap(find.byKey(const Key('messageButton')));
      await tester.pumpAndSettle();
      expect(find.text('Wait at the turn'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );

  testWidgets(
    'newest remote message replaces the current slot and restarts it',
    (tester) async {
      final navigation = _ActiveNavigationService();
      final permissions = LocationPermissionService(_GrantedPermissions());
      final first = RideEvent(
        id: 'message-first',
        rideId: 'ride-1',
        memberId: 'member-2',
        type: RideEventType.groupMessage,
        status: RideEventStatus.open,
        createdAt: DateTime.utc(2026, 9, 29, 10),
        updatedAt: DateTime.utc(2026, 9, 29, 10),
        payload: const {'text': 'First message', 'senderName': 'Priya'},
      );
      final second = RideEvent(
        id: 'message-second',
        rideId: 'ride-1',
        memberId: 'member-3',
        type: RideEventType.groupMessage,
        status: RideEventStatus.open,
        createdAt: DateTime.utc(2026, 9, 29, 10, 0, 3),
        updatedAt: DateTime.utc(2026, 9, 29, 10, 0, 3),
        payload: const {'text': 'Newest message', 'senderName': 'Arun'},
      );

      Widget build(List<RideEvent> events) => MaterialApp(
        home: LiveNavigationScreen(
          route: _route,
          rideId: 'ride-1',
          currentMemberId: 'member-1',
          members: [
            RideMember(
              id: 'member-2',
              rideId: 'ride-1',
              userId: 'user-2',
              displayName: 'Priya',
              role: 'member',
              joinedAt: DateTime.utc(2026, 9, 29),
            ),
            RideMember(
              id: 'member-3',
              rideId: 'ride-1',
              userId: 'user-3',
              displayName: 'Arun',
              role: 'member',
              joinedAt: DateTime.utc(2026, 9, 29),
            ),
          ],
          events: events,
          navigationService: navigation,
          permissionService: permissions,
          navigationHostBuilder: (_, _) => const SizedBox(),
        ),
      );

      await tester.pumpWidget(build(const []));
      await tester.pumpAndSettle();
      await tester.pumpWidget(build([first]));
      await tester.pump();
      expect(find.text('Priya: First message'), findsOneWidget);

      await tester.pump(const Duration(seconds: 3));
      await tester.pumpWidget(build([first, second]));
      await tester.pump();
      expect(find.text('Priya: First message'), findsNothing);
      expect(find.text('Arun: Newest message'), findsOneWidget);

      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Arun: Newest message'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(find.byKey(const Key('groupMessageBanner')), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );

  testWidgets('message timeout never dismisses a persistent SOS', (
    tester,
  ) async {
    final navigation = _ActiveNavigationService();
    final permissions = LocationPermissionService(_GrantedPermissions());
    final sos = RideEvent(
      id: 'sos-open',
      rideId: 'ride-1',
      memberId: 'member-2',
      type: RideEventType.sos,
      status: RideEventStatus.open,
      createdAt: DateTime.utc(2026, 9, 29, 10),
      updatedAt: DateTime.utc(2026, 9, 29, 10),
      payload: const {'senderName': 'Priya'},
    );
    final message = RideEvent(
      id: 'message-during-sos',
      rideId: 'ride-1',
      memberId: 'member-3',
      type: RideEventType.groupMessage,
      status: RideEventStatus.open,
      createdAt: DateTime.utc(2026, 9, 29, 10, 0, 1),
      updatedAt: DateTime.utc(2026, 9, 29, 10, 0, 1),
      payload: const {'text': 'Regroup', 'senderName': 'Arun'},
    );

    Widget build(List<RideEvent> events) => MaterialApp(
      home: LiveNavigationScreen(
        route: _route,
        rideId: 'ride-1',
        currentMemberId: 'member-1',
        events: events,
        navigationService: navigation,
        permissionService: permissions,
        navigationHostBuilder: (_, _) => const SizedBox(),
      ),
    );

    await tester.pumpWidget(build([sos]));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('activeSosBanner')), findsOneWidget);

    await tester.pumpWidget(build([sos, message]));
    await tester.pump();
    expect(find.byKey(const Key('activeSosBanner')), findsOneWidget);
    expect(find.byKey(const Key('groupMessageBanner')), findsNothing);
    await tester.pump(const Duration(seconds: 6));
    expect(find.byKey(const Key('activeSosBanner')), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets(
    'signed out tears down in order and blocks rebuilds and late recovery',
    (tester) async {
      final response = <String, dynamic>{
        'ride': {...ride_fixtures.rideJson, 'status': 'active'},
        'activeRoute': ride_fixtures.canonicalRouteJson,
        'members': [ride_fixtures.memberJson],
        'locations': const [],
        'myMemberId': 'member-1',
      };
      final client = _QueuedRefreshClient(response);
      final api = RideApi(client);
      final session = RideSessionController(api);
      await session.join('ABCD-1234', 'Leader');
      final auth = StreamController<AuthState>.broadcast();
      final events = <String>[];
      final channels = <_ControllableChannel>[];
      final rebuild = ValueNotifier(0);

      await tester.pumpWidget(
        MaterialApp(
          home: ListenableBuilder(
            listenable: rebuild,
            builder: (context, _) => LiveNavigationScreen(
              route: _route,
              sessionController: session,
              rideApi: api,
              authStateStreamFactory: () => auth.stream,
              avatarSessionCacheClearer: () => events.add('cache.clear'),
              channelFactory: ({required rideId, required memberId}) {
                final channel = _ControllableChannel(lifecycleEvents: events);
                channels.add(channel);
                return channel;
              },
              publisherFactory: ({
                required rideId,
                required memberId,
                required channel,
                required snapshots,
              }) => _RecordingPublisher(events, channel),
              groupControllerFactory:
                  ({
                    required myMemberId,
                    required members,
                    required snapshots,
                    required remoteStates,
                    required connectionStates,
                  }) => _RecordingGroupController(
                    myMemberId: myMemberId,
                    members: members,
                    snapshots: snapshots,
                    remoteStates: remoteStates,
                    connectionStates: connectionStates,
                    events: events,
                  ),
              overlayFactory:
                  ({required map, required render, required myMemberId}) =>
                      _RecordingOverlay(
                        map: map,
                        render: render,
                        myMemberId: myMemberId,
                        events: events,
                      ),
              navigationService: _ActiveNavigationService(),
              permissionService: LocationPermissionService(
                _GrantedPermissions(),
              ),
              navigationHostBuilder: (mapId, onViewCreated) {
                onViewCreated(GoogleNavigationViewController(20));
                return const SizedBox(key: ValueKey('navigation-map'));
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await _pumpUntil(tester, () => channels.length == 1);
      channels.single.emit(RideChannelConnectionState.subscribed);
      await _pumpUntil(tester, () => events.contains('publisher.start'));
      channels.single.emit(RideChannelConnectionState.subscribed);
      await _pumpUntil(tester, () => client.refreshes.length == 1);

      auth.add(const AuthState(AuthChangeEvent.signedOut, null));
      await _pumpUntil(tester, () => events.contains('cache.clear'));

      expect(
        events,
        containsAllInOrder([
          'publisher.dispose',
          'channel.dispose',
          'group.dispose',
          'overlay.clear',
          'cache.clear',
        ]),
      );
      expect(events, isNot(contains('publisher.resume')));
      expect(find.byKey(const ValueKey('navigation-map')), findsOneWidget);
      final starts = events.where((event) => event == 'publisher.start').length;

      rebuild.value++;
      await tester.pump();
      expect(channels, hasLength(1));
      expect(
        events.where((event) => event == 'publisher.start'),
        hasLength(starts),
      );

      client.refreshes.single.complete(response);
      for (var attempt = 0; attempt < 10; attempt++) {
        await tester.pump(const Duration(milliseconds: 1));
      }
      rebuild.value++;
      await tester.pump();
      expect(
        events.where((event) => event == 'publisher.start').length,
        starts,
      );
      expect(channels, hasLength(1));
      expect(events, isNot(contains('publisher.resume')));

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await auth.close();
    },
  );

  testWidgets(
    'signed in after revocation stays stopped when refresh rejects membership',
    (tester) async {
      final response = <String, dynamic>{
        'ride': {...ride_fixtures.rideJson, 'status': 'active'},
        'activeRoute': ride_fixtures.canonicalRouteJson,
        'members': [ride_fixtures.memberJson],
        'locations': const [],
        'myMemberId': 'member-1',
      };
      final client = ride_fixtures.FakeRideApiClient([
        response,
        response,
        {'error': 'not_a_member'},
      ]);
      final api = RideApi(client);
      final session = RideSessionController(api);
      await session.join('ABCD-1234', 'Leader');
      final auth = StreamController<AuthState>.broadcast();
      final channels = <_ControllableChannel>[];

      await tester.pumpWidget(
        MaterialApp(
          home: ListenableBuilder(
            listenable: session,
            builder: (context, _) => LiveNavigationScreen(
              route: _route,
              sessionController: session,
              rideApi: api,
              authStateStreamFactory: () => auth.stream,
              channelFactory: ({required rideId, required memberId}) {
                final channel = _ControllableChannel();
                channels.add(channel);
                return channel;
              },
              navigationService: _ActiveNavigationService(),
              permissionService: LocationPermissionService(
                _GrantedPermissions(),
              ),
              navigationHostBuilder: (mapId, onViewCreated) {
                onViewCreated(GoogleNavigationViewController(21));
                return const SizedBox(key: ValueKey('navigation-map'));
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await _pumpUntil(tester, () => channels.length == 1);
      channels.single.emit(RideChannelConnectionState.subscribed);
      await _pumpUntil(
        tester,
        () =>
            client.bodies.where((body) => body['action'] == 'state').length ==
            1,
      );

      auth.add(const AuthState(AuthChangeEvent.signedOut, null));
      await _pumpUntil(
        tester,
        () => channels.single.actions.contains('channel.dispose'),
      );
      auth.add(const AuthState(AuthChangeEvent.signedIn, null));
      await _pumpUntil(
        tester,
        () => session.state.status == RideSessionStatus.ended,
      );

      expect(session.state.status, RideSessionStatus.ended);
      expect(
        client.bodies.where((body) => body['action'] == 'state'),
        hasLength(2),
      );
      expect(channels, hasLength(1));
      expect(find.byKey(const ValueKey('navigation-map')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await auth.close();
    },
  );

  testWidgets(
    'auth listener is cancelled when the navigation screen is disposed',
    (tester) async {
      final auth = StreamController<AuthState>.broadcast();
      await tester.pumpWidget(
        MaterialApp(
          home: LiveNavigationScreen(
            route: _route,
            authStateStreamFactory: () => auth.stream,
            navigationService: _TermsRequiredNavigationService(),
            permissionService: LocationPermissionService(_GrantedPermissions()),
          ),
        ),
      );
      await tester.pump();
      expect(auth.hasListener, isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(auth.hasListener, isFalse);
      auth.add(const AuthState(AuthChangeEvent.signedOut, null));
      auth.add(const AuthState(AuthChangeEvent.signedIn, null));
      await tester.pump();
      await auth.close();
    },
  );

  testWidgets('loading transition tears down group resources in order', (
    tester,
  ) async {
    final client = _BlockingLeaveClient({
      'ride': {...ride_fixtures.rideJson, 'status': 'active'},
      'activeRoute': ride_fixtures.canonicalRouteJson,
      'members': [ride_fixtures.memberJson],
      'locations': const [],
      'myMemberId': 'member-1',
    });
    final api = RideApi(client);
    final session = RideSessionController(api);
    await session.join('ABCD-1234', 'Leader');
    final events = <String>[];
    final channels = <_ControllableChannel>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ListenableBuilder(
          listenable: session,
          builder: (context, _) => LiveNavigationScreen(
            route: _route,
            sessionController: session,
            rideApi: api,
            channelFactory: ({required rideId, required memberId}) {
              final channel = _ControllableChannel(lifecycleEvents: events);
              channels.add(channel);
              return channel;
            },
            publisherFactory: ({
              required rideId,
              required memberId,
              required channel,
              required snapshots,
            }) => _RecordingPublisher(events, channel),
            groupControllerFactory:
                ({
                  required myMemberId,
                  required members,
                  required snapshots,
                  required remoteStates,
                  required connectionStates,
                }) => _RecordingGroupController(
                  myMemberId: myMemberId,
                  members: members,
                  snapshots: snapshots,
                  remoteStates: remoteStates,
                  connectionStates: connectionStates,
                  events: events,
                ),
            overlayFactory:
                ({required map, required render, required myMemberId}) =>
                    _RecordingOverlay(
                      map: map,
                      render: render,
                      myMemberId: myMemberId,
                      events: events,
                    ),
            navigationService: _ActiveNavigationService(),
            permissionService: LocationPermissionService(_GrantedPermissions()),
            navigationHostBuilder: (mapId, onViewCreated) {
              onViewCreated(GoogleNavigationViewController(2));
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    await tester.pump();
    channels.single.emit(RideChannelConnectionState.subscribed);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2));
    expect(events, contains('publisher.start'));

    final leave = session.leaveRide();
    await tester.pump();
    expect(session.state.status, RideSessionStatus.loading);
    client.leaveResponse.complete(const {'ok': true});
    await leave;
    await tester.runAsync(() async {
      for (
        var attempt = 0;
        attempt < 100 && !events.contains('overlay.clear');
        attempt++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pump();

    final publisherDispose = events.indexOf('publisher.dispose');
    final groupDispose = events.indexOf('group.dispose');
    final channelDispose = events.indexOf('channel.dispose');
    final overlayClear = events.indexOf('overlay.clear');
    expect(publisherDispose, greaterThanOrEqualTo(0));
    expect(channelDispose, greaterThanOrEqualTo(0));
    expect(groupDispose, greaterThanOrEqualTo(0));
    expect(publisherDispose, lessThan(groupDispose));
    expect(channelDispose, greaterThan(publisherDispose));
    expect(groupDispose, greaterThan(channelDispose));
    expect(overlayClear, greaterThan(groupDispose));

    final starts = events.where((event) => event == 'publisher.start').length;
    channels.single.emit(RideChannelConnectionState.subscribed);
    await tester.pump();
    await tester.pump();
    expect(session.state.status, RideSessionStatus.ended);
    expect(events.where((event) => event == 'publisher.start').length, starts);
    expect(events, isNot(contains('publisher.resume')));
  });

  testWidgets(
    'active startup waits for subscribed before refreshing and publishing',
    (tester) async {
      final client = ride_fixtures.FakeRideApiClient([
        {
          'ride': {...ride_fixtures.rideJson, 'status': 'active'},
          'activeRoute': ride_fixtures.canonicalRouteJson,
          'members': [ride_fixtures.memberJson],
          'locations': const [],
          'myMemberId': 'member-1',
        },
        {
          'ride': {...ride_fixtures.rideJson, 'status': 'active'},
          'activeRoute': ride_fixtures.canonicalRouteJson,
          'members': [ride_fixtures.memberJson],
          'locations': const [],
          'myMemberId': 'member-1',
        },
        {
          'ride': {...ride_fixtures.rideJson, 'status': 'active'},
          'activeRoute': ride_fixtures.canonicalRouteJson,
          'members': [ride_fixtures.memberJson],
          'locations': const [],
          'myMemberId': 'member-1',
        },
      ]);
      final api = RideApi(client);
      final session = RideSessionController(api);
      await session.join('ABCD-1234', 'Leader');
      final channel = _ControllableChannel();
      final navigation = _ActiveNavigationService();
      var overlayCalls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: LiveNavigationScreen(
            route: _route,
            sessionController: session,
            rideApi: api,
            channelFactory: ({required rideId, required memberId}) => channel,
            navigationService: navigation,
            permissionService: LocationPermissionService(_GrantedPermissions()),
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
                  snapshots: _NoopSnapshots(),
                  timerFactory: (duration, callback) {
                    return Timer.periodic(
                      const Duration(milliseconds: 1),
                      callback,
                    );
                  },
                ),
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
                  timerFactory: (duration, callback) {
                    late final Timer timer;
                    timer = Timer.periodic(Duration.zero, (tick) {
                      timer.cancel();
                      callback(tick);
                    });
                    return timer;
                  },
                ),
            navigationHostBuilder: (mapId, onViewCreated) {
              onViewCreated(GoogleNavigationViewController(1));
              return const SizedBox();
            },
            overlayFactory:
                ({required map, required render, required myMemberId}) {
                  overlayCalls++;
                  return GoogleGroupOverlayController(
                    map: map,
                    render: render,
                    myMemberId: myMemberId,
                  );
                },
          ),
        ),
      );
      await tester.pump();
      expect(channel.actions, isNot(contains('channel.send')));
      expect(client.bodies.where((body) => body['action'] == 'state'), isEmpty);

      channel.emit(RideChannelConnectionState.subscribed);
      await tester.pump();
      await tester.pump();
      navigation.emitLocation();
      await tester.pump(const Duration(milliseconds: 10));
      expect(channel.actions, contains('channel.send'));
      expect(overlayCalls, 1);
      expect(
        client.bodies.where((body) => body['action'] == 'state'),
        isNotEmpty,
      );
      expect(
        client.bodies.where((body) => body['action'] == 'state').length,
        1,
      );
      channel.emit(RideChannelConnectionState.subscribed);
      await tester.pump();
      await tester.pump();
      expect(
        client.bodies.where((body) => body['action'] == 'state').length,
        2,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await tester.pump();
      await tester.pump();
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
    },
  );

  testWidgets('later subscriptions serialize pause refresh replace resume', (
    tester,
  ) async {
    final response = <String, dynamic>{
      'ride': {...ride_fixtures.rideJson, 'status': 'active'},
      'activeRoute': ride_fixtures.canonicalRouteJson,
      'members': [ride_fixtures.memberJson],
      'locations': const [],
      'myMemberId': 'member-1',
    };
    final client = _QueuedRefreshClient(response);
    final api = RideApi(client);
    final session = RideSessionController(api);
    await session.join('ABCD-1234', 'Leader');
    final channel = _ControllableChannel();
    final events = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: LiveNavigationScreen(
          route: _route,
          sessionController: session,
          rideApi: api,
          channelFactory: ({required rideId, required memberId}) => channel,
          publisherFactory: ({
            required rideId,
            required memberId,
            required channel,
            required snapshots,
          }) => _RecordingPublisher(events, channel),
          groupControllerFactory:
              ({
                required myMemberId,
                required members,
                required snapshots,
                required remoteStates,
                required connectionStates,
              }) => _RecordingGroupController(
                myMemberId: myMemberId,
                members: members,
                snapshots: snapshots,
                remoteStates: remoteStates,
                connectionStates: connectionStates,
                events: events,
              ),
          navigationService: _ActiveNavigationService(),
          permissionService: LocationPermissionService(_GrantedPermissions()),
          navigationHostBuilder: (mapId, onViewCreated) {
            onViewCreated(GoogleNavigationViewController(6));
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pump();
    channel.emit(RideChannelConnectionState.subscribed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2));
    events.clear();
    channel.emit(RideChannelConnectionState.subscribed);
    channel.emit(RideChannelConnectionState.subscribed);
    await tester.pump();
    await tester.pump();
    expect(client.refreshes, hasLength(1));
    client.refreshes.single.complete(response);
    await tester.pump();
    await tester.pump();
    expect(client.refreshes, hasLength(2));
    client.refreshes[1].complete(response);
    await tester.pump();
    await tester.pump();
    expect(
      events,
      containsAllInOrder([
        'publisher.pause',
        'group.replace',
        'publisher.resume',
        'publisher.pause',
        'group.replace',
        'publisher.resume',
      ]),
    );
    await tester.pump(const Duration(milliseconds: 2));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('stale recovery cannot tear down a fresh lifecycle', (
    tester,
  ) async {
    final response = <String, dynamic>{
      'ride': {...ride_fixtures.rideJson, 'status': 'active'},
      'activeRoute': ride_fixtures.canonicalRouteJson,
      'members': [ride_fixtures.memberJson],
      'locations': const [],
      'myMemberId': 'member-1',
    };
    final oldClient = _QueuedRefreshClient(response);
    final oldApi = RideApi(oldClient);
    final oldSession = RideSessionController(oldApi);
    await oldSession.join('ABCD-1234', 'Leader');
    final newClient = _QueuedRefreshClient(response);
    final newApi = RideApi(newClient);
    final newSession = RideSessionController(newApi);
    await newSession.join('ABCD-1234', 'Leader');
    final currentSession = ValueNotifier(oldSession);
    final channels = <_ControllableChannel>[];
    final events = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        home: AnimatedBuilder(
          animation: Listenable.merge([currentSession, oldSession, newSession]),
          builder: (context, _) {
            final session = currentSession.value;
            return LiveNavigationScreen(
              route: _route,
              sessionController: session,
              rideApi: session == oldSession ? oldApi : newApi,
              channelFactory: ({required rideId, required memberId}) {
                final channel = _ControllableChannel();
                channels.add(channel);
                return channel;
              },
              publisherFactory: ({
                required rideId,
                required memberId,
                required channel,
                required snapshots,
              }) => _RecordingPublisher(events, channel),
              groupControllerFactory:
                  ({
                    required myMemberId,
                    required members,
                    required snapshots,
                    required remoteStates,
                    required connectionStates,
                  }) => _RecordingGroupController(
                    myMemberId: myMemberId,
                    members: members,
                    snapshots: snapshots,
                    remoteStates: remoteStates,
                    connectionStates: connectionStates,
                    events: events,
                  ),
              navigationService: _ActiveNavigationService(),
              permissionService: LocationPermissionService(
                _GrantedPermissions(),
              ),
              navigationHostBuilder: (mapId, onViewCreated) {
                onViewCreated(GoogleNavigationViewController(7));
                return const SizedBox();
              },
            );
          },
        ),
      ),
    );
    await tester.pump();
    channels[0].emit(RideChannelConnectionState.subscribed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2));
    channels[0].emit(RideChannelConnectionState.subscribed);
    await tester.pump();
    expect(oldClient.refreshes, hasLength(1));

    final leave = oldSession.leaveRide();
    await tester.pump();
    await leave;
    for (var attempt = 0; attempt < 5; attempt++) {
      await tester.pump();
    }
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    currentSession.value = newSession;
    for (var attempt = 0; attempt < 5 && channels.length < 2; attempt++) {
      await tester.pump();
    }
    expect(channels, hasLength(2));
    channels[1].emit(RideChannelConnectionState.subscribed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2));
    expect(channels[1].actions, isNot(contains('channel.dispose')));
    final eventsBeforeRelease = List<String>.of(events);

    oldClient.refreshes.single.complete(response);
    for (var attempt = 0; attempt < 5; attempt++) {
      await tester.pump();
    }
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    expect(channels[1].actions, isNot(contains('channel.dispose')));
    expect(events, eventsBeforeRelease);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('retry starts navigation after the group is connected', (
    tester,
  ) async {
    final response = {
      'ride': {...ride_fixtures.rideJson, 'status': 'active'},
      'activeRoute': ride_fixtures.canonicalRouteJson,
      'members': [ride_fixtures.memberJson],
      'locations': const [],
      'myMemberId': 'member-1',
    };
    final api = RideApi(ride_fixtures.FakeRideApiClient([response, response]));
    final session = RideSessionController(api);
    await session.join('ABCD-1234', 'Leader');
    final channel = _ControllableChannel();
    final navigation = _RetryTermsNavigationService();
    final events = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        home: LiveNavigationScreen(
          route: _route,
          sessionController: session,
          rideApi: api,
          channelFactory: ({required rideId, required memberId}) => channel,
          publisherFactory: ({
            required rideId,
            required memberId,
            required channel,
            required snapshots,
          }) => _RecordingPublisher(events, channel),
          navigationService: navigation,
          permissionService: LocationPermissionService(_GrantedPermissions()),
        ),
      ),
    );
    await tester.pump();
    channel.emit(RideChannelConnectionState.subscribed);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(events, contains('publisher.start'));
    expect(navigation.initializationCount, 1);

    await tester.tap(find.text('Review navigation terms'));
    for (
      var attempt = 0;
      attempt < 10 && navigation.initializationCount < 2;
      attempt++
    ) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      });
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(navigation.initializationCount, 2);
    expect(find.text('Review navigation terms'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await navigation.locations.close();
    await navigation.statuses.close();
  });

  testWidgets('waiting rides do not start live sharing', (tester) async {
    final session = RideSessionController(
      RideApi(
        ride_fixtures.FakeRideApiClient([
          {
            'ride': ride_fixtures.rideJson,
            'activeRoute': ride_fixtures.canonicalRouteJson,
            'members': [ride_fixtures.memberJson],
            'locations': const [],
            'myMemberId': 'member-1',
          },
        ]),
      ),
    );
    await session.join('ABCD-1234', 'Leader');
    expect(session.state.status, RideSessionStatus.waitingRoom);
    expect(session.state.ride, isNotNull);
    var channelCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: LiveNavigationScreen(
          route: _route,
          sessionController: session,
          navigationService: _TermsRequiredNavigationService(),
          permissionService: LocationPermissionService(_GrantedPermissions()),
          channelFactory: ({required rideId, required memberId}) {
            channelCalls++;
            throw StateError('waiting rides must not connect');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Review navigation terms'), findsOneWidget);
    expect(channelCalls, 0);
  });

  testWidgets(
    'channel failure leaves navigation mounted with a compact banner',
    (tester) async {
      final response = {
        'ride': {...ride_fixtures.rideJson, 'status': 'active'},
        'activeRoute': ride_fixtures.canonicalRouteJson,
        'members': [ride_fixtures.memberJson],
        'locations': const [],
        'myMemberId': 'member-1',
      };
      final client = ride_fixtures.FakeRideApiClient([response, response]);
      final api = RideApi(client);
      final session = RideSessionController(api);
      await session.join('ABCD-1234', 'Leader');
      final channel = _ControllableChannel();
      final events = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: LiveNavigationScreen(
            route: _route,
            sessionController: session,
            rideApi: api,
            channelFactory: ({required rideId, required memberId}) => channel,
            publisherFactory: ({
              required rideId,
              required memberId,
              required channel,
              required snapshots,
            }) => _RecordingPublisher(events, channel),
            groupControllerFactory:
                ({
                  required myMemberId,
                  required members,
                  required snapshots,
                  required remoteStates,
                  required connectionStates,
                }) => _RecordingGroupController(
                  myMemberId: myMemberId,
                  members: members,
                  snapshots: snapshots,
                  remoteStates: remoteStates,
                  connectionStates: connectionStates,
                  events: events,
                ),
            navigationService: _ActiveNavigationService(),
            permissionService: LocationPermissionService(_GrantedPermissions()),
            navigationHostBuilder: (mapId, onViewCreated) {
              onViewCreated(GoogleNavigationViewController(3));
              return const SizedBox(key: ValueKey('navigation-map'));
            },
          ),
        ),
      );
      await tester.pump();
      channel.emit(RideChannelConnectionState.error);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 2));

      expect(find.text('Live rider updates are unavailable.'), findsOneWidget);
      expect(find.byKey(const ValueKey('navigation-map')), findsOneWidget);
    },
  );

  testWidgets('map overlay receives approved remote riders only', (
    tester,
  ) async {
    final remoteMember = {
      ...ride_fixtures.memberJson,
      'id': 'member-2',
      'userId': 'user-2',
      'displayName': 'Rider 2',
      'role': 'member',
      'avatarPath': null,
    };
    final response = {
      'ride': {...ride_fixtures.rideJson, 'status': 'active'},
      'activeRoute': ride_fixtures.canonicalRouteJson,
      'members': [ride_fixtures.memberJson, remoteMember],
      'locations': const [],
      'myMemberId': 'member-1',
    };
    final client = ride_fixtures.FakeRideApiClient([response, response]);
    final api = RideApi(client);
    final session = RideSessionController(api);
    await session.join('ABCD-1234', 'Leader');
    final channel = _ControllableChannel();
    final applied = <List<RiderMarkerState>>[];
    final overlayEvents = <String>[];
    final oldOverlayFailure = Completer<void>();
    ValueChanged<GoogleNavigationViewController>? onMapCreated;
    var initializedMap = false;
    var overlayCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: LiveNavigationScreen(
          route: _route,
          sessionController: session,
          rideApi: api,
          channelFactory: ({required rideId, required memberId}) => channel,
          navigationService: _ActiveNavigationService(),
          permissionService: LocationPermissionService(_GrantedPermissions()),
          publisherFactory: ({
            required rideId,
            required memberId,
            required channel,
            required snapshots,
          }) => _RecordingPublisher(<String>[], channel),
          groupControllerFactory:
              ({
                required myMemberId,
                required members,
                required snapshots,
                required remoteStates,
                required connectionStates,
              }) => _RecordingGroupController(
                myMemberId: myMemberId,
                members: members,
                snapshots: snapshots,
                remoteStates: remoteStates,
                connectionStates: connectionStates,
                events: <String>[],
              ),
          overlayFactory:
              ({required map, required render, required myMemberId}) {
                overlayCount++;
                return _RecordingOverlay(
                  map: map,
                  render: render,
                  myMemberId: myMemberId,
                  events: overlayEvents,
                  appliedStates: applied,
                  applyBehavior: overlayCount == 1
                      ? () => oldOverlayFailure.future
                      : () async {},
                );
              },
          navigationHostBuilder: (mapId, onViewCreated) {
            onMapCreated = onViewCreated;
            if (!initializedMap) {
              initializedMap = true;
              onViewCreated(GoogleNavigationViewController(4));
            }
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pump();
    channel.emit(RideChannelConnectionState.subscribed);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2));
    final now = DateTime.now().toUtc();
    channel.statesController.add(
      LiveRiderState(
        memberId: 'member-2',
        latitude: 12.97,
        longitude: 77.59,
        routeProgressM: 2,
        navigationState: 'onRoute',
        routeVersion: 1,
        recordedAt: now,
      ),
    );
    channel.statesController.add(
      LiveRiderState(
        memberId: 'member-1',
        latitude: 12.97,
        longitude: 77.59,
        routeProgressM: 2,
        navigationState: 'onRoute',
        routeVersion: 1,
        recordedAt: now,
      ),
    );
    channel.statesController.add(
      LiveRiderState(
        memberId: 'unknown',
        latitude: 12.97,
        longitude: 77.59,
        routeProgressM: 2,
        navigationState: 'onRoute',
        routeVersion: 1,
        recordedAt: now,
      ),
    );
    await tester.pump();
    expect(
      applied.expand((states) => states).map((state) => state.memberId),
      contains('member-2'),
    );
    expect(
      applied.expand((states) => states).map((state) => state.memberId),
      isNot(contains('member-1')),
    );
    expect(
      applied.expand((states) => states).map((state) => state.memberId),
      isNot(contains('unknown')),
    );
    onMapCreated!(GoogleNavigationViewController(4));
    await tester.pump();
    expect(overlayCount, 1);
    final previousApplications = applied.length;
    onMapCreated!(GoogleNavigationViewController(5));
    await tester.pump();
    expect(overlayCount, 2);
    expect(overlayEvents, contains('overlay.clear'));
    expect(applied.length, greaterThan(previousApplications));
    expect(applied.last.map((state) => state.memberId), contains('member-2'));
    oldOverlayFailure.completeError(StateError('old map was disposed'));
    await tester.pump();
    expect(find.text('Live rider markers are unavailable.'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('didUpdate replaces authoritative members and snapshots', (
    tester,
  ) async {
    final members = ValueNotifier<List<RideMember>>([
      RideMember.fromJson(ride_fixtures.memberJson),
    ]);
    final events = <String>[];
    final channel = _ControllableChannel();
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder<List<RideMember>>(
          valueListenable: members,
          builder: (context, currentMembers, _) => LiveNavigationScreen(
            route: _route,
            rideId: 'ride-1',
            currentMemberId: 'member-1',
            members: currentMembers,
            channelFactory: ({required rideId, required memberId}) => channel,
            publisherFactory: ({
              required rideId,
              required memberId,
              required channel,
              required snapshots,
            }) => _RecordingPublisher(events, channel),
            groupControllerFactory:
                ({
                  required myMemberId,
                  required members,
                  required snapshots,
                  required remoteStates,
                  required connectionStates,
                }) => _RecordingGroupController(
                  myMemberId: myMemberId,
                  members: members,
                  snapshots: snapshots,
                  remoteStates: remoteStates,
                  connectionStates: connectionStates,
                  events: events,
                ),
            navigationService: _ActiveNavigationService(),
            permissionService: LocationPermissionService(_GrantedPermissions()),
            navigationHostBuilder: (mapId, onViewCreated) {
              onViewCreated(GoogleNavigationViewController(5));
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    await tester.pump();
    channel.emit(RideChannelConnectionState.subscribed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2));
    final replaceCount = events
        .where((event) => event == 'group.replace')
        .length;
    members.value = [
      RideMember.fromJson(ride_fixtures.memberJson),
      RideMember.fromJson({
        ...ride_fixtures.memberJson,
        'id': 'member-2',
        'userId': 'user-2',
        'displayName': 'Rider 2',
        'role': 'member',
      }),
    ];
    await tester.pump();
    expect(
      events.where((event) => event == 'group.replace').length,
      greaterThan(replaceCount),
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('terms failure offers a clear action to reopen the dialog', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LiveNavigationScreen(
          route: _route,
          navigationService: _TermsRequiredNavigationService(),
          permissionService: LocationPermissionService(_GrantedPermissions()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('Review and accept the navigation terms to continue.'),
      findsOneWidget,
    );
    expect(find.text('Review navigation terms'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('raw initialization diagnostics remain visible with retry', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LiveNavigationScreen(
          route: _route,
          navigationService: _DiagnosticNavigationService(),
          permissionService: LocationPermissionService(_GrantedPermissions()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Navigation diagnostics'), findsOneWidget);
    expect(find.textContaining('SDK status: NETWORK_ERROR'), findsOneWidget);
    expect(
      find.textContaining('Package detected: app.ridegether.mobile'),
      findsOneWidget,
    );
    expect(find.textContaining('Fine location granted: true'), findsOneWidget);
    expect(find.textContaining('Terms check completed: true'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });
}
