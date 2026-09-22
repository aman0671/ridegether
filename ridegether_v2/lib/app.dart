import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'core/theme/ride_gether_theme.dart';
import 'features/opening/presentation/opening_experience.dart';

class RideGetherApp extends StatefulWidget {
  const RideGetherApp({
    super.key,
    required this.router,
    this.startupDiagnostic,
    this.showOpeningExperience = false,
  });

  final GoRouter router;
  final String? startupDiagnostic;
  final bool showOpeningExperience;

  static final messengerKey = GlobalKey<ScaffoldMessengerState>();

  static void showRootMessage(String message) {
    final messenger = messengerKey.currentState;
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  State<RideGetherApp> createState() => _RideGetherAppState();
}

class _RideGetherAppState extends State<RideGetherApp> {
  late bool _showStartupDiagnostic = widget.startupDiagnostic != null;
  late bool _showOpeningExperience =
      widget.showOpeningExperience && widget.startupDiagnostic == null;

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'RideGether',
      theme: rideGetherTheme,
      routerConfig: widget.router,
      scaffoldMessengerKey: RideGetherApp.messengerKey,
      builder: (context, child) {
        Widget content = child ?? const SizedBox.shrink();
        if (_showStartupDiagnostic) {
          content = Column(
            children: [
              MaterialBanner(
                content: SelectableText(widget.startupDiagnostic!),
                actions: [
                  TextButton(
                    onPressed: () => setState(() {
                      _showStartupDiagnostic = false;
                    }),
                    child: const Text('Dismiss'),
                  ),
                ],
              ),
              Expanded(child: content),
            ],
          );
        }
        if (!_showOpeningExperience) return content;
        return Stack(
          fit: StackFit.expand,
          children: [
            ExcludeSemantics(child: content),
            OpeningExperience(
              onComplete: () {
                if (mounted) {
                  setState(() => _showOpeningExperience = false);
                }
              },
            ),
          ],
        );
      },
    );
  }
}
