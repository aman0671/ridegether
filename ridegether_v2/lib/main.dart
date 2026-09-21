import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'dart:io' show Platform;

import 'app.dart';
import 'config/app_config.dart';
import 'core/navigation/app_router.dart';
import 'features/group_riding/data/rider_avatar_repository.dart';
import 'features/rides/data/ride_api.dart';
import 'features/auth/auth_bootstrap.dart';
import 'features/navigation/infrastructure/navigation_crash_diagnostics.dart';
import 'features/ride_alerts/infrastructure/android_ride_alert_platform.dart';
import 'features/rides/application/ride_session_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final config = AppConfig.fromEnvironment()..validate();
  final previousNavigationExit =
      await NavigationCrashDiagnostics.readPreviousExit();
  await Supabase.initialize(
    url: config.supabaseUrl,
    publishableKey: config.supabasePublishableKey,
  );
  final client = Supabase.instance.client;
  final rideApi = RideApi(
    AuthenticatedRideApiClient(
      SupabaseRideApiClient(client, functionName: config.rideApiFunction),
      AuthBootstrap(SupabaseAuthClient(client)),
    ),
  );
  final appRouter = AppRouter(
    rideApi,
    supabaseClient: client,
    avatarRepository: RiderAvatarRepository(
      picker: ImagePickerRiderAvatarPicker(),
      storage: SupabaseRiderAvatarStorage(client),
      processor: const PackageRiderAvatarImageProcessor(),
      rideApi: rideApi,
      authenticatedUserId: () => client.auth.currentUser?.id,
    ),
    mapId: config.googleMapId.isEmpty ? null : config.googleMapId,
  );
  if (Platform.isAndroid) {
    final alertPlatform = AndroidRideAlertPlatform();
    try {
      final identity = await alertPlatform.recoveryIdentity();
      if (identity != null) {
        final restored = await appRouter.sessionController.restoreActiveRide(
          identity.rideId,
          identity.memberId,
        );
        if (!restored &&
            appRouter.sessionController.state.status ==
                RideSessionStatus.ended) {
          await alertPlatform.endRide();
        }
      }
    } on Object catch (error) {
      debugPrint('Active ride recovery deferred: $error');
    }
  }
  runApp(
    RideGetherApp(
      router: appRouter.router,
      startupDiagnostic: previousNavigationExit,
      showOpeningExperience: true,
    ),
  );
}
