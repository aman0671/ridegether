import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app.dart';
import 'config/app_config.dart';
import 'core/navigation/app_router.dart';
import 'features/group_riding/data/rider_avatar_repository.dart';
import 'features/rides/data/ride_api.dart';
import 'features/auth/auth_bootstrap.dart';
import 'features/navigation/infrastructure/navigation_crash_diagnostics.dart';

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
  runApp(
    RideGetherApp(
      router: appRouter.router,
      startupDiagnostic: previousNavigationExit,
      showOpeningExperience: true,
    ),
  );
}
