import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/account/application/account_controller.dart';
import '../../features/account/application/sign_in_prompt_controller.dart';
import '../../features/account/presentation/account_screen.dart';
import '../../features/ride_alerts/infrastructure/android_ride_alert_platform.dart';
import '../../features/rides/application/ride_session_controller.dart';
import '../../features/group_riding/data/rider_avatar_repository.dart';
import '../../features/rides/data/ride_api.dart';
import '../../features/rides/presentation/create_ride_screen.dart';
import '../../features/rides/presentation/home_screen.dart';
import '../../features/rides/presentation/join_ride_screen.dart';
import '../../features/rides/presentation/route_choice_screen.dart';
import '../../features/rides/presentation/waiting_room_screen.dart';
import '../../features/rides/presentation/live_ride_session_screen.dart';

/// Owns the single app-wide [RideSessionController] and wires up every Stage 1
/// route. Screens only ever see [RideApi]/[RideSessionController]; nothing
/// outside this file constructs a [GoRouter] directly.
class AppRouter {
  AppRouter(
    this.rideApi, {
    this.avatarRepository,
    this.supabaseClient,
    this.mapId,
    this.accountController,
    this.signInPromptController,
  }) : sessionController = RideSessionController(rideApi);

  final RideApi rideApi;
  final RiderAvatarRepository? avatarRepository;
  final SupabaseClient? supabaseClient;
  final String? mapId;
  final AccountController? accountController;
  final SignInPromptController? signInPromptController;
  RideSessionController sessionController;

  late final GoRouter router = GoRouter(
    initialLocation: _initialLocation,
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => HomeScreen(
          accountController: accountController,
          signInPromptController: signInPromptController,
        ),
      ),
      if (accountController != null)
        GoRoute(
          path: '/account',
          builder: (context, state) => AccountScreen(
            accountController: accountController!,
            rideApi: rideApi,
            sessionController: sessionController,
            onDeletionComplete: _clearAfterAccountDeletion,
            onReturnHome: () => router.go('/'),
          ),
        ),
      GoRoute(
        path: '/create',
        builder: (context, state) {
          avatarRepository?.beginSession(clearPendingSelection: true);
          return CreateRideScreen(
            rideApi: rideApi,
            sessionController: sessionController,
            avatarRepository: avatarRepository,
          );
        },
      ),
      GoRoute(
        path: '/join',
        builder: (context, state) {
          avatarRepository?.beginSession(clearPendingSelection: true);
          return JoinRideScreen(
            sessionController: sessionController,
            avatarRepository: avatarRepository,
          );
        },
      ),
      GoRoute(
        path: '/ride/:rideId/routes',
        builder: (context, state) => RouteChoiceScreen(
          rideApi: rideApi,
          sessionController: sessionController,
        ),
      ),
      GoRoute(
        path: '/ride/:rideId/waiting',
        builder: (context, state) =>
            WaitingRoomScreen(sessionController: sessionController),
      ),
      GoRoute(
        path: '/ride/:rideId/live',
        builder: (context, state) => LiveRideSessionScreen(
          sessionController: sessionController,
          rideApi: rideApi,
          supabaseClient: supabaseClient,
          avatarRepository: avatarRepository,
          mapId: mapId,
        ),
      ),
    ],
  );

  Future<void> _clearAfterAccountDeletion() async {
    avatarRepository?.clearSelected();
    avatarRepository?.clearSessionCache();
    if (Platform.isAndroid &&
        sessionController.state.status == RideSessionStatus.activeRide) {
      try {
        await AndroidRideAlertPlatform().endRide();
      } on Object catch (error) {
        if (kDebugMode) {
          debugPrint('Native alert cleanup failed: ${error.runtimeType}');
        }
      }
    }
    final previous = sessionController;
    sessionController = RideSessionController(rideApi);
    previous.dispose();
  }

  String get _initialLocation {
    final state = sessionController.state;
    final rideId = state.ride?.id;
    return state.status == RideSessionStatus.activeRide && rideId != null
        ? '/ride/$rideId/live'
        : '/';
  }
}
