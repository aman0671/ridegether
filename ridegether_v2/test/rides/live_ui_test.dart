import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:zxing2/qrcode.dart' as zxing;
import 'package:ridegether_v2/app.dart';
import 'package:ridegether_v2/core/api/api_failure.dart';
import 'package:ridegether_v2/core/navigation/app_router.dart';
import 'package:ridegether_v2/core/widgets/brand_gradient_button.dart';
import 'package:ridegether_v2/features/android_auto/application/car_phone_setup_gate.dart';
import 'package:ridegether_v2/features/group_riding/data/rider_avatar_repository.dart';
import 'package:ridegether_v2/features/group_riding/presentation/avatar_picker_field.dart';
import 'package:ridegether_v2/features/navigation/application/current_location_provider.dart';
import 'package:ridegether_v2/features/rides/application/ride_session_controller.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';
import 'package:ridegether_v2/features/rides/presentation/active_route_change_sheet.dart';
import 'package:ridegether_v2/features/rides/presentation/create_ride_screen.dart';
import 'package:ridegether_v2/features/rides/presentation/live_ride_session_screen.dart';
import 'package:ridegether_v2/features/rides/presentation/route_waypoint_picker_sheet.dart';

import 'ride_session_controller_test.dart' as f;

import 'package:ridegether_v2/features/rides/presentation/route_choice_screen.dart';

class FakeCurrentLocationProvider implements CurrentLocationProvider {
  var calls = 0;

  @override
  Future<DeviceLocation> getCurrentLocation() async {
    calls++;
    return const DeviceLocation(latitude: 28.6139, longitude: 77.2090);
  }
}

class ReadyPhoneSetupGate implements CarPhoneSetupReadinessGate {
  @override
  Future<CarPhoneSetupReadiness> readinessFor(
    CarPhoneSetupOperation operation, {
    bool usesCurrentLocation = false,
  }) async => const CarPhoneSetupReadiness.allowed();
}

class PendingCurrentLocationProvider implements CurrentLocationProvider {
  final completer = Completer<DeviceLocation>();
  var calls = 0;

  @override
  Future<DeviceLocation> getCurrentLocation() {
    calls++;
    return completer.future;
  }
}

class FailingCurrentLocationProvider implements CurrentLocationProvider {
  @override
  Future<DeviceLocation> getCurrentLocation() =>
      Future.error(const CurrentLocationException('Location unavailable'));
}

class SequencedCurrentLocationProvider implements CurrentLocationProvider {
  SequencedCurrentLocationProvider(this.locations);
  final List<DeviceLocation> locations;
  var calls = 0;

  @override
  Future<DeviceLocation> getCurrentLocation() async => locations[calls++];
}

class SearchFailureClient implements RideApiClient {
  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async => {
    'error': 'server_error',
  };
}

class PendingWaypointRouteClient implements RideApiClient {
  final pendingRoute = Completer<Map<String, dynamic>>();
  var routeRequests = 0;

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    if (body['action'] == 'join') {
      return {
        'ride': f.rideJson,
        'activeRoute': {
          ...f.canonicalRouteJson,
          'waypoints': [
            {'placeId': 'fuel', 'name': 'Fuel', 'lat': 12.0, 'lng': 77.0},
            {'placeId': 'rest', 'name': 'Rest', 'lat': 13.0, 'lng': 78.0},
          ],
        },
        'members': [f.memberJson],
        'myMemberId': 'member-1',
      };
    }
    if (body['action'] == 'route_options') {
      if (routeRequests++ > 0) return pendingRoute.future;
      return {
        'candidates': [
          {
            'routeToken': 'initial-token',
            'encodedPolyline': '???_pR',
            'distanceM': 1000,
            'durationS': 600,
          },
        ],
      };
    }
    throw StateError('Unexpected action: ${body['action']}');
  }
}

class PendingRouteModeClient implements RideApiClient {
  final modeChange = Completer<Map<String, dynamic>>();

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    switch (body['action']) {
      case 'join':
        return {
          'ride': {...f.rideJson, 'travelMode': 'TWO_WHEELER'},
          'activeRoute': {
            ...f.canonicalRouteJson,
            'waypoints': [
              {'placeId': 'fuel', 'name': 'Fuel', 'lat': 12.0, 'lng': 77.0},
            ],
          },
          'members': [f.memberJson],
          'myMemberId': 'member-1',
        };
      case 'route_options':
        return {'candidates': <Map<String, dynamic>>[]};
      case 'set_travel_mode':
        return modeChange.future;
    }
    throw StateError('Unexpected action: ${body['action']}');
  }
}

class PendingActiveRouteClient implements RideApiClient {
  final calls = <Map<String, dynamic>>[];
  final routePreview = Completer<Map<String, dynamic>>();

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    calls.add(body);
    switch (body['action']) {
      case 'join':
        return {
          'ride': {...f.rideJson, 'status': 'active'},
          'activeRoute': f.canonicalRouteJson,
          'members': [f.memberJson],
          'myMemberId': 'member-1',
        };
      case 'active_route_options':
        return routePreview.future;
      case 'place_search':
        return {'suggestions': <Map<String, dynamic>>[]};
    }
    throw StateError('Unexpected action: ${body['action']}');
  }
}

class RouteRetryClient implements RideApiClient {
  RouteRetryClient(this.loseResponse);

  final bool loseResponse;
  final calls = <Map<String, dynamic>>[];
  bool committed = false;
  bool failRefresh = false;
  int stateVersion = 1;
  String progressStatus = 'en_route';
  String rideId = 'ride-1';
  bool memberIsLeader = true;
  bool rejectOtherCandidate = false;
  Map<String, dynamic>? committedRequest;

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    calls.add(body);
    switch (body['action']) {
      case 'join':
      case 'state':
        if (failRefresh) {
          failRefresh = false;
          throw const ApiFailure('Refresh failed');
        }
        final version = stateVersion;
        return {
          'ride': {
            ...f.rideJson,
            'id': rideId,
            'status': 'active',
            'activeRouteVersion': version,
          },
          'activeRoute': {...f.canonicalRouteJson, 'version': version},
          'members': [
            {...f.memberJson, 'role': memberIsLeader ? 'leader' : 'rider'},
          ],
          'myMemberId': 'member-1',
          'routeProgress': {
            'routeVersion': version,
            'nextStopIndex': 0,
            'status': progressStatus,
            'arrivedMemberIds': <String>[],
          },
        };
      case 'active_route_options':
        return {
          'baseRouteVersion': 1,
          'origin': {'placeId': '', 'name': 'Current', 'lat': 1.0, 'lng': 2.0},
          'destination': {
            'placeId': 'dest',
            'name': 'Destination',
            'lat': 3.0,
            'lng': 4.0,
          },
          'waypoints': <Object>[],
          'candidates': [
            {
              'routeToken': 'token',
              'encodedPolyline': 'encoded',
              'distanceM': 1000,
              'durationS': 600,
            },
            {
              'routeToken': 'second',
              'encodedPolyline': 'other',
              'distanceM': 2000,
              'durationS': 900,
            },
          ],
        };
      case 'replace_active_route':
        if (!committed) {
          committed = true;
          committedRequest = body;
          if (loseResponse) throw const ApiFailure('Response lost');
          failRefresh = true;
        } else if (rejectOtherCandidate &&
            body['operationId'] != committedRequest!['operationId']) {
          throw const ApiFailure(
            'Route changed',
            code: 'route_version_mismatch',
          );
        }
        return {
          'activeRoute': {...f.canonicalRouteJson, 'version': 2},
        };
    }
    throw StateError('Unexpected action: ${body['action']}');
  }
}

