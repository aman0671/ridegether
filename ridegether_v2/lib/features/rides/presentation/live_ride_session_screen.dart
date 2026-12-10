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
import '../../navigation/application/navigation_service.dart';
import '../application/ride_session_controller.dart';
import '../data/ride_api.dart';
import '../domain/ride_route_progress.dart';
import 'active_route_change_sheet.dart';
import 'route_proposal_sheet.dart';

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
  Timer? _dwellTick;
  bool _waitingForDwell = false;
  bool _confirming = false;
  bool _terminalExitRequested = false;
  bool _routeProgressPending = false;
  RideAlertPlatform? _alertPlatform;
  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid) _alertPlatform = AndroidRideAlertPlatform();
    _dwellTick = Timer.periodic(const Duration(seconds: 1), (_) {
      final progress = widget.sessionController.state.routeProgress;
      final waiting =
          progress?.minimumDepartureAt != null &&
          progress?.status == RideRouteProgressStatus.waiting &&
          !progress!.dwellCompleteAt(DateTime.now());
      if (mounted && (waiting || _waitingForDwell)) setState(() {});
      _waitingForDwell = waiting;
    });
    _poll = Timer.periodic(
      const Duration(seconds: 20),
      (_) => widget.sessionController.refresh(),
    );
  }

  @override
  void dispose() {
    _poll?.cancel();
    _dwellTick?.cancel();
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

  Future<void> _openRouteRequests() async {
    final api = widget.rideApi;
    if (api == null) return;
    await widget.sessionController.refresh();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => RouteProposalSheet(
        rideApi: api,
        sessionController: widget.sessionController,
      ),
    );
  }

  Future<void> _openRouteChange() async {
    final rideApi = widget.rideApi;
    if (rideApi == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => ActiveRouteChangeSheet(
        rideApi: rideApi,
        sessionController: widget.sessionController,
      ),
    );
  }

  Future<void> _updateRouteProgress(
    RideRouteProgressAction action,
    int stopIndex,
  ) async {
    if (_routeProgressPending) return;
    setState(() => _routeProgressPending = true);
    try {
      await widget.sessionController.updateRouteProgress(
        action: action,
        stopIndex: stopIndex,
      );
    } on Object {
      // The session controller retains the active ride and exposes safe errors.
    } finally {
      if (mounted) setState(() => _routeProgressPending = false);
    }
  }

  Future<void> _reportWaypointArrival(NavigationWaypointArrival arrival) async {
    final current = widget.sessionController.state.routeProgress;
    if (current == null ||
        current.routeVersion != arrival.routeVersion ||
        current.nextStopIndex != arrival.stopIndex ||
        current.status != RideRouteProgressStatus.enRoute) {
      return;
    }
    try {
      await widget.sessionController.updateRouteProgress(
        action: RideRouteProgressAction.arrive,
        stopIndex: arrival.stopIndex,
      );
    } on Object {
      // Background SDK callbacks must not leak transient API failures.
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
      final progress = state.routeProgress;
      final dwellComplete = progress?.dwellCompleteAt(DateTime.now()) ?? true;
      final stopIndex = progress?.nextStopIndex;
      final currentStop =
          stopIndex != null && stopIndex < route.waypoints.length
          ? route.waypoints[stopIndex]
          : null;
      final allRidersArrived =
          progress != null &&
          progress.arrivedMemberIds.length >= state.members.length;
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
                route: route,
                routeProgress: progress,
                onWaypointArrival: (arrival) =>
                    unawaited(_reportWaypointArrival(arrival)),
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
                rideActions: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (currentStop != null &&
                        (currentStop.dwellS > 0 ||
                            currentStop.category.name != 'other'))
                      Text(
                        '${currentStop.categoryLabel} - planned wait ${(currentStop.dwellS / 60).ceil()} min',
                      ),
                    if (currentStop != null && currentStop.notes.isNotEmpty)
                      Text(currentStop.notes),
                    if (currentStop?.etaS != null)
                      Text(
                        'ETA +${(currentStop!.etaS! / 60).ceil()} min after departure',
                      ),
                    if (progress?.minimumDepartureAt != null && !dwellComplete)
                      Text(
                        'Planned wait: ${(progress!.minimumDepartureAt!.difference(DateTime.now()).inSeconds / 60).ceil().clamp(0, 120)} min remaining',
                      ),
                    if (widget.rideApi != null)
                      OutlinedButton.icon(
                        key: const Key('routeRequestsButton'),
                        onPressed: _openRouteRequests,
                        icon: const Icon(Icons.playlist_add_check_rounded),
                        label: Text(
                          'Requests (${state.ride?.routeProposals.where((proposal) => proposal.isPendingAt(DateTime.now())).length ?? 0})',
                        ),
                      ),
                    if (currentStop != null)
                      Text(
                        progress?.arrivedMemberIds.contains(state.myMemberId) ==
                                true
                            ? 'Waiting at ${currentStop.name} '
                                  '(${progress!.arrivedMemberIds.length}/${state.members.length} arrived)'
                            : 'Next stop: ${currentStop.name}'
                                  '${progress?.status == RideRouteProgressStatus.waiting ? ' (${progress!.arrivedMemberIds.length}/${state.members.length} arrived)' : ''}',
                      ),
                    if (leader && currentStop != null)
                      OutlinedButton.icon(
                        key: const Key('skipGroupStopButton'),
                        onPressed: _routeProgressPending
                            ? null
                            : () => _updateRouteProgress(
                                RideRouteProgressAction.skip,
                                stopIndex!,
                              ),
                        icon: const Icon(Icons.skip_next_rounded),
                        label: const Text('Skip stop'),
                      ),
                    if (leader &&
                        currentStop != null &&
                        progress?.status == RideRouteProgressStatus.waiting)
                      OutlinedButton.icon(
                        key: const Key('resumeGroupRouteButton'),
                        onPressed:
                            _routeProgressPending ||
                                !allRidersArrived ||
                                (currentStop.dwellS > 0 &&
                                    (progress.minimumDepartureAt == null ||
                                        !dwellComplete))
                            ? null
                            : () => _updateRouteProgress(
                                RideRouteProgressAction.resume,
                                stopIndex!,
                              ),
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: const Text('Continue group'),
                      ),
                    if (leader)
                      OutlinedButton.icon(
                        key: const Key('changeGroupRouteButton'),
                        onPressed:
                            state.status == RideSessionStatus.loading ||
                                widget.rideApi == null
                            ? null
                            : _openRouteChange,
                        icon: const Icon(Icons.alt_route_rounded),
                        label: const Text('Change route'),
                      ),
                    BrandDangerButton(
                      label: leader ? 'End ride' : 'Leave ride',
                      onPressed: state.status == RideSessionStatus.loading
                          ? null
                          : _exit,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}
