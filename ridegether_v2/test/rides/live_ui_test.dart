import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:ridegether_v2/app.dart';
import 'package:ridegether_v2/core/navigation/app_router.dart';
import 'package:ridegether_v2/core/widgets/brand_gradient_button.dart';
import 'package:ridegether_v2/features/group_riding/data/rider_avatar_repository.dart';
import 'package:ridegether_v2/features/group_riding/presentation/avatar_picker_field.dart';
import 'package:ridegether_v2/features/navigation/application/current_location_provider.dart';
import 'package:ridegether_v2/features/rides/application/ride_session_controller.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';
import 'package:ridegether_v2/features/rides/presentation/create_ride_screen.dart';
import 'package:ridegether_v2/features/rides/presentation/live_ride_session_screen.dart';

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
  });

  final String status;
  final String myMemberId;
  final List<Map<String, dynamic>> members;
  final Map<String, dynamic>? activeRoute;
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
  AvatarFlowClient({this.joinStatus = 'waiting'});

  final String joinStatus;
  int setAvatarCalls = 0;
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
        return {'ride': f.rideJson, 'member': f.memberJson};
      case 'join':
      case 'state':
        return {
          'ride': {...f.rideJson, 'status': joinStatus},
          'activeRoute': null,
          'members': [f.memberJson],
          'myMemberId': 'member-1',
        };
      case 'route_options':
        return {'candidates': <Map<String, dynamic>>[]};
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

    expect(
      appRouter.router.routeInformationProvider.value.uri.path,
      '/ride/ride-1/routes',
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

  testWidgets('leader returns from route review without replacing the route', (
    tester,
  ) async {
    final client = WaitingRoomClient(
      status: 'waiting',
      myMemberId: 'member-1',
      members: [f.memberJson, waitingMemberJson],
    );
    final appRouter = await openWaitingRoom(tester, client);

    await tester.tap(find.byKey(const Key('chooseAnotherRouteButton')));
    await tester.pumpAndSettle();
    expect(
      appRouter.router.routeInformationProvider.value.uri.path,
      '/ride/ride-1/routes',
    );
    expect(find.byKey(const Key('returnToWaitingRoomButton')), findsOneWidget);

    await tester.tap(find.byKey(const Key('returnToWaitingRoomButton')));
    await tester.pumpAndSettle();
    expect(
      appRouter.router.routeInformationProvider.value.uri.path,
      '/ride/ride-1/waiting',
    );
    expect(appRouter.sessionController.state.activeRoute?.version, 1);
    expect(client.calls.map((call) => call['action']), [
      'join',
      'route_options',
    ]);

    await disposeWaitingRoom(tester, appRouter);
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

    expect(find.byKey(const Key('returnToWaitingRoomButton')), findsNothing);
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

    expect(
      appRouter.router.routeInformationProvider.value.uri.path,
      '/ride/ride-1/routes',
    );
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
