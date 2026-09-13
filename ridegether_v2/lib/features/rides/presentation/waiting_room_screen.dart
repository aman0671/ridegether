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
  Future<void> _start() async {
    await widget.sessionController.startRide();
    if (!mounted) return;

    final state = widget.sessionController.state;
    final ride = state.ride;
    if (ride != null && state.status == RideSessionStatus.activeRide) {
      context.go('/ride/${ride.id}/live');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Waiting Room')),
      body: ListenableBuilder(
        listenable: widget.sessionController,
        builder: (context, _) {
          final state = widget.sessionController.state;
          final ride = state.ride;
          if (ride == null) {
            return const Center(child: CircularProgressIndicator());
          }

          final isLeader = state.members.any((m) => m.id == state.myMemberId && m.isLeader);
          final route = state.activeRoute;

          return Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Destination: ${ride.destinationName}'),
                const SizedBox(height: 8),
                Text('Share code: ${ride.code}'),
                const SizedBox(height: 8),
                if (route != null)
                  Text(
                    '${(route.distanceM / 1000).toStringAsFixed(1)} km · '
                    '${(route.durationS / 60).round()} min',
                  )
                else
                  const Text('Waiting for the leader to choose a route…'),
                const SizedBox(height: 16),
                Text('Riders (${state.members.length}):'),
                for (final member in state.members)
                  Text(member.isLeader ? '${member.displayName} (leader)' : member.displayName),
                const Spacer(),
                if (isLeader)
                  ElevatedButton(
                    onPressed: state.status == RideSessionStatus.loading || route == null ? null : _start,
                    child: const Text('Start Ride'),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}
