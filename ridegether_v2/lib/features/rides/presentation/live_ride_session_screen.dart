import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../navigation/presentation/live_navigation_screen.dart';
import '../../group_riding/data/rider_avatar_repository.dart';
import '../../ride_alerts/application/ride_alert_platform.dart';
import '../../ride_alerts/application/ride_alert_runtime_controller.dart';
import '../../ride_alerts/infrastructure/android_ride_alert_platform.dart';
import '../../../core/widgets/brand_danger_button.dart';
import '../../../core/widgets/responsive_dialog_width.dart';
import '../application/ride_session_controller.dart';
import '../data/ride_api.dart';

/// Owns authoritative ride lifecycle; disposing the child ends local SDK guidance.
class LiveRideSessionScreen extends StatefulWidget {
  const LiveRideSessionScreen({
    super.key,
    required this.sessionController,
    this.alertRuntimeController,
    this.rideApi,
    this.supabaseClient,
    this.avatarRepository,
    this.mapId,
  });
  final RideSessionController sessionController;
  final RideAlertRuntimeController? alertRuntimeController;
  final RideApi? rideApi;
  final SupabaseClient? supabaseClient;
  final RiderAvatarRepository? avatarRepository;
  final String? mapId;
  @override
  State<LiveRideSessionScreen> createState() => _LiveRideSessionScreenState();
}

class _LiveRideSessionScreenState extends State<LiveRideSessionScreen> {
  Timer? _poll;
  bool _confirming = false;
  bool _terminalExitRequested = false;
  RideAlertPlatform? _alertPlatform;
  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid) _alertPlatform = AndroidRideAlertPlatform();
    _poll = Timer.periodic(
      const Duration(seconds: 20),
      (_) => widget.sessionController.refresh(),
    );
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _exit() async {
    if (_confirming ||
        widget.sessionController.state.status == RideSessionStatus.loading) {
      return;
    }
    _confirming = true;
    final state = widget.sessionController.state;
    final leader = state.members.any(
      (m) => m.id == state.myMemberId && m.isLeader,
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => ResponsiveDialogWidth(
        child: AlertDialog(
          title: Text(
            leader ? 'End this ride for everyone?' : 'Leave this ride?',
          ),
          content: const Text('Navigation will stop on this phone.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            BrandDangerButton(
              label: leader ? 'End ride' : 'Leave ride',
              onPressed: () => Navigator.pop(context, true),
            ),
          ],
        ),
      ),
    );
    _confirming = false;
    if (!mounted || confirmed != true) return;
    setState(() => _terminalExitRequested = true);
    if (leader) {
      await widget.sessionController.endRide();
    } else {
      await widget.sessionController.leaveRide();
    }
    if (mounted &&
        widget.sessionController.state.status != RideSessionStatus.ended) {
      setState(() => _terminalExitRequested = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.sessionController,
    builder: (context, _) {
      final state = widget.sessionController.state;
      if (state.status == RideSessionStatus.ended) {
        return Scaffold(
          appBar: AppBar(title: const Text('Ride finished')),
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(state.errorMessage ?? 'You are no longer in this ride.'),
                TextButton(
                  onPressed: () => context.go('/'),
                  child: const Text('Back to home'),
                ),
              ],
            ),
          ),
        );
      }
      final route = state.activeRoute;
      if (route == null) {
        return Scaffold(
          appBar: AppBar(title: const Text('Ride route')),
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('No route is available for this ride yet.'),
                TextButton(
                  onPressed: widget.sessionController.refresh,
                  child: const Text('Refresh'),
                ),
                TextButton(
                  onPressed: () => context.go('/'),
                  child: const Text('Back to home'),
                ),
              ],
            ),
          ),
        );
      }
      final leader = state.members.any(
        (m) => m.id == state.myMemberId && m.isLeader,
      );
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _exit();
        },
        child: Column(
          children: [
            if (state.errorMessage != null)
              SafeArea(
                bottom: false,
                child: Material(
                  color: Theme.of(context).colorScheme.errorContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(state.errorMessage!),
                  ),
                ),
              ),
            Expanded(
              child: LiveNavigationScreen(
                key: ValueKey(route.version),
                route: route,
                mapId: widget.mapId,
                joinCode: state.ride?.code,
                riderCount: state.members.length,
                sessionController: widget.sessionController,
                alertRuntimeController: widget.alertRuntimeController,
                rideApi: widget.rideApi,
                supabaseClient: widget.supabaseClient,
                avatarRepository: widget.avatarRepository,
                alertPlatform: _alertPlatform,
                rideId: state.ride?.id,
                members: state.members,
                currentMemberId: state.myMemberId,
                snapshots: state.locations,
                events: state.events,
                terminalRideExitRequested: _terminalExitRequested,
                rideActions: BrandDangerButton(
                  label: leader ? 'End ride' : 'Leave ride',
                  onPressed: state.status == RideSessionStatus.loading
                      ? null
                      : _exit,
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}
