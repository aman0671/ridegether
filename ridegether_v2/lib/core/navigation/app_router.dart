import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../features/rides/application/ride_session_controller.dart';
import '../../features/rides/data/ride_api.dart';
import '../../features/rides/presentation/create_ride_screen.dart';
import '../../features/rides/presentation/home_screen.dart';
import '../../features/rides/presentation/join_ride_screen.dart';
import '../../features/rides/presentation/route_choice_screen.dart';
import '../../features/rides/presentation/waiting_room_screen.dart';

/// Owns the single app-wide [RideSessionController] and wires up every Stage 1
/// route. Screens only ever see [RideApi]/[RideSessionController]; nothing
/// outside this file constructs a [GoRouter] directly.
class AppRouter {
  AppRouter(this.rideApi) : sessionController = RideSessionController(rideApi);

  final RideApi rideApi;
  final RideSessionController sessionController;

  late final GoRouter router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(path: '/', builder: (context, state) => const HomeScreen()),
      GoRoute(
        path: '/create',
        builder: (context, state) => CreateRideScreen(rideApi: rideApi, sessionController: sessionController),
      ),
      GoRoute(
        path: '/join',
        builder: (context, state) => JoinRideScreen(sessionController: sessionController),
      ),
      GoRoute(
        path: '/ride/:rideId/routes',
        builder: (context, state) => RouteChoiceScreen(rideApi: rideApi, sessionController: sessionController),
      ),
      GoRoute(
        path: '/ride/:rideId/waiting',
        builder: (context, state) => WaitingRoomScreen(sessionController: sessionController),
      ),
      GoRoute(
        path: '/ride/:rideId/live',
        builder: (context, state) => const LiveRidePlaceholderScreen(),
      ),
    ],
  );
}

/// Stage 1 has no embedded navigation yet; this is the routing target proving
/// a late joiner to an active ride lands directly here, skipping the waiting room.
class LiveRidePlaceholderScreen extends StatelessWidget {
  const LiveRidePlaceholderScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(child: Text('Live ride navigation starts here.')),
    );
  }
}
