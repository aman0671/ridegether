import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

class RideGetherApp extends StatefulWidget {
  const RideGetherApp({
    super.key,
    required this.router,
    this.startupDiagnostic,
  });

  final GoRouter router;
  final String? startupDiagnostic;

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

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'RideGether',
      routerConfig: widget.router,
      scaffoldMessengerKey: RideGetherApp.messengerKey,
      builder: (context, child) {
        if (!_showStartupDiagnostic) return child ?? const SizedBox.shrink();
        return Column(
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
            Expanded(child: child ?? const SizedBox.shrink()),
          ],
        );
      },
    );
  }
}
