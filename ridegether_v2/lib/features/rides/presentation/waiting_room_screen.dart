import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../core/theme/ride_gether_colors.dart';
import '../../../core/theme/ride_gether_spacing.dart';
import '../../../core/widgets/ambient_background.dart';
import '../../../core/widgets/brand_danger_button.dart';
import '../../../core/widgets/brand_gradient_button.dart';
import '../application/ride_session_controller.dart';
import '../domain/ride_join_link.dart';

class WaitingRoomScreen extends StatefulWidget {
  const WaitingRoomScreen({super.key, required this.sessionController});
  final RideSessionController sessionController;
  @override
  State<WaitingRoomScreen> createState() => _WaitingRoomScreenState();
}

class _WaitingRoomScreenState extends State<WaitingRoomScreen> {
  Timer? _poll;
  bool _navigating = false;
  bool _confirmingLeave = false;

  @override
  void initState() {
    super.initState();
    widget.sessionController.addListener(_onStateChanged);
    _poll = Timer.periodic(
      const Duration(seconds: 3),
      (_) => widget.sessionController.refresh(),
    );
  }

  void _onStateChanged() {
    final state = widget.sessionController.state;
    if (!mounted ||
        _navigating ||
        state.status != RideSessionStatus.activeRide ||
        state.ride == null) {
      return;
    }
    _navigating = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.go('/ride/${state.ride!.id}/live');
    });
  }

  Future<void> _copyJoinCode(String code) async {
    try {
      await Clipboard.setData(ClipboardData(text: code));
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Join code copied')));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Could not copy ride code')));
    }
  }

  Future<void> _leaveRide() async {
    if (_confirmingLeave ||
        widget.sessionController.state.status == RideSessionStatus.loading) {
      return;
    }
    _confirmingLeave = true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Leave this ride?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          BrandDangerButton(
            label: 'Leave ride',
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (confirmed == true) {
      await widget.sessionController.leaveRide();
    }
    _confirmingLeave = false;
    if (mounted &&
        confirmed == true &&
        widget.sessionController.state.status == RideSessionStatus.ended) {
      context.go('/');
    }
  }

  Future<void> _showRideQr(String code) async {
    final link = RideJoinLink.shareUrl(code);
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Share this ride'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox.square(
              dimension: 240,
              child: QrImageView(
                data: link,
                version: QrVersions.auto,
                backgroundColor: Colors.white,
                padding: const EdgeInsets.all(32),
                semanticsLabel: 'QR code to join this ride',
              ),
            ),
            const SizedBox(height: 12),
            SelectableText(code),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: link));
              if (!context.mounted || !mounted) return;
              Navigator.of(context).pop();
              ScaffoldMessenger.of(
                this.context,
              ).showSnackBar(const SnackBar(content: Text('Ride link copied')));
            },
            child: const Text('Copy link'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _poll?.cancel();
    widget.sessionController.removeListener(_onStateChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Waiting Room'),
      actions: [
        IconButton(
          onPressed: widget.sessionController.refresh,
          icon: const Icon(Icons.refresh),
          tooltip: 'Refresh ride',
        ),
      ],
    ),
    body: AmbientBackground(
      child: ListenableBuilder(
        listenable: widget.sessionController,
        builder: (context, _) {
          final state = widget.sessionController.state;
          final ride = state.ride;
          if (ride == null) {
            return const Center(
              child: Text('Join or create a ride to continue.'),
            );
          }
          final isLeader = state.members.any(
            (m) => m.id == state.myMemberId && m.isLeader,
          );
          final isRider = state.members.any(
            (m) => m.id == state.myMemberId && !m.isLeader,
          );
          final canChooseAnotherRoute = ride.isWaiting && isLeader;
          final route = state.activeRoute;
          final textTheme = Theme.of(context).textTheme;
          return ListView(
            padding: EdgeInsets.all(RideGetherSpacing.screenMargin(context)),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(RideGetherSpacing.lg),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Destination: ${ride.destinationName}',
                        style: textTheme.titleMedium,
                      ),
                      const SizedBox(height: RideGetherSpacing.sm),
                      Row(
                        children: [
                          Expanded(
                            child: SelectableText(
                              'Share code: ${ride.code}',
                              style: textTheme.bodySmall,
                            ),
                          ),
                          IconButton(
                            key: const Key('copyJoinCodeButton'),
                            onPressed: () => _copyJoinCode(ride.code),
                            tooltip: 'Copy code',
                            icon: const Icon(Icons.copy_rounded),
                          ),
                          IconButton(
                            key: const Key('showRideQrButton'),
                            onPressed: () => _showRideQr(ride.code),
                            tooltip: 'Show QR code',
                            icon: const Icon(Icons.qr_code_2_rounded),
                          ),
                        ],
                      ),
                      const SizedBox(height: RideGetherSpacing.sm),
                      if (route != null) ...[
                        Text(
                          '${(route.distanceM / 1000).toStringAsFixed(1)} km '
                          '\u2022 ${(route.durationS / 60).round()} min',
                        ),
                        if (route.waypoints.isNotEmpty)
                          Text(
                            'Stops: ${route.waypoints.map((stop) => stop.name).join(' → ')}',
                            style: textTheme.bodySmall,
                          ),
                        for (final stop in route.waypoints)
                          if (stop.category.name != 'other' ||
                              stop.dwellS > 0 ||
                              stop.notes.isNotEmpty ||
                              stop.etaS != null)
                            Text(
                              '${stop.name}: ${stop.etaS == null ? '' : 'ETA +${(stop.etaS! / 60).ceil()} min after departure - '}${stop.categoryLabel} - planned wait ${(stop.dwellS / 60).ceil()} min${stop.notes.isEmpty ? '' : ' - ${stop.notes}'}',
                              style: textTheme.bodySmall,
                            ),
                      ] else
                        Text(
                          'Waiting for the leader to choose a route\u2026',
                          style: textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: RideGetherSpacing.lg),
              Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: RideGetherSpacing.sm,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: RideGetherSpacing.lg,
                        ),
                        child: Text(
                          'Riders (${state.members.length})',
                          style: textTheme.titleMedium,
                        ),
                      ),
                      for (final member in state.members)
                        ListTile(
                          dense: true,
                          title: Text(member.displayName),
                          trailing: member.isLeader ? const _LeaderTag() : null,
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: RideGetherSpacing.xl),
              if (state.errorMessage != null) ...[
                Text(
                  state.errorMessage!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                const SizedBox(height: RideGetherSpacing.md),
              ],
              if (isLeader)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (canChooseAnotherRoute) ...[
                      OutlinedButton.icon(
                        key: const Key('chooseAnotherRouteButton'),
                        onPressed: () =>
                            context.replace('/ride/${ride.id}/routes'),
                        icon: const Icon(Icons.alt_route_rounded),
                        label: const Text('Choose another route'),
                      ),
                      const SizedBox(height: RideGetherSpacing.md),
                    ],
                    BrandGradientButton(
                      label: 'Start Ride',
                      onPressed:
                          !ride.isWaiting ||
                              state.status == RideSessionStatus.loading ||
                              route == null
                          ? null
                          : widget.sessionController.startRide,
                    ),
                  ],
                )
              else ...[
                const Center(
                  child: Text('Waiting for the leader to start\u2026'),
                ),
                if (isRider) ...[
                  const SizedBox(height: RideGetherSpacing.lg),
                  OutlinedButton.icon(
                    key: const Key('leaveWaitingRideButton'),
                    onPressed: state.status == RideSessionStatus.loading
                        ? null
                        : _leaveRide,
                    icon: const Icon(Icons.exit_to_app),
                    label: const Text('Leave ride'),
                  ),
                ],
              ],
            ],
          );
        },
      ),
    ),
  );
}

class _LeaderTag extends StatelessWidget {
  const _LeaderTag();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: RideGetherColors.accentSolid.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(8),
      ),
      child: const Text(
        'Leader',
        style: TextStyle(
          color: RideGetherColors.accentSolid,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
