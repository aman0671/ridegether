import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/account/application/account_controller.dart';
import '../../features/account/application/sign_in_prompt_controller.dart';
import '../../features/account/presentation/account_screen.dart';
import '../../features/android_auto/application/car_prepared_operation_controller.dart';
import '../../features/ride_alerts/infrastructure/android_ride_alert_platform.dart';
import '../../features/ride_alerts/application/ride_alert_runtime_controller.dart';
import '../../features/rides/application/ride_session_controller.dart';
import '../../features/group_riding/data/rider_avatar_repository.dart';
import '../../features/rides/data/ride_api.dart';
import '../../features/rides/presentation/car_create_route_screen.dart';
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
    this.routeMapBuilder,
    this.accountController,
    this.signInPromptController,
    this.preparedOperationController,
    RideSessionController? sessionController,
  }) : sessionController = sessionController ?? RideSessionController(rideApi) {
    final client = supabaseClient;
    if (client != null && accountController != null) {
      _authSubscription = client.auth.onAuthStateChange.listen(
        (data) {
          if (data.event == AuthChangeEvent.passwordRecovery) {
            router.go('/account?mode=recovery');
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          if (kDebugMode) {
            debugPrint('Auth state listener failed: ${error.runtimeType}');
          }
        },
      );
    }
  }

  final RideApi rideApi;
  final RiderAvatarRepository? avatarRepository;
  final SupabaseClient? supabaseClient;
  final String? mapId;
  final RouteMapBuilder? routeMapBuilder;
  final AccountController? accountController;
  final SignInPromptController? signInPromptController;
  CarPreparedOperationController? preparedOperationController;
  RideAlertRuntimeController? alertRuntimeController;
  StreamSubscription<AuthState>? _authSubscription;
  final RideSessionController sessionController;

  void attachPreparedOperationController(
    CarPreparedOperationController controller,
  ) {
    final existing = preparedOperationController;
    if (existing != null && !identical(existing, controller)) {
      throw StateError('Prepared-operation controller already attached');
    }
    preparedOperationController = controller;
  }

  void attachAlertRuntimeController(RideAlertRuntimeController controller) {
    final existing = alertRuntimeController;
    if (existing != null && !identical(existing, controller)) {
      throw StateError('Alert runtime controller already attached');
    }
    alertRuntimeController = controller;
  }

  late final GoRouter router = GoRouter(
    initialLocation: _initialLocation,
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => HomeScreen(
          accountController: accountController,
          signInPromptController: signInPromptController,
          sessionController: sessionController,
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
            initialSignIn: state.uri.queryParameters['mode'] == 'signin',
            initialRecovery: state.uri.queryParameters['mode'] == 'recovery',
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
            preparedOperationController: preparedOperationController,
          );
        },
      ),
      GoRoute(
        path: '/create/android-auto',
        builder: (context, state) {
          final draft = state.extra;
          final controller = preparedOperationController;
          if (draft is! CarCreateDraft || controller == null) {
            return CreateRideScreen(
              rideApi: rideApi,
              sessionController: sessionController,
              avatarRepository: avatarRepository,
              preparedOperationController: controller,
            );
          }
          return CarCreateRouteScreen(
            rideApi: rideApi,
            preparedOperationController: controller,
            draft: draft,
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
            rideApi: rideApi,
            preparedOperationController: preparedOperationController,
            initialCode: state.uri.queryParameters['code'],
          );
        },
      ),
      GoRoute(
        path: '/ride/:rideId/routes',
        builder: (context, state) => RouteChoiceScreen(
          rideApi: rideApi,
          sessionController: sessionController,
          routeMapBuilder: routeMapBuilder,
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
          alertRuntimeController: alertRuntimeController,
          rideApi: rideApi,
          supabaseClient: supabaseClient,
          avatarRepository: avatarRepository,
          mapId: mapId,
        ),
      ),
    ],
  );

  Future<void> dispose() async {
    await _authSubscription?.cancel();
    router.dispose();
    sessionController.dispose();
  }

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
    sessionController.resetForAuthChange();
  }

  String get _initialLocation {
    return _rideLocation ?? '/';
  }

  String? get _rideLocation {
    final state = sessionController.state;
    final rideId = state.ride?.id;
    if (rideId == null) return null;
    return switch (state.status) {
      RideSessionStatus.waitingRoom => '/ride/$rideId/waiting',
      RideSessionStatus.activeRide => '/ride/$rideId/live',
      _ => null,
    };
  }
}
