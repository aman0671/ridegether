import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'core/theme/ride_gether_theme.dart';
import 'features/opening/presentation/opening_experience.dart';
import 'features/rides/domain/ride_join_link.dart';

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
  static bool _startupLinkChecked = false;
  late bool _showStartupDiagnostic = widget.startupDiagnostic != null;
  late bool _showOpeningExperience =
      widget.showOpeningExperience && widget.startupDiagnostic == null;
  StreamSubscription<Uri>? _deepLinkSubscription;
  int _deepLinkRevision = 0;

  @override
  void initState() {
    super.initState();
    try {
      final links = AppLinks();
      _deepLinkSubscription = links.uriLinkStream.listen((uri) {
        _deepLinkRevision++;
        _handleDeepLink(uri);
      }, onError: (Object _) {});
      if (!_startupLinkChecked) {
        _startupLinkChecked = true;
        unawaited(_restoreStartupLink(links));
      }
    } on Object {
      // Deep links are optional on desktop and in widget-test environments.
    }
  }

  Future<void> _restoreStartupLink(AppLinks links) async {
    final revision = _deepLinkRevision;
    try {
      final uri = await links.getLatestLink();
      if (uri != null && revision == _deepLinkRevision) _handleDeepLink(uri);
    } on Object {
      return;
    }
  }

  void _handleDeepLink(Uri uri) {
    final code = RideJoinLink.codeFromUri(uri);
    if (!mounted || code == null) return;
    widget.router.go('/join?code=${Uri.encodeQueryComponent(code)}');
  }

  @override
  void dispose() {
    unawaited(_deepLinkSubscription?.cancel());
    super.dispose();
  }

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
                content: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 160),
                  child: SingleChildScrollView(
                    child: SelectableText(widget.startupDiagnostic!),
                  ),
                ),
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