class PendingPlaceSearchClient implements RideApiClient {
  final calls = <Map<String, dynamic>>[];
  final search = Completer<Map<String, dynamic>>();

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) {
    calls.add(body);
    return search.future;
  }
}

class ChangingStateClient implements RideApiClient {
  bool started = false;
  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async => {
    'ride': {...f.rideJson, 'status': started ? 'active' : 'waiting'},
    'activeRoute': null,
    'members': [f.memberJson],
    'myMemberId': 'member-2',
  };
}

class WaitingRoomClient implements RideApiClient {
  WaitingRoomClient({
    required this.status,
    required this.myMemberId,
    required this.members,
    this.activeRoute = f.canonicalRouteJson,
    this.leaveFailure = false,
  });

  final String status;
  final String myMemberId;
  final List<Map<String, dynamic>> members;
  final Map<String, dynamic>? activeRoute;
  final bool leaveFailure;
  final calls = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    calls.add(body);
    switch (body['action']) {
      case 'join':
      case 'state':
        return {
          'ride': {...f.rideJson, 'status': status},
          'activeRoute': activeRoute,
          'members': members,
          'myMemberId': myMemberId,
        };
      case 'route_options':
        return {'candidates': <Map<String, dynamic>>[]};
      case 'leave':
        return leaveFailure ? {'error': 'server_error'} : {'left': true};
    }
    throw StateError('Unexpected action: ${body['action']}');
  }
}

const waitingMemberJson = {
  'id': 'member-2',
  'rideId': 'ride-1',
  'userId': 'rider-2',
  'displayName': 'Aman Kumar',
  'role': 'member',
  'joinedAt': '2026-09-13T10:01:00.000Z',
  'avatarPath': null,
};

Future<AppRouter> openWaitingRoom(
  WidgetTester tester,
  WaitingRoomClient client,
) async {
  final appRouter = AppRouter(RideApi(client));
  await appRouter.sessionController.join('ABCD-1234', 'Rider');
  appRouter.router.go('/ride/ride-1/waiting');
  await tester.pumpWidget(RideGetherApp(router: appRouter.router));
  await tester.pumpAndSettle();
  return appRouter;
}

Future<void> disposeWaitingRoom(
  WidgetTester tester,
  AppRouter appRouter,
) async {
  await tester.pumpWidget(const SizedBox());
  appRouter.router.dispose();
  appRouter.sessionController.dispose();
}

class AvatarFlowClient implements RideApiClient {
  AvatarFlowClient({
    this.joinStatus = 'waiting',
    this.withRouteCandidate = false,
  });

  final String joinStatus;
  final bool withRouteCandidate;
  int setAvatarCalls = 0;
  Map<String, dynamic> _ride = Map<String, dynamic>.from(f.rideJson);
  Map<String, dynamic>? _activeRoute;
  final calls = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    calls.add(body);
    switch (body['action']) {
      case 'place_search':
        return {
          'suggestions': [
            {
              'placeId': '${body['input']}-id',
              'description': '${body['input']} result',
            },
          ],
        };
      case 'place_details':
        return {
          'place': {
            'placeId': body['placeId'],
            'name': body['placeId'],
            'lat': 12.0,
            'lng': 77.0,
          },
        };
      case 'create':
        _ride = {
          ...f.rideJson,
          'originPlaceId': body['originPlaceId'],
          'originName': body['originName'],
          'originLat': body['originLat'],
          'originLng': body['originLng'],
          'destinationPlaceId': body['destinationPlaceId'],
          'destinationName': body['destinationName'],
          'destinationLat': body['destinationLat'],
          'destinationLng': body['destinationLng'],
          'travelMode': body['travelMode'],
        };
        return {'ride': _ride, 'member': f.memberJson};
      case 'join':
      case 'state':
        return {
          'ride': {..._ride, 'status': joinStatus},
          'activeRoute': _activeRoute,
          'members': [f.memberJson],
          'myMemberId': 'member-1',
        };
      case 'update_ride_details':
        _ride = {
          ..._ride,
          'originPlaceId': body['originPlaceId'],
          'originName': body['originName'],
          'originLat': body['originLat'],
          'originLng': body['originLng'],
          'destinationPlaceId': body['destinationPlaceId'],
          'destinationName': body['destinationName'],
          'destinationLat': body['destinationLat'],
          'destinationLng': body['destinationLng'],
          'activeRouteVersion': null,
        };
        _activeRoute = null;
        return {'ride': _ride};
      case 'set_travel_mode':
        _ride = {
          ..._ride,
          'travelMode': body['travelMode'],
          'activeRouteVersion': null,
        };
        _activeRoute = null;
        return {'ride': _ride};
      case 'route_options':
        return {
          'candidates': withRouteCandidate
              ? <Map<String, dynamic>>[
                  {
                    'routeToken': 'token-1',
                    'encodedPolyline': '???_pR',
                    'distanceM': 1000,
                    'durationS': 600,
                  },
                ]
              : <Map<String, dynamic>>[],
        };
      case 'select_route':
        _activeRoute = Map<String, dynamic>.from(f.canonicalRouteJson);
        return {'activeRoute': _activeRoute};
      case 'set_avatar':
        setAvatarCalls++;
        return {};
    }
    throw StateError('Unexpected action: ${body['action']}');
  }
}

class UiAvatarPicker implements RiderAvatarPicker {
  UiAvatarPicker({
    this.file,
    this.error,
    this.recoveredFile,
    this.recoveryError,
  });

  final XFile? file;
  final Object? error;
  final XFile? recoveredFile;
  final Object? recoveryError;
  ImageSource? lastSource;

  @override
  Future<XFile?> pickImage(ImageSource source) async {
    lastSource = source;
    if (error case final error?) throw error;
    return file;
  }

  @override
  Future<XFile?> retrieveLostImage() async {
    if (recoveryError case final error?) throw error;
    return recoveredFile;
  }
}

class UiAvatarProcessor implements RiderAvatarImageProcessor {
  @override
  Future<Uint8List> encodeJpeg(
    XFile file, {
    required int maxDimension,
    required int quality,
  }) async => Uint8List.fromList([0xff, 0xd8, 0xff, 0xd9]);
}

class UiAvatarStorage implements RiderAvatarStorage {
  UiAvatarStorage({this.uploadError});

  Object? uploadError;
  int uploadCalls = 0;
  int downloadCalls = 0;
  Uint8List downloaded = Uint8List.fromList([1]);

  @override
  Future<Uint8List> download({
    required String bucket,
    required String path,
  }) async {
    downloadCalls++;
    return downloaded;
  }

  @override
  Future<void> upload({
    required String bucket,
    required String path,
    required Uint8List bytes,
    required String contentType,
    required bool upsert,
  }) async {
    uploadCalls++;
    if (uploadError case final error?) throw error;
  }
}

RiderAvatarRepository avatarRepository(
  RideApi api, {
  UiAvatarPicker? picker,
  UiAvatarStorage? storage,
}) => RiderAvatarRepository(
  picker: picker ?? UiAvatarPicker(),
  storage: storage ?? UiAvatarStorage(),
  processor: UiAvatarProcessor(),
  rideApi: api,
  authenticatedUserId: () => 'user-1',
);

