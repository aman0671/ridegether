import 'package:flutter/material.dart';

import 'core/runtime/ridegether_bootstrap_app.dart';
import 'core/runtime/ridegether_runtime.dart';
import 'features/android_auto/infrastructure/android_car_runtime_channel.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final bootstrap = RideGetherRuntimeBootstrap(
    RideGetherRuntimeDependencies.production(),
    channel: AndroidCarRuntimeChannel(),
  );
  runApp(RideGetherBootstrapApp(bootstrap: bootstrap));
}
