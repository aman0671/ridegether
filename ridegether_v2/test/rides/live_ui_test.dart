import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:ridegether_v2/app.dart';
import 'package:ridegether_v2/core/navigation/app_router.dart';
import 'package:ridegether_v2/features/group_riding/data/rider_avatar_repository.dart';
import 'package:ridegether_v2/features/group_riding/presentation/avatar_picker_field.dart';
import 'package:ridegether_v2/features/navigation/application/current_location_provider.dart';
import 'package:ridegether_v2/features/rides/application/ride_session_controller.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';
import 'package:ridegether_v2/features/rides/presentation/create_ride_screen.dart';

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

class AvatarFlowClient implements RideApiClient {
  AvatarFlowClient({this.joinStatus = 'waiting'});

  final String joinStatus;

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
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
        return {};
    }
    throw StateError('Unexpected action: ${body['action']}');
  }
}

class UiAvatarPicker implements RiderAvatarPicker {
  UiAvatarPicker({this.file, this.error});

  final XFile? file;
  final Object? error;
  ImageSource? lastSource;

  @override
  Future<XFile?> pickImage(ImageSource source) async {
    lastSource = source;
    if (error case final error?) throw error;
    return file;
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

  final Object? uploadError;

  @override
  Future<Uint8List> download({
    required String bucket,
    required String path,
  }) async => Uint8List(0);

  @override
  Future<void> upload({
    required String bucket,
    required String path,
    required Uint8List bytes,
    required String contentType,
    required bool upsert,
  }) async {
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
    final api = RideApi(AvatarFlowClient());
    final appRouter = AppRouter(api, avatarRepository: avatarRepository(api));
    await tester.pumpWidget(RideGetherApp(router: appRouter.router));
    await tester.tap(find.text('Create Ride'));
    await tester.pumpAndSettle();
    await fillCreateForm(tester);

    await tester.tap(find.widgetWithText(ElevatedButton, 'Create Ride'));
    await tester.pumpAndSettle();

    expect(
      appRouter.router.routeInformationProvider.value.uri.path,
      '/ride/ride-1/routes',
    );
    await tester.pumpWidget(const SizedBox());
    appRouter.router.dispose();
    appRouter.sessionController.dispose();
  });

  testWidgets('avatar upload failure does not block successful creation', (
    tester,
  ) async {
    final api = RideApi(AvatarFlowClient());
    final picker = UiAvatarPicker(
      file: XFile.fromData(Uint8List.fromList([1])),
    );
    final appRouter = AppRouter(
      api,
      avatarRepository: avatarRepository(
        api,
        picker: picker,
        storage: UiAvatarStorage(uploadError: Exception('upload failed')),
      ),
    );
    await tester.pumpWidget(RideGetherApp(router: appRouter.router));
    await tester.tap(find.text('Create Ride'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('avatarGalleryButton')));
    await tester.pumpAndSettle();
    await fillCreateForm(tester);

    await tester.tap(find.widgetWithText(ElevatedButton, 'Create Ride'));
    await tester.pumpAndSettle();

    expect(
      appRouter.router.routeInformationProvider.value.uri.path,
      '/ride/ride-1/routes',
    );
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

    expect(locationProvider.calls, 1);
    expect(find.text('Current location'), findsOneWidget);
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
}
