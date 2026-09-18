import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../application/ride_session_controller.dart';

class WaitingRoomScreen extends StatefulWidget {
  const WaitingRoomScreen({super.key, required this.sessionController});
  final RideSessionController sessionController;
  @override
  State<WaitingRoomScreen> createState() => _WaitingRoomScreenState();
}

class _WaitingRoomScreenState extends State<WaitingRoomScreen> {
  Timer? _poll;
  bool _navigating = false;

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
    body: ListenableBuilder(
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
        final route = state.activeRoute;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text('Destination: ${ride.destinationName}'),
            const SizedBox(height: 8),
            SelectableText('Share code: ${ride.code}'),
            const SizedBox(height: 8),
            if (route != null)
              Text(
                '${(route.distanceM / 1000).toStringAsFixed(1)} km · ${(route.durationS / 60).round()} min',
              )
            else
              const Text('Waiting for the leader to choose a route…'),
            const SizedBox(height: 16),
            Text('Riders (${state.members.length}):'),
            for (final member in state.members)
              Text(
                member.isLeader
                    ? '${member.displayName} (leader)'
                    : member.displayName,
              ),
            const SizedBox(height: 24),
            if (state.errorMessage != null)
              Text(
                state.errorMessage!,
                style: const TextStyle(color: Colors.red),
              ),
            if (isLeader)
              ElevatedButton(
                onPressed:
                    state.status == RideSessionStatus.loading || route == null
                    ? null
                    : widget.sessionController.startRide,
                child: const Text('Start Ride'),
              )
            else
              const Text('Waiting for the leader to start…'),
          ],
        );
      },
    ),
  );
}
