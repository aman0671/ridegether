import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

abstract class OpeningVideoPlayer implements Listenable {
  Future<void> initialize();
  Future<void> play();
  Future<void> setMuted();
  Future<void> dispose();

  bool get isInitialized;
  bool get isCompleted;
  bool get hasRenderedFrame;
  double get aspectRatio;
  Duration get duration;
  Widget buildView();
}

class AssetOpeningVideoPlayer extends OpeningVideoPlayer {
  AssetOpeningVideoPlayer(String asset)
    : _controller = VideoPlayerController.asset(asset);

  final VideoPlayerController _controller;

  @override
  bool get isInitialized => _controller.value.isInitialized;

  @override
  bool get isCompleted => _controller.value.isCompleted;

  @override
  bool get hasRenderedFrame =>
      _controller.value.position > Duration.zero || isCompleted;

  @override
  double get aspectRatio => _controller.value.aspectRatio;

  @override
  Duration get duration => _controller.value.duration;

  @override
  void addListener(VoidCallback listener) => _controller.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _controller.removeListener(listener);

  @override
  Future<void> initialize() => _controller.initialize();

  @override
  Future<void> play() => _controller.play();

  @override
  Future<void> setMuted() => _controller.setVolume(0);

  @override
  Widget buildView() => VideoPlayer(_controller);

  @override
  Future<void> dispose() => _controller.dispose();
}

class OpeningExperience extends StatefulWidget {
  const OpeningExperience({
    super.key,
    required this.onComplete,
    this.player,
    this.reducedMotionDuration = const Duration(milliseconds: 900),
  });

  static const videoAsset = 'assets/branding/ridegether_intro.mp4';
  static const logoAsset = 'assets/branding/ridegether_logo.png';

  final VoidCallback onComplete;
  final OpeningVideoPlayer? player;
  final Duration reducedMotionDuration;

  @override
  State<OpeningExperience> createState() => _OpeningExperienceState();
}

class _OpeningExperienceState extends State<OpeningExperience> {
  late final OpeningVideoPlayer _player;
  Timer? _completionTimer;
  bool _started = false;
  bool _reducedMotion = false;
  bool _videoReady = false;
  bool _videoVisible = false;
  bool _videoFailed = false;
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    _player =
        widget.player ?? AssetOpeningVideoPlayer(OpeningExperience.videoAsset);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _reducedMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (_reducedMotion) {
      _scheduleFallbackCompletion();
    } else {
      _player.addListener(_handlePlayerChanged);
      unawaited(_startVideo());
    }
  }

  Future<void> _startVideo() async {
    try {
      await _player.initialize();
      if (!mounted) return;
      await _player.setMuted();
      if (!mounted) return;
      setState(() => _videoReady = true);
      final timeout = _player.duration + const Duration(seconds: 2);
      _completionTimer = Timer(timeout, _complete);
      await _player.play();
    } catch (_) {
      if (!mounted) return;
      setState(() => _videoFailed = true);
      _scheduleFallbackCompletion();
    }
  }

  void _handlePlayerChanged() {
    if (!_videoVisible && _player.hasRenderedFrame && mounted) {
      setState(() => _videoVisible = true);
    }
    if (_player.isCompleted) _complete();
  }

  void _scheduleFallbackCompletion() {
    _completionTimer?.cancel();
    _completionTimer = Timer(widget.reducedMotionDuration, _complete);
  }

  void _complete() {
    if (_completed) return;
    _completed = true;
    _completionTimer?.cancel();
    widget.onComplete();
  }

  @override
  void dispose() {
    _completionTimer?.cancel();
    if (!_reducedMotion) {
      _player.removeListener(_handlePlayerChanged);
    }
    unawaited(_player.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Widget content;
    if (_reducedMotion || _videoFailed) {
      content = const _FallbackBrandFrame();
    } else {
      final aspectRatio = _videoReady && _player.aspectRatio > 0
          ? _player.aspectRatio
          : 9 / 16;
      content = Material(
        key: const ValueKey('opening-video'),
        color: Colors.black,
        child: Semantics(
          label: 'RideGether opening video',
          child: SizedBox.expand(
            child: _videoReady && _videoVisible
                ? Center(
                    child: AspectRatio(
                      aspectRatio: aspectRatio,
                      child: _player.buildView(),
                    ),
                  )
                : const ColoredBox(
                    key: ValueKey('opening-video-placeholder'),
                    color: Colors.black,
                  ),
          ),
        ),
      );
    }

    return Semantics(
      button: true,
      child: GestureDetector(
        key: const ValueKey('opening-surface'),
        behavior: HitTestBehavior.opaque,
        onTap: _complete,
        child: content,
      ),
    );
  }
}

class _FallbackBrandFrame extends StatelessWidget {
  const _FallbackBrandFrame();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'RideGether. Ride more. Together.',
      child: const Material(
        color: Color(0xFF020B12),
        child: Center(child: _FallbackLogo()),
      ),
    );
  }
}

class _FallbackLogo extends StatelessWidget {
  const _FallbackLogo();

  @override
  Widget build(BuildContext context) {
    final width = (MediaQuery.sizeOf(context).shortestSide * 0.72).clamp(
      250.0,
      430.0,
    );
    return SizedBox(
      width: width,
      child: Image.asset(OpeningExperience.logoAsset, fit: BoxFit.contain),
    );
  }
}
