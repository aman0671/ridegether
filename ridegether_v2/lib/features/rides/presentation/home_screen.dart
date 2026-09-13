import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('RideGether')),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ElevatedButton(
              onPressed: () => context.go('/create'),
              child: const Text('Create Ride'),
            ),
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: () => context.go('/join'),
              child: const Text('Join Ride'),
            ),
          ],
        ),
      ),
    );
  }
}
