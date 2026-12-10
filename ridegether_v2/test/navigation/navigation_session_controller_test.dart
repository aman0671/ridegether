import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/navigation/application/location_permission_service.dart';
import 'package:ridegether_v2/features/navigation/application/navigation_service.dart';
import 'package:ridegether_v2/features/navigation/application/navigation_session_controller.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_location.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_gps_health.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_progress_sample.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_status.dart';
import 'package:ridegether_v2/features/rides/domain/canonical_route.dart';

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

class _CancelledDisclosurePermissions implements LocationPermissionAdapter {
  _CancelledDisclosurePermissions({
    this.backgroundRequestResult = LocationPermissionState.granted,
  });

  final LocationPermissionState backgroundRequestResult;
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
    return backgroundRequestResult;
  }
}

class _FakeNavigationService implements NavigationService {
  final locations = StreamController<NavigationLocation>.broadcast();
  final statuses = StreamController<NavigationStatus>.broadcast();
  final calls = <String>[];
  final rejoinPoints = <RoutePoint>[];
  Completer<void>? rejoinGate;

  @override
  Stream<NavigationLocation> get snappedLocations => locations.stream;

  @override
  Stream<NavigationStatus> get status => statuses.stream;

  @override
  Future<void> initialize() async => calls.add('initialize');

  @override
  Future<void> loadCanonicalRoute(CanonicalRoute route) async =>
      calls.add('load:${route.version}');

  @override
  Future<void> loadRejoinRoute({
    required RoutePoint rejoinPoint,
    required CanonicalRoute canonicalRoute,
  }) async {
    calls.add('rejoin:${canonicalRoute.version}');
    rejoinPoints.add(rejoinPoint);
    await rejoinGate?.future;
  }

  @override
  Future<void> startGuidance() async => calls.add('start');

  @override
  Future<void> stopGuidance() async => calls.add('stop');

  @override
  Future<void> dispose() async {
    calls.add('dispose');
    await locations.close();
    await statuses.close();
  }
}

class _AudioNavigationService extends _FakeNavigationService
    implements NavigationAudioController {
  final mutedValues = <bool>[];
  final audioGates = <Completer<void>>[];
  bool failNextAudio = false;

  @override
  Future<void> setAudioMuted(bool muted) async {
    calls.add('audio:$muted');
    mutedValues.add(muted);
    if (failNextAudio) {
      failNextAudio = false;
      throw StateError('audio failed');
    }
    if (audioGates.isNotEmpty) await audioGates.removeAt(0).future;
  }
}

class _GpsNavigationService extends _FakeNavigationService
    implements NavigationGpsHealthSource {
  final gps = StreamController<NavigationGpsHealth>.broadcast();
  @override
  String? gpsHealthDiagnostic;

  @override
  Stream<NavigationGpsHealth> get gpsHealth => gps.stream;

  @override
  Future<void> dispose() async {
    await gps.close();
    await super.dispose();
  }
}