Future<void> fillCreateForm(WidgetTester tester) async {
  await tester.enterText(
    find.byKey(const Key('createDisplayNameField')),
    'Leader',
  );
  await tester.enterText(
    find.descendant(
      of: find.byKey(const Key('createOriginField')),
      matching: find.byType(TextField),
    ),
    'Origin',
  );
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
  await tester.tap(find.text('Origin result'));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.descendant(
      of: find.byKey(const Key('createDestinationField')),
      matching: find.byType(TextField),
    ),
    'Destination',
  );
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
  await tester.tap(find.text('Destination result'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('home follows a waiting ride restored by the shared runtime', (
    tester,
  ) async {
    final api = RideApi(
      WaitingRoomClient(
        status: 'waiting',
        myMemberId: 'member-2',
        members: [waitingMemberJson],
      ),
    );
    final appRouter = AppRouter(api);
    await tester.pumpWidget(RideGetherApp(router: appRouter.router));
    await tester.pumpAndSettle();

    await appRouter.sessionController.restoreActiveRide('ride-1', 'member-2');
    await tester.pumpAndSettle();

    expect(
      appRouter.router.routerDelegate.currentConfiguration.last.matchedLocation,
      '/ride/ride-1/waiting',
    );
    await tester.pumpWidget(const SizedBox());
    appRouter.router.dispose();
    appRouter.sessionController.dispose();
  });

  testWidgets('avatar field offers camera, gallery, preview, and remove', (
    tester,
  ) async {
    final api = RideApi(AvatarFlowClient());
    final picker = UiAvatarPicker(
      file: XFile.fromData(Uint8List.fromList([1, 2, 3])),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AvatarPickerField(
            repository: avatarRepository(api, picker: picker),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('avatarCameraButton')));
    await tester.pumpAndSettle();
    expect(picker.lastSource, ImageSource.camera);
    expect(find.byKey(const Key('avatarPreview')), findsOneWidget);
    await tester.tap(find.byKey(const Key('avatarRemoveButton')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('avatarPreview')), findsNothing);
    await tester.tap(find.byKey(const Key('avatarGalleryButton')));
    await tester.pumpAndSettle();
    expect(picker.lastSource, ImageSource.gallery);
  });

  testWidgets('avatar field restores an Android lost image on startup', (
    tester,
  ) async {
    final api = RideApi(AvatarFlowClient());
    final picker = UiAvatarPicker(
      recoveredFile: XFile.fromData(Uint8List.fromList([1, 2, 3])),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AvatarPickerField(
            repository: avatarRepository(api, picker: picker),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('avatarPreview')), findsOneWidget);
  });

  testWidgets('lost image recovery errors stay inline and non-blocking', (
    tester,
  ) async {
    final api = RideApi(AvatarFlowClient());
    final picker = UiAvatarPicker(recoveryError: Exception('recovery failed'));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AvatarPickerField(
            repository: avatarRepository(api, picker: picker),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('Could not restore your photo. You can continue without it.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('avatarGalleryButton')), findsOneWidget);
  });

  testWidgets('abandoned Create selection is not uploaded from Join', (
    tester,
  ) async {
    final client = AvatarFlowClient();
    final api = RideApi(client);
    final storage = UiAvatarStorage();
    final picker = UiAvatarPicker(
      file: XFile.fromData(Uint8List.fromList([1, 2, 3])),
    );
    final appRouter = AppRouter(
      api,
      avatarRepository: avatarRepository(api, picker: picker, storage: storage),
    );
    await tester.pumpWidget(RideGetherApp(router: appRouter.router));
    await tester.tap(find.text('Create Ride'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('avatarGalleryButton')));
    await tester.pumpAndSettle();

    appRouter.router.go('/join');
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('joinCodeField')), 'ABCD-1234');
    await tester.enterText(
      find.byKey(const Key('joinDisplayNameField')),
      'Rider',
    );
    await tester.tap(find.text('Join'));
    await tester.pumpAndSettle();

    expect(
      appRouter.router.routeInformationProvider.value.uri.path,
      '/ride/ride-1/waiting',
    );
    expect(storage.uploadCalls, 0);
    expect(client.setAvatarCalls, 0);
    await tester.pumpWidget(const SizedBox());
    appRouter.router.dispose();
    appRouter.sessionController.dispose();
  });

  testWidgets('opening a new ride form clears the avatar byte cache', (
    tester,
  ) async {
    final api = RideApi(AvatarFlowClient());
    final storage = UiAvatarStorage();
    final avatars = avatarRepository(api, storage: storage);
    expect(await avatars.load('user-2/avatar.jpg'), [1]);
    storage.downloaded = Uint8List.fromList([2]);
    final appRouter = AppRouter(api, avatarRepository: avatars);
    await tester.pumpWidget(RideGetherApp(router: appRouter.router));

    await tester.tap(find.text('Join Ride'));
    await tester.pumpAndSettle();

    expect(await avatars.load('user-2/avatar.jpg'), [2]);
    expect(storage.downloadCalls, 2);
    await tester.pumpWidget(const SizedBox());
    appRouter.router.dispose();
    appRouter.sessionController.dispose();
  });

  testWidgets('avatar selection failure is inline and does not block joining', (
    tester,
  ) async {
    final api = RideApi(AvatarFlowClient());
    final picker = UiAvatarPicker(error: Exception('picker failed'));
    final appRouter = AppRouter(
      api,
      avatarRepository: avatarRepository(api, picker: picker),
      routeMapBuilder: (_, _, _) => const SizedBox(),
    );
    await tester.pumpWidget(RideGetherApp(router: appRouter.router));
    await tester.tap(find.text('Join Ride'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('avatarGalleryButton')));
    await tester.pumpAndSettle();
    expect(
      find.text('Could not add that photo. You can continue without it.'),
      findsOneWidget,
    );
    await tester.enterText(find.byKey(const Key('joinCodeField')), 'ABCD-1234');
    await tester.enterText(
      find.byKey(const Key('joinDisplayNameField')),
      'Rider',
    );

    await tester.tap(find.text('Join'));
    await tester.pumpAndSettle();

    expect(
      appRouter.router.routeInformationProvider.value.uri.path,
      '/ride/ride-1/waiting',
    );
    await tester.pumpWidget(const SizedBox());
    appRouter.router.dispose();
    appRouter.sessionController.dispose();
  });

  testWidgets('join without a photo still opens the waiting room', (
    tester,
  ) async {
    final api = RideApi(AvatarFlowClient());
    final appRouter = AppRouter(api, avatarRepository: avatarRepository(api));
    await tester.pumpWidget(RideGetherApp(router: appRouter.router));
    await tester.tap(find.text('Join Ride'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('joinCodeField')), 'ABCD-1234');
    await tester.enterText(
      find.byKey(const Key('joinDisplayNameField')),
      'Rider',
    );

    await tester.tap(find.text('Join'));
    await tester.pumpAndSettle();

    expect(
      appRouter.router.routeInformationProvider.value.uri.path,
      '/ride/ride-1/waiting',
    );
    await tester.pumpWidget(const SizedBox());
    appRouter.router.dispose();
    appRouter.sessionController.dispose();
  });

  testWidgets('create without a photo still opens route choice', (
    tester,
  ) async {
    final client = AvatarFlowClient();
    final api = RideApi(client);
    final appRouter = AppRouter(api, avatarRepository: avatarRepository(api));
    await tester.pumpWidget(RideGetherApp(router: appRouter.router));
    await tester.tap(find.text('Create Ride'));
    await tester.pumpAndSettle();
    await fillCreateForm(tester);

    await tester.tap(find.widgetWithText(BrandGradientButton, 'Create Ride'));
    await tester.pumpAndSettle();

    expect(find.text('Choose a route'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('createOriginField')),
      findsOneWidget,
      reason:
          'current route: ${appRouter.router.routerDelegate.currentConfiguration.uri}',
    );

    expect(
      client.calls.singleWhere(
        (call) => call['action'] == 'create',
      )['travelMode'],
      'TWO_WHEELER',
    );
    await tester.pumpWidget(const SizedBox());
    appRouter.router.dispose();
    appRouter.sessionController.dispose();
  });

  testWidgets('route mode switch persists car and reloads route options', (
    tester,
  ) async {
    final client = f.FakeRideApiClient([
      {
        'ride': {...f.rideJson, 'travelMode': 'TWO_WHEELER'},
        'activeRoute': null,
        'members': [f.memberJson],
        'myMemberId': 'member-1',
      },
      {'candidates': <Map<String, dynamic>>[]},
      {
        'ride': {...f.rideJson, 'travelMode': 'DRIVE'},
      },
      {
        'candidates': [
          {
            'routeToken': 'car-token',
            'encodedPolyline': '???_pR',
            'distanceM': 1200,
            'durationS': 480,
          },
        ],
      },
    ]);
    final api = RideApi(client);
    final controller = RideSessionController(api);
    await controller.join('ABCD-1234', 'Leader');

    await tester.pumpWidget(
      MaterialApp(
        home: RouteChoiceScreen(
          rideApi: api,
          sessionController: controller,
          routeMapBuilder: (_, _, _) => const SizedBox(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('routeModeMotorcycle')), findsOneWidget);
    expect(find.byKey(const Key('routeModeCar')), findsOneWidget);
    await tester.tap(find.byKey(const Key('routeModeCar')));
    await tester.pumpAndSettle();

    expect(client.bodies.map((body) => body['action']), [
      'join',
      'route_options',
      'set_travel_mode',
      'route_options',
    ]);
    expect(controller.state.ride?.travelMode, 'DRIVE');
    expect(find.text('8 min  •  1.2 km'), findsOneWidget);
  });

  testWidgets('route retry retains the ordered stops', (tester) async {
    final waypoints = [
      {'placeId': 'fuel', 'name': 'Fuel', 'lat': 12.0, 'lng': 77.0},
      {'placeId': 'rest', 'name': 'Rest', 'lat': 13.0, 'lng': 78.0},
    ];
    final client = f.FakeRideApiClient([
      {
        'ride': f.rideJson,
        'activeRoute': {...f.canonicalRouteJson, 'waypoints': waypoints},
        'members': [f.memberJson],
        'myMemberId': 'member-1',
      },
      {'error': 'server_error'},
      {'candidates': <Map<String, dynamic>>[]},
    ]);
    final api = RideApi(client);
    final controller = RideSessionController(api);
    await controller.join('ABCD-1234', 'Leader');

    await tester.pumpWidget(
      MaterialApp(
        home: RouteChoiceScreen(
          rideApi: api,
          sessionController: controller,
          routeMapBuilder: (_, _, _) => const SizedBox(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(client.bodies[1]['waypoints'], waypoints);
    expect(client.bodies[2]['waypoints'], waypoints);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('stop editing waits for travel mode persistence', (tester) async {
    final client = PendingRouteModeClient();
    final api = RideApi(client);
    final controller = RideSessionController(api);
    await controller.join('ABCD-1234', 'Leader');
    await tester.pumpWidget(
      MaterialApp(
        home: RouteChoiceScreen(rideApi: api, sessionController: controller),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('routeModeCar')));
    await tester.pump();

    final add = find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == 'Add stop',
    );
    final remove = find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == 'Remove stop',
    );
    expect(tester.widget<IconButton>(add).onPressed, isNull);
    expect(tester.widget<IconButton>(remove).onPressed, isNull);

    client.modeChange.complete({
      'ride': {...f.rideJson, 'travelMode': 'DRIVE'},
    });
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('route cannot be confirmed while changed stops are loading', (
    tester,
  ) async {
    final client = PendingWaypointRouteClient();
    final api = RideApi(client);
    final controller = RideSessionController(api);
    await controller.join('ABCD-1234', 'Leader');
    await tester.pumpWidget(
      MaterialApp(
        home: RouteChoiceScreen(
          rideApi: api,
          sessionController: controller,
          routeMapBuilder: (_, _, _) => const SizedBox(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Use this route'), findsOneWidget);

    await tester.tap(find.byTooltip('Move stop down').first);
    await tester.pump();
    expect(find.text('Use this route'), findsNothing);

    client.pendingRoute.complete({'candidates': <Map<String, dynamic>>[]});
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('phone route editor previews only uncompleted ordered stops', (
    tester,
  ) async {
    final stops = [
      {
        'placeId': 'completed',
        'name': 'Completed stop',
        'lat': 1.5,
        'lng': 2.5,
      },
      {
        'placeId': 'remaining',
        'name': 'Remaining stop',
        'lat': 2.0,
        'lng': 3.0,
      },
    ];
    final client = f.FakeRideApiClient([
      {
        'ride': {...f.rideJson, 'status': 'active'},
        'activeRoute': {...f.canonicalRouteJson, 'waypoints': stops},
        'members': [f.memberJson],
        'myMemberId': 'member-1',
        'routeProgress': {
          'routeVersion': 1,
          'nextStopIndex': 1,
          'status': 'en_route',
          'arrivedMemberIds': <String>[],
        },
      },
      {
        'baseRouteVersion': 1,
        'origin': {'placeId': '', 'name': 'Current', 'lat': 1.0, 'lng': 2.0},
        'destination': {
          'placeId': 'dest',
          'name': 'Destination',
          'lat': 3.0,
          'lng': 4.0,
        },
        'waypoints': [stops.last],
        'candidates': <Map<String, dynamic>>[],
      },
    ]);
    final api = RideApi(client);
    final controller = RideSessionController(api);
    await controller.join('ABCD-1234', 'Leader');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ActiveRouteChangeSheet(
            rideApi: api,
            sessionController: controller,
            phoneSetupGate: ReadyPhoneSetupGate(),
            currentLocationProvider: FakeCurrentLocationProvider(),
          ),
        ),
      ),
    );
    expect(find.textContaining('Completed stop'), findsNothing);
    await tester.tap(find.text('Find alternatives to current destination'));
    await tester.pumpAndSettle();
    expect(client.bodies.last['waypoints'], [stops.last]);
    expect(client.bodies.last['expectedStopIndex'], 1);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  for (final loseResponse in [true, false]) {
    testWidgets(
      'phone replays committed route after ${loseResponse ? 'lost response' : 'failed refresh'}',
      (tester) async {
        final client = RouteRetryClient(loseResponse);
        final api = RideApi(client);
        final controller = RideSessionController(api);
        await controller.join('ABCD-1234', 'Leader');
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ActiveRouteChangeSheet(
                rideApi: api,
                sessionController: controller,
                phoneSetupGate: ReadyPhoneSetupGate(),
                currentLocationProvider: FakeCurrentLocationProvider(),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Find alternatives to current destination'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('10 min - 1.0 km'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Use this route'));
        await tester.pumpAndSettle();
        client.stateVersion = 3;
        client.progressStatus = 'waiting';
        await controller.refresh();
        await tester.tap(find.text('10 min - 1.0 km'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Use this route'));
        await tester.pumpAndSettle();
        final attempts = client.calls
            .where((body) => body['action'] == 'replace_active_route')
            .toList();
        expect(attempts, hasLength(2));
        expect(attempts[1], attempts[0]);
        expect(controller.state.activeRoute?.version, 3);
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );
  }

  testWidgets(
    'phone rejects stale unattempted candidate and invalid membership or ride',
    (tester) async {
      for (final change in ['stale', 'version', 'member', 'ride']) {
        final client = RouteRetryClient(true);
        final api = RideApi(client);
        final controller = RideSessionController(api);
        await controller.join('ABCD-1234', 'Leader');
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ActiveRouteChangeSheet(
                rideApi: api,
                sessionController: controller,
                phoneSetupGate: ReadyPhoneSetupGate(),
                currentLocationProvider: FakeCurrentLocationProvider(),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Find alternatives to current destination'));
        await tester.pumpAndSettle();
        if (change != 'stale' && change != 'version') {
          await tester.tap(find.text('10 min - 1.0 km'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Use this route'));
          await tester.pumpAndSettle();
        }
        if (change == 'stale') client.progressStatus = 'waiting';
        if (change == 'version') client.stateVersion = 2;
        if (change == 'member') client.memberIsLeader = false;
        if (change == 'ride') client.rideId = 'ride-2';
        await controller.refresh();
        await tester.tap(find.text('10 min - 1.0 km'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Use this route'));
        await tester.pumpAndSettle();
        expect(
          client.calls.where(
            (body) => body['action'] == 'replace_active_route',
          ),
          hasLength(change == 'stale' || change == 'version' ? 0 : 1),
          reason: change,
        );
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      }
    },
  );

  testWidgets('phone assigns a new operation ID to a different candidate', (
    tester,
  ) async {
    final client = RouteRetryClient(true);
    final api = RideApi(client);
    final controller = RideSessionController(api);
    await controller.join('ABCD-1234', 'Leader');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ActiveRouteChangeSheet(
            rideApi: api,
            sessionController: controller,
            phoneSetupGate: ReadyPhoneSetupGate(),
            currentLocationProvider: FakeCurrentLocationProvider(),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Find alternatives to current destination'));
    await tester.pumpAndSettle();
    for (final label in ['10 min - 1.0 km', '15 min - 2.0 km']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use this route'));
      await tester.pumpAndSettle();
    }
    final attempts = client.calls
        .where((body) => body['action'] == 'replace_active_route')
        .toList();
    expect(attempts, hasLength(2));
    expect(attempts[1]['operationId'], isNot(attempts[0]['operationId']));
    expect(attempts[1]['candidate'], isNot(attempts[0]['candidate']));
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('phone preserves original replay after another candidate fails', (
    tester,
  ) async {
    final client = RouteRetryClient(true)..rejectOtherCandidate = true;
    final api = RideApi(client);
    final controller = RideSessionController(api);
    await controller.join('ABCD-1234', 'Leader');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ActiveRouteChangeSheet(
            rideApi: api,
            sessionController: controller,
            phoneSetupGate: ReadyPhoneSetupGate(),
            currentLocationProvider: FakeCurrentLocationProvider(),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Find alternatives to current destination'));
    await tester.pumpAndSettle();
    for (final label in ['10 min - 1.0 km', '15 min - 2.0 km']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use this route'));
      await tester.pumpAndSettle();
    }
    client.stateVersion = 3;
    client.progressStatus = 'waiting';
    await controller.refresh();
    await tester.tap(find.text('10 min - 1.0 km'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use this route'));
    await tester.pumpAndSettle();
    final attempts = client.calls
        .where((body) => body['action'] == 'replace_active_route')
        .toList();
    expect(attempts, hasLength(3));
    expect(attempts[1]['operationId'], isNot(attempts[0]['operationId']));
    expect(attempts[2], attempts[0]);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('phone editor fails closed without stop progress', (
    tester,
  ) async {
    final client = f.FakeRideApiClient([
      {
        'ride': {...f.rideJson, 'status': 'active'},
        'activeRoute': {
          ...f.canonicalRouteJson,
          'waypoints': [
            {'placeId': 'fuel', 'name': 'Fuel', 'lat': 1.0, 'lng': 2.0},
          ],
        },
        'members': [f.memberJson],
        'myMemberId': 'member-1',
      },
    ]);
    final api = RideApi(client);
    final controller = RideSessionController(api);
    await controller.join('ABCD-1234', 'Leader');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ActiveRouteChangeSheet(
            rideApi: api,
            sessionController: controller,
            phoneSetupGate: ReadyPhoneSetupGate(),
            currentLocationProvider: FakeCurrentLocationProvider(),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Find alternatives to current destination'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Stop progress changed.'), findsOneWidget);
    expect(client.bodies.map((body) => body['action']), ['join']);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets(
    'phone editor rejects progress changed since opening and waiting',
    (tester) async {
      Map<String, dynamic> state(int index, String status) => {
        'ride': {...f.rideJson, 'status': 'active'},
        'activeRoute': {
          ...f.canonicalRouteJson,
          'waypoints': [
            {'placeId': 'fuel', 'name': 'Fuel', 'lat': 1.0, 'lng': 2.0},
          ],
        },
        'members': [f.memberJson],
        'myMemberId': 'member-1',
        'routeProgress': {
          'routeVersion': 1,
          'nextStopIndex': index,
          'status': status,
          'arrivedMemberIds': <String>[],
        },
      };
      final client = f.FakeRideApiClient([
        state(0, 'en_route'),
        state(1, 'en_route'),
        state(1, 'waiting'),
      ]);
      final api = RideApi(client);
      final controller = RideSessionController(api);
      await controller.join('ABCD-1234', 'Leader');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ActiveRouteChangeSheet(
              rideApi: api,
              sessionController: controller,
              phoneSetupGate: ReadyPhoneSetupGate(),
              currentLocationProvider: FakeCurrentLocationProvider(),
            ),
          ),
        ),
      );
      await controller.refresh();
      await tester.tap(find.text('Find alternatives to current destination'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Stop progress changed.'), findsOneWidget);
      await controller.refresh();
      await tester.tap(find.text('Find alternatives to current destination'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Resume or skip the current stop'),
        findsOneWidget,
      );
      expect(client.bodies.map((body) => body['action']), [
        'join',
        'state',
        'state',
      ]);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  testWidgets('editing stops retains the selected new destination', (
    tester,
  ) async {
    final waypoint = {
      'placeId': 'fuel',
      'name': 'Fuel',
      'lat': 12.0,
      'lng': 77.0,
    };
    Map<String, dynamic> preview(List<Map<String, Object>> waypoints) => {
      'baseRouteVersion': 1,
      'origin': {'placeId': '', 'name': 'Current', 'lat': 1.0, 'lng': 2.0},
      'destination': {
        'placeId': 'new-place',
        'name': 'New destination',
        'lat': 3.0,
        'lng': 4.0,
      },
      'waypoints': waypoints,
      'candidates': <Map<String, dynamic>>[],
    };
    final client = f.FakeRideApiClient([
      {
        'ride': {...f.rideJson, 'status': 'active'},
        'activeRoute': {
          ...f.canonicalRouteJson,
          'waypoints': [waypoint],
        },
        'members': [f.memberJson],
        'myMemberId': 'member-1',
        'routeProgress': {
          'routeVersion': 1,
          'nextStopIndex': 0,
          'status': 'en_route',
          'arrivedMemberIds': <String>[],
        },
      },
      {
        'suggestions': [
          {'placeId': 'new-place', 'description': 'New destination'},
        ],
      },
      preview([waypoint]),
      preview([]),
      preview([]),
    ]);
    final api = RideApi(client);
    final controller = RideSessionController(api);
    await controller.join('ABCD-1234', 'Leader');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ActiveRouteChangeSheet(
            rideApi: api,
            sessionController: controller,
            phoneSetupGate: ReadyPhoneSetupGate(),
            currentLocationProvider: FakeCurrentLocationProvider(),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'New destination');
    await tester.tap(find.byTooltip('Search destinations'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'New destination'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Remove stop'));
    await tester.pumpAndSettle();

    expect(client.bodies[2]['destinationPlaceId'], 'new-place');
    expect(client.bodies[3]['destinationPlaceId'], 'new-place');
    expect(client.bodies[3]['destinationSessionToken'], isA<String>());
    expect(client.bodies[3]['waypoints'], isEmpty);
    await tester.tap(find.text('Find alternatives to current destination'));
    await tester.pumpAndSettle();
    expect(client.bodies[4].containsKey('destinationPlaceId'), isFalse);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('active-route search cannot overlap a pending preview', (
    tester,
  ) async {
    final client = PendingActiveRouteClient();
    final api = RideApi(client);
    final controller = RideSessionController(api);
    await controller.join('ABCD-1234', 'Leader');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ActiveRouteChangeSheet(
            rideApi: api,
            sessionController: controller,
            phoneSetupGate: ReadyPhoneSetupGate(),
            currentLocationProvider: FakeCurrentLocationProvider(),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'New destination');
    await tester.tap(find.text('Find alternatives to current destination'));
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();

    expect(client.calls.map((body) => body['action']), [
      'join',
      'active_route_options',
    ]);
    client.routePreview.complete({
      'baseRouteVersion': 1,
      'origin': {'placeId': '', 'name': 'Current', 'lat': 1.0, 'lng': 2.0},
      'destination': {
        'placeId': '',
        'name': 'Destination',
        'lat': 3.0,
        'lng': 4.0,
      },
      'candidates': <Map<String, dynamic>>[],
    });
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('stop picker does not start overlapping searches', (
    tester,
  ) async {
    final client = PendingPlaceSearchClient();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RouteWaypointPickerSheet(rideApi: RideApi(client)),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'Fuel');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    tester.widget<TextField>(find.byType(TextField)).onSubmitted!('Fuel');
    await tester.pump();

    expect(client.calls, hasLength(1));
    client.search.complete({'suggestions': <Map<String, dynamic>>[]});
    await tester.pumpAndSettle();
  });

  testWidgets('waiting leader sees every rider and Waiting Room actions', (
    tester,
  ) async {
    final client = WaitingRoomClient(
      status: 'waiting',
      myMemberId: 'member-1',
      members: [f.memberJson, waitingMemberJson],
    );
    final appRouter = await openWaitingRoom(tester, client);

    final riderTiles = tester
        .widgetList<ListTile>(find.byType(ListTile))
        .toList();
    expect(riderTiles.map((tile) => (tile.title! as Text).data), [
      'Leader',
      'Aman Kumar',
    ]);
    for (final tile in riderTiles) {
      expect(tile.subtitle, isNull);
    }
    expect(find.byKey(const Key('chooseAnotherRouteButton')), findsOneWidget);
    expect(find.byKey(const Key('copyJoinCodeButton')), findsOneWidget);
    expect(find.byKey(const Key('leaveWaitingRideButton')), findsNothing);

    await disposeWaitingRoom(tester, appRouter);
  });

  testWidgets('waiting member can copy code but cannot choose another route', (
    tester,
  ) async {
    final client = WaitingRoomClient(
      status: 'waiting',
      myMemberId: 'member-2',
      members: [f.memberJson, waitingMemberJson],
    );
    final appRouter = await openWaitingRoom(tester, client);

    expect(find.byKey(const Key('chooseAnotherRouteButton')), findsNothing);
    expect(find.byKey(const Key('copyJoinCodeButton')), findsOneWidget);

    await disposeWaitingRoom(tester, appRouter);
  });

  testWidgets('waiting room share QR has a white quiet zone', (tester) async {
    const linksChannel = MethodChannel('com.llfbandit.app_links/events');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      linksChannel,
      (_) async => null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        linksChannel,
        null,
      ),
    );
    final client = WaitingRoomClient(
      status: 'waiting',
      myMemberId: 'member-2',
      members: [f.memberJson, waitingMemberJson],
    );
    final appRouter = AppRouter(RideApi(client));
    await appRouter.sessionController.join('ABCD-1234', 'Rider');
    appRouter.router.go('/ride/ride-1/waiting');
    const boundaryKey = Key('qrScreenshotBoundary');
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundaryKey,
        child: RideGetherApp(router: appRouter.router),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('showRideQrButton')));
    await tester.pumpAndSettle();
    final qr = tester.widget<QrImageView>(find.byType(QrImageView));
    expect(qr.backgroundColor, Colors.white);
    expect(qr.padding, const EdgeInsets.all(32));
    expect(qr.eyeStyle.color, Colors.black);
    expect(qr.dataModuleStyle.color, Colors.black);
    final decoded = await tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(boundaryKey),
      );
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final pixels = bytes!.buffer.asInt32List(
        bytes.offsetInBytes,
        bytes.lengthInBytes ~/ 4,
      );
      final source = zxing.RGBLuminanceSource(
        image.width,
        image.height,
        pixels,
      );
      final bitmap = zxing.BinaryBitmap(zxing.HybridBinarizer(source));
      final result = zxing.QRCodeReader().decode(bitmap).text;
      image.dispose();
      return result;
    });
    expect(decoded, 'https://ridegether.netlify.app/?ride=ABCD-1234');
    await disposeWaitingRoom(tester, appRouter);
  });

  testWidgets('waiting rider can cancel or confirm leaving the ride', (
    tester,
  ) async {
    final client = WaitingRoomClient(
      status: 'waiting',
      myMemberId: 'member-2',
      members: [f.memberJson, waitingMemberJson],
    );
    final appRouter = await openWaitingRoom(tester, client);
    final leave = find.byKey(const Key('leaveWaitingRideButton'));
    await tester.ensureVisible(leave);
    await tester.tap(leave);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(client.calls.where((call) => call['action'] == 'leave'), isEmpty);

    await tester.tap(leave);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Leave ride').last);
    await tester.pumpAndSettle();
    expect(
      client.calls.where((call) => call['action'] == 'leave'),
      hasLength(1),
    );
    expect(appRouter.router.routeInformationProvider.value.uri.path, '/');
    await disposeWaitingRoom(tester, appRouter);
  });

  testWidgets('failed waiting-room leave keeps the rider in the ride', (
    tester,
  ) async {
    final client = WaitingRoomClient(
      status: 'waiting',
      myMemberId: 'member-2',
      members: [f.memberJson, waitingMemberJson],
      leaveFailure: true,
    );
    final appRouter = await openWaitingRoom(tester, client);
    final leave = find.byKey(const Key('leaveWaitingRideButton'));
    await tester.ensureVisible(leave);
    await tester.tap(leave);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Leave ride').last);
    await tester.pumpAndSettle();
    expect(
      client.calls.where((call) => call['action'] == 'leave'),
      hasLength(1),
    );
    expect(
      appRouter.router.routeInformationProvider.value.uri.path,
      '/ride/ride-1/waiting',
    );
    expect(appRouter.sessionController.state.errorMessage, isNotNull);
    expect(leave, findsOneWidget);
    await disposeWaitingRoom(tester, appRouter);
  });

  testWidgets('active rides never expose choose another route', (tester) async {
    final client = WaitingRoomClient(
      status: 'active',
      myMemberId: 'member-1',
      members: [f.memberJson, waitingMemberJson],
    );
    final appRouter = await openWaitingRoom(tester, client);

    expect(find.byKey(const Key('chooseAnotherRouteButton')), findsNothing);

    await disposeWaitingRoom(tester, appRouter);
  });

  testWidgets('reroute back returns to the same create ride and reuses it', (
    tester,
  ) async {
    final client = AvatarFlowClient(withRouteCandidate: true);
    final api = RideApi(client);
    final picker = UiAvatarPicker(
      file: XFile.fromData(Uint8List.fromList([1, 2, 3])),
    );
    final appRouter = AppRouter(
      api,
      avatarRepository: avatarRepository(api, picker: picker),
      routeMapBuilder: (_, _, _) => const SizedBox(),
    );

    await tester.pumpWidget(RideGetherApp(router: appRouter.router));

    // Home -> Create Ride.
    await tester.tap(find.text('Create Ride'));
    await tester.pumpAndSettle();
    await fillCreateForm(tester);

    String fieldText(Key key) {
      return tester
          .widget<EditableText>(
            find.descendant(
              of: find.byKey(key),
              matching: find.byType(EditableText),
            ),
          )
          .controller
          .text;
    }

    final originalDisplayName = fieldText(const Key('createDisplayNameField'));
    final originalOrigin = fieldText(const Key('createOriginField'));
    final originalDestination = fieldText(const Key('createDestinationField'));

    // Select a photo and verify its preview exists.
    await tester.tap(find.byKey(const Key('avatarGalleryButton')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('avatarPreview')), findsOneWidget);

    // Create exactly one ride.
    await tester.tap(find.widgetWithText(BrandGradientButton, 'Create Ride'));
    await tester.pumpAndSettle();

    expect(find.text('Choose a route'), findsOneWidget);
    expect(appRouter.sessionController.state.ride?.id, 'ride-1');
    expect(appRouter.sessionController.state.ride?.code, 'ABCD-1234');
    expect(client.calls.where((call) => call['action'] == 'create').length, 1);

    // Switch to Car before choosing the first route.
    await tester.tap(find.byKey(const Key('routeModeCar')));
    await tester.pumpAndSettle();
    expect(appRouter.sessionController.state.ride?.travelMode, 'DRIVE');

    // Choose a route -> Waiting Room.
    await tester.tap(
      find.widgetWithText(BrandGradientButton, 'Use this route'),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('chooseAnotherRouteButton')), findsOneWidget);

    // Waiting Room -> Choose another route.
    await tester.tap(find.byKey(const Key('chooseAnotherRouteButton')));
    await tester.pumpAndSettle();

    expect(find.text('Choose a route'), findsOneWidget);

    // Back must return to the SAME Create Ride screen.
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('createOriginField')),
      findsOneWidget,
      reason:
          'current route: ${appRouter.router.routerDelegate.currentConfiguration.uri}',
    );

    // Form contents and photo preview must still be there.
    expect(fieldText(const Key('createDisplayNameField')), originalDisplayName);
    expect(fieldText(const Key('createOriginField')), originalOrigin);
    expect(fieldText(const Key('createDestinationField')), originalDestination);
    expect(find.byKey(const Key('avatarPreview')), findsOneWidget);

    // Same ride ID and same join code.
    expect(appRouter.sessionController.state.ride?.id, 'ride-1');
    expect(appRouter.sessionController.state.ride?.code, 'ABCD-1234');

    // Change both origin and destination on the SAME ride.
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('createOriginField')),
        matching: find.byType(TextField),
      ),
      'New Origin',
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    await tester.tap(find.text('New Origin result'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('createDestinationField')),
        matching: find.byType(TextField),
      ),
      'New Destination',
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    await tester.tap(find.text('New Destination result'));
    await tester.pumpAndSettle();

    // Going forward again must UPDATE and REUSE the existing ride.
    await tester.tap(find.widgetWithText(BrandGradientButton, 'Create Ride'));
    await tester.pumpAndSettle();

    expect(find.text('Choose a route'), findsOneWidget);

    // No second ride was created.
    expect(client.calls.where((call) => call['action'] == 'create').length, 1);
    expect(
      client.calls
          .where((call) => call['action'] == 'update_ride_details')
          .length,
      1,
    );

    // Identity is preserved.
    expect(appRouter.sessionController.state.ride?.id, 'ride-1');
    expect(appRouter.sessionController.state.ride?.code, 'ABCD-1234');

    // New endpoints are now the authoritative ride endpoints.
    expect(appRouter.sessionController.state.ride?.originName, 'New Origin-id');
    expect(
      appRouter.sessionController.state.ride?.destinationName,
      'New Destination-id',
    );

    // Car selection is preserved through the endpoint update.
    expect(appRouter.sessionController.state.ride?.travelMode, 'DRIVE');

    // Changing endpoints invalidates the old selected route.
    expect(appRouter.sessionController.state.activeRoute, isNull);

    final updateCall = client.calls.singleWhere(
      (call) => call['action'] == 'update_ride_details',
    );
    expect(updateCall['originPlaceId'], 'New Origin-id');
    expect(updateCall['destinationPlaceId'], 'New Destination-id');
    expect(appRouter.sessionController.state.ride?.code, 'ABCD-1234');

    await tester.pumpWidget(const SizedBox());
    appRouter.router.dispose();
    appRouter.sessionController.dispose();
  });

  testWidgets('first route selection has no return-to-waiting action', (
    tester,
  ) async {
    final client = WaitingRoomClient(
      status: 'waiting',
      myMemberId: 'member-1',
      members: [f.memberJson],
      activeRoute: null,
    );
    final api = RideApi(client);
    final controller = RideSessionController(api);
    await controller.join('ABCD-1234', 'Leader');

    await tester.pumpWidget(
      MaterialApp(
        home: RouteChoiceScreen(
          rideApi: api,
          sessionController: controller,
          routeMapBuilder: (_, _, _) => const SizedBox(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('returnHomeButton')), findsNothing);
    controller.dispose();
  });

  testWidgets('copy code writes the exact code and confirms success', (
    tester,
  ) async {
    String? copiedText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText =
              (call.arguments as Map<Object?, Object?>)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final client = WaitingRoomClient(
      status: 'waiting',
      myMemberId: 'member-2',
      members: [f.memberJson, waitingMemberJson],
    );
    final appRouter = await openWaitingRoom(tester, client);

    await tester.tap(find.byKey(const Key('copyJoinCodeButton')));
    await tester.pump();

    expect(copiedText, 'ABCD-1234');
    expect(find.text('Join code copied'), findsOneWidget);
    await disposeWaitingRoom(tester, appRouter);
  });

  testWidgets('clipboard failure keeps the Waiting Room usable', (
    tester,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          throw PlatformException(code: 'clipboard_unavailable');
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final client = WaitingRoomClient(
      status: 'waiting',
      myMemberId: 'member-2',
      members: [f.memberJson, waitingMemberJson],
    );
    final appRouter = await openWaitingRoom(tester, client);

    await tester.tap(find.byKey(const Key('copyJoinCodeButton')));
    await tester.pump();

    expect(find.text('Could not copy ride code'), findsOneWidget);
    expect(find.text('Share code: ABCD-1234'), findsOneWidget);
    await disposeWaitingRoom(tester, appRouter);
  });

  testWidgets('upload failure navigates, stays visible, and is not reused', (
    tester,
  ) async {
    final api = RideApi(AvatarFlowClient());
    final picker = UiAvatarPicker(
      file: XFile.fromData(Uint8List.fromList([1])),
    );
    final storage = UiAvatarStorage(uploadError: Exception('upload failed'));
    final appRouter = AppRouter(
      api,
      avatarRepository: avatarRepository(api, picker: picker, storage: storage),
    );
    await tester.pumpWidget(RideGetherApp(router: appRouter.router));
    await tester.tap(find.text('Create Ride'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('avatarGalleryButton')));
    await tester.pumpAndSettle();
    await fillCreateForm(tester);

    await tester.tap(find.widgetWithText(BrandGradientButton, 'Create Ride'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Choose a route'), findsOneWidget);
    expect(
      find.text('Your ride is ready, but the profile photo was not uploaded.'),
      findsOneWidget,
    );
    expect(storage.uploadCalls, 1);

    storage.uploadError = null;
    appRouter.router.go('/join');
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('joinCodeField')), 'ABCD-1234');
    await tester.enterText(
      find.byKey(const Key('joinDisplayNameField')),
      'Rider',
    );
    await tester.tap(find.text('Join'));
    await tester.pumpAndSettle();
    expect(storage.uploadCalls, 1);
    await tester.pumpWidget(const SizedBox());
    appRouter.router.dispose();
    appRouter.sessionController.dispose();
  });

  testWidgets('current location fills the origin field', (tester) async {
    final api = RideApi(SearchFailureClient());
    final locationProvider = FakeCurrentLocationProvider();
    await tester.pumpWidget(
      MaterialApp(
        home: CreateRideScreen(
          rideApi: api,
          sessionController: RideSessionController(api),
          currentLocationProvider: locationProvider,
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('useCurrentLocationButton')));
    await tester.pumpAndSettle();

    expect(locationProvider.calls, 2);
    expect(find.text('Current location'), findsOneWidget);
  });

  testWidgets('Create starts location lookup without blocking text entry', (
    tester,
  ) async {
    final provider = PendingCurrentLocationProvider();
    final client = AvatarFlowClient();
    final api = RideApi(client);
    await tester.pumpWidget(
      MaterialApp(
        home: CreateRideScreen(
          rideApi: api,
          sessionController: RideSessionController(api),
          currentLocationProvider: provider,
        ),
      ),
    );

    final destination = find.descendant(
      of: find.byKey(const Key('createDestinationField')),
      matching: find.byType(TextField),
    );
    await tester.enterText(destination, 'Delhi');

    expect(provider.calls, 1);
    expect(find.text('Delhi'), findsOneWidget);
    provider.completer.complete(
      const DeviceLocation(latitude: 28.6139, longitude: 77.2090),
    );
    await tester.pump();
  });

  testWidgets('place searches use the available device-location bias', (
    tester,
  ) async {
    final client = AvatarFlowClient();
    final api = RideApi(client);
    await tester.pumpWidget(
      MaterialApp(
        home: CreateRideScreen(
          rideApi: api,
          sessionController: RideSessionController(api),
          currentLocationProvider: FakeCurrentLocationProvider(),
        ),
      ),
    );
    await tester.pump();
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('createDestinationField')),
        matching: find.byType(TextField),
      ),
      'Delhi',
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();

    final search = client.calls.lastWhere(
      (call) => call['action'] == 'place_search',
    );
    expect(search['latitude'], 28.6139);
    expect(search['longitude'], 77.2090);
  });

  testWidgets('Use current location refreshes the later search bias', (
    tester,
  ) async {
    final provider = SequencedCurrentLocationProvider(const [
      DeviceLocation(latitude: 10, longitude: 20),
      DeviceLocation(latitude: 28.6139, longitude: 77.2090),
    ]);
    final client = AvatarFlowClient();
    final api = RideApi(client);
    await tester.pumpWidget(
      MaterialApp(
        home: CreateRideScreen(
          rideApi: api,
          sessionController: RideSessionController(api),
          currentLocationProvider: provider,
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('useCurrentLocationButton')));
    await tester.pump();
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('createDestinationField')),
        matching: find.byType(TextField),
      ),
      'Delhi',
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();

    final search = client.calls.lastWhere(
      (call) => call['action'] == 'place_search',
    );
    expect(provider.calls, 2);
    expect(search['latitude'], 28.6139);
    expect(search['longitude'], 77.2090);
  });

  testWidgets('location lookup failure leaves unbiased search usable', (
    tester,
  ) async {
    final client = AvatarFlowClient();
    final api = RideApi(client);
    await tester.pumpWidget(
      MaterialApp(
        home: CreateRideScreen(
          rideApi: api,
          sessionController: RideSessionController(api),
          currentLocationProvider: FailingCurrentLocationProvider(),
        ),
      ),
    );
    await tester.pump();
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('createOriginField')),
        matching: find.byType(TextField),
      ),
      'Delhi',
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();

    final search = client.calls.lastWhere(
      (call) => call['action'] == 'place_search',
    );
    expect(search.containsKey('latitude'), isFalse);
    expect(search.containsKey('longitude'), isFalse);
    expect(find.text('Delhi result'), findsOneWidget);
  });

  testWidgets('late best-effort location result is ignored after disposal', (
    tester,
  ) async {
    final provider = PendingCurrentLocationProvider();
    final api = RideApi(AvatarFlowClient());
    await tester.pumpWidget(
      MaterialApp(
        home: CreateRideScreen(
          rideApi: api,
          sessionController: RideSessionController(api),
          currentLocationProvider: provider,
        ),
      ),
    );
    await tester.pumpWidget(const SizedBox());
    provider.completer.complete(
      const DeviceLocation(latitude: 28.6139, longitude: 77.2090),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
  });
  testWidgets('place search failures are visible and recoverable', (
    tester,
  ) async {
    final api = RideApi(SearchFailureClient());
    await tester.pumpWidget(
      MaterialApp(
        home: CreateRideScreen(
          rideApi: api,
          sessionController: RideSessionController(api),
        ),
      ),
    );
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('createOriginField')),
        matching: find.byType(TextField),
      ),
      'Delhi',
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(
      find.text('Something went wrong. Please try again.'),
      findsOneWidget,
    );
  });
  testWidgets('waiting rider follows a start made on another phone', (
    tester,
  ) async {
    final client = ChangingStateClient();
    final appRouter = AppRouter(RideApi(client));
    await appRouter.sessionController.join('ABCD-1234', 'Rider');
    appRouter.router.go('/ride/ride-1/waiting');
    await tester.pumpWidget(RideGetherApp(router: appRouter.router));
    await tester.pumpAndSettle();
    expect(find.text('Waiting Room'), findsOneWidget);
    client.started = true;
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Waiting Room'), findsNothing);
    expect(
      appRouter.router.routeInformationProvider.value.uri.path,
      '/ride/ride-1/live',
    );
    await tester.pumpWidget(const SizedBox());
    appRouter.router.dispose();
    appRouter.sessionController.dispose();
  });
  testWidgets(
    'route loading failures offer a retry instead of an endless spinner',
    (tester) async {
      final api = RideApi(
        f.FakeRideApiClient([
          {
            'ride': f.rideJson,
            'activeRoute': null,
            'members': [f.memberJson],
            'myMemberId': 'member-1',
          },
          {'error': 'server_error'},
          {'candidates': []},
        ]),
      );
      final controller = RideSessionController(api);
      await controller.join('ABCD-1234', 'Leader');
      await tester.pumpWidget(
        MaterialApp(
          home: RouteChoiceScreen(rideApi: api, sessionController: controller),
        ),
      );
      await tester.pump();
      expect(
        find.text('Something went wrong. Please try again.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('No routes found.'), findsOneWidget);
    },
  );

  testWidgets('End Ride confirmation never offers account deletion', (
    tester,
  ) async {
    final client = WaitingRoomClient(
      status: 'active',
      myMemberId: 'member-1',
      members: [f.memberJson],
      activeRoute: {...f.canonicalRouteJson, 'encodedPolyline': '???_pR'},
    );
    final sessionController = RideSessionController(RideApi(client));
    await sessionController.join('ABCD-1234', 'Leader');
    await tester.pumpWidget(
      MaterialApp(
        home: LiveRideSessionScreen(sessionController: sessionController),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Change route'), findsOneWidget);

    await tester.tap(find.text('End ride'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Delete account'), findsNothing);
    expect(find.textContaining('delete your account'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    sessionController.dispose();
  });

  testWidgets('Leave Ride confirmation never offers account deletion', (
    tester,
  ) async {
    final client = WaitingRoomClient(
      status: 'active',
      myMemberId: 'member-2',
      members: [f.memberJson, waitingMemberJson],
      activeRoute: {...f.canonicalRouteJson, 'encodedPolyline': '???_pR'},
    );
    final sessionController = RideSessionController(RideApi(client));
    await sessionController.join('ABCD-1234', 'Rider');
    await tester.pumpWidget(
      MaterialApp(
        home: LiveRideSessionScreen(sessionController: sessionController),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Change route'), findsNothing);

    await tester.tap(find.text('Leave ride'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Delete account'), findsNothing);
    expect(find.textContaining('delete your account'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    sessionController.dispose();
  });
}
