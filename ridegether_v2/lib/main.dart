import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app.dart';
import 'config/app_config.dart';
import 'core/navigation/app_router.dart';
import 'features/rides/data/ride_api.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final config = AppConfig.fromEnvironment()..validate();
  await Supabase.initialize(
    url: config.supabaseUrl,
    publishableKey: config.supabasePublishableKey,
  );
  final rideApi = RideApi(SupabaseRideApiClient(Supabase.instance.client));
  final appRouter = AppRouter(rideApi);
  runApp(RideGetherApp(router: appRouter.router));
}
