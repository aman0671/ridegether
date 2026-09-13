import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

class RideGetherApp extends StatelessWidget {
  const RideGetherApp({super.key, required this.router});

  final GoRouter router;

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'RideGether',
      routerConfig: router,
    );
  }
}

