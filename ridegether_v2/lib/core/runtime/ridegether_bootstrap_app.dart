import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app.dart';
import '../theme/ride_gether_theme.dart';
import 'ridegether_runtime.dart';

typedef RideGetherReadyBuilder = Widget Function(RideGetherRuntime runtime);

/// Gives the phone a first frame while the process-owned runtime restores.
///
/// Android Auto can start the same Dart runtime without an Activity. This
/// widget performs no permission, disclosure, browser, or other Activity-only
/// work while bootstrap is pending or failed.
class RideGetherBootstrapApp extends StatefulWidget {
  const RideGetherBootstrapApp({
    super.key,
    required this.bootstrap,
    this.readyBuilder,
  });

  final RideGetherRuntimeBootstrap bootstrap;
  final RideGetherReadyBuilder? readyBuilder;

  @override
  State<RideGetherBootstrapApp> createState() => _RideGetherBootstrapAppState();
}

class _RideGetherBootstrapAppState extends State<RideGetherBootstrapApp>
    with WidgetsBindingObserver {
  RideGetherRuntime? _runtime;
  bool _loading = true;
  bool _retryable = false;
  bool _retryWhenForeground = false;
  int _resumeGeneration = 0;
  int? _retriedResumeGeneration;
  int _attempt = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_start());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _resumeGeneration++;
      _retryForegroundStart();
    }
  }

  void _retryForegroundStart() {
    if (!_retryWhenForeground ||
        _loading ||
        _retriedResumeGeneration == _resumeGeneration) {
      return;
    }
    _retriedResumeGeneration = _resumeGeneration;
    unawaited(_start());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _start() async {
    final attempt = ++_attempt;
    if (mounted) {
      setState(() {
        _loading = true;
        _retryable = false;
        _retryWhenForeground = false;
      });
    }
    try {
      final runtime = await widget.bootstrap.start();
      if (!mounted || attempt != _attempt) return;
      setState(() {
        _runtime = runtime;
        _loading = false;
      });
    } on Object catch (error) {
      if (!mounted || attempt != _attempt) return;
      setState(() {
        _loading = false;
        _retryable = widget.bootstrap.snapshot.availableActions.contains(
          'retryBootstrap',
        );
        _retryWhenForeground =
            error is PlatformException &&
            error.code == 'ride_alert_foreground_required';
      });
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _retryForegroundStart();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final runtime = _runtime;
    if (runtime != null) {
      return (widget.readyBuilder ?? _buildReadyApp)(runtime);
    }
    return MaterialApp(
      title: 'RideGether',
      theme: rideGetherTheme,
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: _loading
                  ? const CircularProgressIndicator()
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _retryable
                              ? 'RideGether is temporarily unavailable.'
                              : 'RideGether could not start on this device.',
                          textAlign: TextAlign.center,
                          style: rideGetherTheme.textTheme.titleLarge,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _retryWhenForeground
                              ? 'Open RideGether on your phone to resume ride alerts.'
                              : _retryable
                              ? 'Check your connection, then try again.'
                              : 'Check the app configuration and install the latest build.',
                          textAlign: TextAlign.center,
                        ),
                        if (_retryable) ...[
                          const SizedBox(height: 20),
                          FilledButton(
                            onPressed: _start,
                            child: const Text('Try again'),
                          ),
                        ],
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildReadyApp(RideGetherRuntime runtime) => RideGetherApp(
    router: runtime.appRouter.router,
    startupDiagnostic: runtime.startupDiagnostic,
    showOpeningExperience: true,
  );
}