const route = CanonicalRoute(
  version: 7,
  routeToken: 'route-token',
  encodedPolyline: '???_pR',
  distanceM: 1112,
  durationS: 120,
  originLat: 0,
  originLng: 0,
  destinationLat: 0,
  destinationLng: 0.01,
);

Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  late _FakeNavigationService service;
  late NavigationSessionController controller;

  setUp(() {
    service = _FakeNavigationService();
    controller = NavigationSessionController(
      navigationService: service,
      permissionService: LocationPermissionService(_GrantedPermissions()),
      route: route,
    );
  });

  tearDown(() async {
    await controller.dispose();
  });

  test(
    'disclosure cancellation stops before navigation service startup',
    () async {
      final permissions = _CancelledDisclosurePermissions();
      controller = NavigationSessionController(
        navigationService: service,
        permissionService: LocationPermissionService(permissions),
        requestBackgroundLocationDisclosure: () async {
          permissions.calls.add('disclosure');
          return false;
        },
        route: route,
      );

      await controller.start();

      expect(controller.currentStatus, NavigationStatus.permissionCancelled);
      expect(await controller.permissionReady, isFalse);
      expect(permissions.calls, [
        'foreground',
        'backgroundStatus',
        'disclosure',
      ]);
      expect(service.calls, isEmpty);
    },
  );

  test('active route replacement updates guidance without disposing the controller', () async {
    final start = controller.start();
    await settle();
    service.locations.add(
      NavigationLocation(
        latitude: 0,
        longitude: 0,
        recordedAt: DateTime.utc(2026, 12, 2),
      ),
    );
    await start;
    final samples = <NavigationProgressSample>[];
    final subscription = controller.progressSamples.listen(samples.add);
    final replacement = CanonicalRoute(
      version: 8,
      routeToken: 'replacement-token',
      encodedPolyline: route.encodedPolyline,
      distanceM: 1200,
      durationS: 150,
      originLat: route.originLat,
      originLng: route.originLng,
      destinationLat: route.destinationLat,
      destinationLng: route.destinationLng,
      travelMode: route.travelMode,
    );

    await controller.replaceCanonicalRoute(replacement);
    service.locations.add(
      NavigationLocation(
        latitude: 0,
        longitude: 0.001,
        recordedAt: DateTime.utc(2026, 12, 2, 0, 0, 1),
      ),
    );
    await settle();

    expect(service.calls, ['initialize', 'load:7', 'start', 'load:8', 'start']);
    expect(controller.currentStatus, NavigationStatus.onRoute);
    expect(samples.last.routeVersion, 8);
    expect(service.calls.contains('dispose'), isFalse);
    await subscription.cancel();
  });

  test(
    'background permission denial after Continue stops navigation startup',
    () async {
      final permissions = _CancelledDisclosurePermissions(
        backgroundRequestResult: LocationPermissionState.denied,
      );
      controller = NavigationSessionController(
        navigationService: service,
        permissionService: LocationPermissionService(permissions),
        requestBackgroundLocationDisclosure: () async {
          permissions.calls.add('disclosure');
          return true;
        },
        route: route,
      );

      await controller.start();

      expect(controller.currentStatus, NavigationStatus.permissionDenied);
      expect(permissions.calls, [
        'foreground',
        'backgroundStatus',
        'disclosure',
        'backgroundRequest',
      ]);
      expect(service.calls, isEmpty);
    },
  );

  test('invalid server route fails after permission readiness without starting navigation', () async {
    controller = NavigationSessionController(
      navigationService: service,
      permissionService: LocationPermissionService(_GrantedPermissions()),
      route: const CanonicalRoute(
        version: 8,
        routeToken: 'invalid-route-token',
        encodedPolyline: 'not-a-valid-polyline',
        distanceM: 100,
        durationS: 10,
        originLat: 0,
        originLng: 0,
        destinationLat: 0,
        destinationLng: 0.01,
      ),
    );

    await expectLater(
      controller.start(),
      throwsA(
        isA<NavigationException>().having(
          (error) => error.code,
          'code',
          NavigationErrorCode.routeRejected,
        ),
      ),
    );

    expect(await controller.permissionReady, isTrue);
    expect(controller.currentStatus, NavigationStatus.error);
    expect(service.calls, isEmpty);
  });

  test(
    'stopped guidance cannot restart from later off-route samples',
    () async {
      final start = controller.start();
      await settle();
      service.locations.add(
        const NavigationLocation(latitude: 0, longitude: 0),
      );
      await start;
      await controller.stopGuidance();
      final samples = <Object>[];
      final subscription = controller.progressSamples.listen(samples.add);
      for (var i = 0; i < 4; i++) {
        service.locations.add(
          const NavigationLocation(latitude: 1, longitude: 1),
        );
        await settle();
      }
      expect(service.calls.where((call) => call == 'start'), hasLength(1));
      expect(samples, hasLength(4));
      await subscription.cancel();
    },
  );

  test(
    'stopping while rejoin is loading invalidates its guidance restart',
    () async {
      final start = controller.start();
      await settle();
      service.locations.add(
        const NavigationLocation(latitude: 0, longitude: 0),
      );
      await start;
      service.rejoinGate = Completer<void>();
      for (var i = 0; i < 3; i++) {
        service.locations.add(
          const NavigationLocation(latitude: 1, longitude: 1),
        );
        await settle();
      }
      expect(service.rejoinPoints, hasLength(1));
      await controller.stopGuidance();
      service.rejoinGate!.complete();
      await settle();
      expect(service.calls.where((call) => call == 'start'), hasLength(1));
    },
  );

  test(
    'waits for the first valid snapped location before loading route',
    () async {
      final start = controller.start();
      await settle();

      expect(service.calls, <String>['initialize']);
      expect(controller.currentStatus, NavigationStatus.waitingForLocation);

      service.locations.add(
        const NavigationLocation(latitude: double.nan, longitude: 0),
      );
      await settle();
      expect(service.calls, <String>['initialize']);

      service.locations.add(
        const NavigationLocation(latitude: 0, longitude: 0.001),
      );
      await start;

      expect(service.calls, <String>['initialize', 'load:7', 'start']);
      expect(controller.currentStatus, NavigationStatus.onRoute);
    },
  );

  test(
    'emits the first valid road-snapped location with its route progress',
    () async {
      final sample = controller.progressSamples.first;
      final start = controller.start();
      await settle();

      service.locations.add(
        const NavigationLocation(
          latitude: 0,
          longitude: 0.001,
          accuracyM: 4.2,
          headingDeg: 90,
          speedMps: 8.5,
        ),
      );

      final progress = await sample;
      await start;

      expect(progress.location.latitude, 0);
      expect(progress.location.longitude, 0.001);
      expect(progress.location.accuracyM, 4.2);
      expect(progress.location.headingDeg, 90);
      expect(progress.location.speedMps, 8.5);
      expect(progress.routeProgressM, closeTo(111.2, 0.1));
      expect(progress.routeVersion, 7);
      expect(progress.navigationState, NavigationStatus.waitingForLocation);
    },
  );

  test(
    'does not emit invalid locations and closes progress samples on dispose',
    () async {
      final done = expectLater(controller.progressSamples, emitsDone);
      final start = controller.start();
      await settle();

      service.locations.add(
        const NavigationLocation(latitude: double.nan, longitude: 0),
      );
      await settle();

      await controller.dispose();
      await start;
      await done;
    },
  );

  test(
    'requires three off-route samples before loading a forward rejoin',
    () async {
      final start = controller.start();
      await settle();
      service.locations.add(
        const NavigationLocation(latitude: 0, longitude: 0.001),
      );
      await start;

      service.locations.add(
        const NavigationLocation(latitude: 0.001, longitude: 0.003),
      );
      service.locations.add(
        const NavigationLocation(latitude: 0.001, longitude: 0.0035),
      );
      await settle();
      expect(service.rejoinPoints, isEmpty);
      expect(controller.currentStatus, NavigationStatus.onRoute);

      service.locations.add(
        const NavigationLocation(latitude: 0.001, longitude: 0.004),
      );
      await settle();
      await settle();

      expect(service.calls.where((call) => call == 'rejoin:7'), hasLength(1));
      expect(service.rejoinPoints.single.longitude, greaterThan(0.004));
      expect(controller.currentStatus, NavigationStatus.rejoining);
    },
  );

  test(
    'requires three forward on-route samples before resuming canonical route',
    () async {
      final start = controller.start();
      await settle();
      service.locations.add(
        const NavigationLocation(latitude: 0, longitude: 0.001),
      );
      await start;

      for (var i = 0; i < 3; i++) {
        service.locations.add(
          NavigationLocation(latitude: 0.001, longitude: 0.003 + i * 0.0002),
        );
      }
      await settle();
      await settle();
      expect(controller.currentStatus, NavigationStatus.rejoining);

      service.locations.add(
        const NavigationLocation(latitude: 0, longitude: 0.004),
      );
      service.locations.add(
        const NavigationLocation(latitude: 0, longitude: 0.0042),
      );
      await settle();
      expect(service.calls.where((call) => call == 'load:7'), hasLength(1));

      service.locations.add(
        const NavigationLocation(latitude: 0, longitude: 0.0044),
      );
      await settle();
      await settle();

      expect(service.calls.where((call) => call == 'load:7'), hasLength(2));
      expect(controller.currentStatus, NavigationStatus.onRoute);
    },
  );

  test('stops guidance before disposing the navigation service', () async {
    final start = controller.start();
    await settle();
    service.locations.add(
      const NavigationLocation(latitude: 0, longitude: 0.001),
    );
    await start;

    await controller.dispose();

    expect(service.calls.sublist(service.calls.length - 2), <String>[
      'stop',
      'dispose',
    ]);
  });

  test(
    'disposes native tracking before downstream stream closure can block',
    () async {
      final start = controller.start();
      await settle();
      service.locations.add(
        const NavigationLocation(latitude: 0, longitude: 0.001),
      );
      await start;
      final progress = controller.progressSamples.listen((_) {});
      progress.pause();

      final disposal = controller.dispose();
      await settle();
      final nativeTrackingStopped = service.calls.contains('dispose');
      progress.resume();
      await progress.cancel();
      await disposal;

      expect(nativeTrackingStopped, isTrue);
    },
  );

  test('applies the ride audio choice before every guidance start', () async {
    final audioService = _AudioNavigationService();
    final audioController = NavigationSessionController(
      navigationService: audioService,
      permissionService: LocationPermissionService(_GrantedPermissions()),
      route: route,
    );
    final start = audioController.start();
    await settle();
    expect(
      audioService.calls,
      containsAllInOrder(['initialize', 'audio:true']),
    );
    expect(audioService.calls, isNot(contains('start')));
    audioService.locations.add(
      const NavigationLocation(latitude: 0, longitude: 0.001),
    );
    await start;

    expect(audioService.calls, containsAllInOrder(['audio:true', 'start']));
    await audioController.setAudioMuted(false);

    for (var i = 0; i < 3; i++) {
      audioService.locations.add(
        NavigationLocation(latitude: 0.001, longitude: 0.003 + i * 0.0002),
      );
      await settle();
    }
    await settle();
    expect(
      audioService.calls,
      containsAllInOrder(['rejoin:7', 'audio:false', 'start']),
    );
    await audioController.dispose();
  });

  test('guidance audio and user changes cannot overwrite each other', () async {
    final audioService = _AudioNavigationService();
    final audioController = NavigationSessionController(
      navigationService: audioService,
      permissionService: LocationPermissionService(_GrantedPermissions()),
      route: route,
    );
    final initialAudioGate = Completer<void>();
    audioService.audioGates.add(initialAudioGate);
    final start = audioController.start();
    await settle();
    expect(audioService.mutedValues, [true]);

    final unmute = audioController.setAudioMuted(false);
    await settle();
    expect(audioService.mutedValues, [true]);
    initialAudioGate.complete();
    await unmute;
    await settle();
    audioService.locations.add(
      const NavigationLocation(latitude: 0, longitude: 0.001),
    );
    await start;

    expect(audioService.mutedValues.last, isFalse);
    expect(audioController.desiredAudioMuted, isFalse);
    await audioController.dispose();
  });

  test(
    'rapid audio requests finish in order with the last value winning',
    () async {
      final audioService = _AudioNavigationService();
      final audioController = NavigationSessionController(
        navigationService: audioService,
        permissionService: LocationPermissionService(_GrantedPermissions()),
        route: route,
        initialAudioMuted: false,
      );
      final firstGate = Completer<void>();
      audioService.audioGates.add(firstGate);

      final first = audioController.setAudioMuted(true);
      final second = audioController.setAudioMuted(false);
      await settle();
      expect(audioService.mutedValues, [true]);
      firstGate.complete();
      await first;
      await second;

      expect(audioService.mutedValues, [true, false]);
      expect(audioController.desiredAudioMuted, isFalse);
      await audioController.dispose();
    },
  );

  test('native audio failure leaves the ride choice unchanged', () async {
    final audioService = _AudioNavigationService()..failNextAudio = true;
    final audioController = NavigationSessionController(
      navigationService: audioService,
      permissionService: LocationPermissionService(_GrantedPermissions()),
      route: route,
      initialAudioMuted: false,
    );

    await expectLater(audioController.setAudioMuted(true), throwsStateError);
    expect(audioController.desiredAudioMuted, isFalse);
    await audioController.dispose();
  });

  test('reports GPS loss and recovers on a valid snapped location', () async {
    final gpsService = _GpsNavigationService();
    final gpsController = NavigationSessionController(
      navigationService: gpsService,
      permissionService: LocationPermissionService(_GrantedPermissions()),
      route: route,
    );
    final health = <NavigationGpsHealth>[];
    final subscription = gpsController.gpsHealth.listen(health.add);
    final start = gpsController.start();
    await settle();
    gpsService.locations.add(
      const NavigationLocation(latitude: 0, longitude: 0.001),
    );
    await start;

    gpsService.gps.add(NavigationGpsHealth.lost);
    await settle();
    expect(gpsController.currentGpsHealth, NavigationGpsHealth.lost);

    gpsService.locations.add(
      const NavigationLocation(latitude: 0, longitude: 0.002),
    );
    await settle();
    expect(gpsController.currentGpsHealth, NavigationGpsHealth.available);
    expect(
      health,
      containsAllInOrder([
        NavigationGpsHealth.available,
        NavigationGpsHealth.lost,
        NavigationGpsHealth.available,
      ]),
    );

    await subscription.cancel();
    await gpsController.dispose();
  });

  test('deduplicates GPS events without restarting guidance', () async {
    final gpsService = _GpsNavigationService();
    final gpsController = NavigationSessionController(
      navigationService: gpsService,
      permissionService: LocationPermissionService(_GrantedPermissions()),
      route: route,
    );
    final health = <NavigationGpsHealth>[];
    final subscription = gpsController.gpsHealth.listen(health.add);
    final start = gpsController.start();
    await settle();
    gpsService.locations.add(
      const NavigationLocation(latitude: 0, longitude: 0.001),
    );
    await start;

    gpsService.gps
      ..add(NavigationGpsHealth.lost)
      ..add(NavigationGpsHealth.lost);
    await settle();

    expect(
      health.where((value) => value == NavigationGpsHealth.lost),
      hasLength(1),
    );
    expect(gpsService.calls.where((call) => call == 'start'), hasLength(1));
    await subscription.cancel();
    await gpsController.dispose();
  });

  test('exposes GPS listener diagnostics without failing guidance', () async {
    final gpsService = _GpsNavigationService()
      ..gpsHealthDiagnostic = 'listener unavailable';
    final gpsController = NavigationSessionController(
      navigationService: gpsService,
      permissionService: LocationPermissionService(_GrantedPermissions()),
      route: route,
    );
    final start = gpsController.start();
    await settle();
    gpsService.locations.add(
      const NavigationLocation(latitude: 0, longitude: 0.001),
    );
    await start;

    expect(gpsController.currentStatus, NavigationStatus.onRoute);
    expect(gpsController.gpsHealthDiagnostic, 'listener unavailable');
    await gpsController.dispose();
  });

  test('ignores late GPS events after disposal', () async {
    final gpsService = _GpsNavigationService();
    final gpsController = NavigationSessionController(
      navigationService: gpsService,
      permissionService: LocationPermissionService(_GrantedPermissions()),
      route: route,
    );
    final start = gpsController.start();
    await settle();
    gpsService.locations.add(
      const NavigationLocation(latitude: 0, longitude: 0.001),
    );
    await start;
    await gpsController.dispose();

    expect(
      () => gpsService.gps.add(NavigationGpsHealth.lost),
      throwsStateError,
    );
  });
}
