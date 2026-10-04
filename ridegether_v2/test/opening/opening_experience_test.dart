import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/opening/presentation/opening_experience.dart';

void main() {
  testWidgets(
    'plays the supplied intro video unchanged and completes at its end',
    (tester) async {
      final player = _FakeOpeningVideoPlayer();
      var completed = false;

      await tester.pumpWidget(
        MaterialApp(
          home: OpeningExperience(
            player: player,
            onComplete: () => completed = true,
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const ValueKey('opening-video')), findsOneWidget);
      expect(find.byKey(const ValueKey('fake-video-surface')), findsOneWidget);
      expect(find.byKey(const ValueKey('opening-quote')), findsNothing);
      expect(find.byKey(const ValueKey('opening-bike-left')), findsNothing);
      expect(player.initialized, isTrue);
      expect(player.muted, isTrue);
      expect(player.played, isTrue);
      expect(completed, isFalse);

      player.finish();
      await tester.pump();
      expect(completed, isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      expect(player.disposed, isTrue);
    },
  );

  testWidgets(
    'a full-screen tap skips while the video is loading exactly once',
    (tester) async {
      final initializationGate = Completer<void>();
      final player = _FakeOpeningVideoPlayer(
        initializationGate: initializationGate,
      );
      var completions = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: OpeningExperience(
            player: player,
            onComplete: () => completions += 1,
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('opening-surface')));
      await tester.pump();
      expect(completions, 1);

      initializationGate.complete();
      await tester.pump();
      player.finish();
      await tester.pump();
      expect(completions, 1);
    },
  );

  testWidgets('a full-screen tap skips during playback without visible copy', (
    tester,
  ) async {
    final player = _FakeOpeningVideoPlayer();
    var completed = false;

    await tester.pumpWidget(
      MaterialApp(
        home: OpeningExperience(
          player: player,
          onComplete: () => completed = true,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Tap to skip'), findsNothing);
    await tester.tap(find.byKey(const Key('opening-surface')));
    await tester.pump();
    expect(completed, isTrue);
  });

  testWidgets('playback watchdog completes when the player call stalls', (
    tester,
  ) async {
    final playbackGate = Completer<void>();
    final player = _FakeOpeningVideoPlayer(playbackGate: playbackGate);
    var completions = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: OpeningExperience(
          player: player,
          onComplete: () => completions += 1,
        ),
      ),
    );
    await tester.pump();

    expect(player.played, isTrue);
    await tester.pump(const Duration(seconds: 8, milliseconds: 1));
    expect(completions, 1);

    playbackGate.complete();
    await tester.pump();
    expect(completions, 1);
  });

  testWidgets('keeps the dark placeholder until the first video frame', (
    tester,
  ) async {
    final player = _FakeOpeningVideoPlayer(automaticFirstFrame: false);

    await tester.pumpWidget(
      MaterialApp(
        home: OpeningExperience(player: player, onComplete: () {}),
      ),
    );
    await tester.pump();

    expect(find.byKey(const Key('opening-video-placeholder')), findsOneWidget);
    expect(find.byKey(const Key('fake-video-surface')), findsNothing);

    player.renderFirstFrame();
    await tester.pump();

    expect(find.byKey(const Key('opening-video-placeholder')), findsNothing);
    expect(find.byKey(const Key('fake-video-surface')), findsOneWidget);
  });

  testWidgets('a full-screen tap skips the static fallback', (tester) async {
    final player = _FakeOpeningVideoPlayer();
    var completed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: OpeningExperience(
            player: player,
            onComplete: () => completed = true,
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('opening-surface')));
    await tester.pump();
    expect(completed, isTrue);
  });

  testWidgets('shows a static brand treatment when motion is disabled', (
    tester,
  ) async {
    final player = _FakeOpeningVideoPlayer();
    var completed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: OpeningExperience(
            player: player,
            reducedMotionDuration: const Duration(milliseconds: 100),
            onComplete: () => completed = true,
          ),
        ),
      ),
    );

    expect(
      find.bySemanticsLabel('RideGether. Ride more. Together.'),
      findsOneWidget,
    );
    expect(player.initialized, isFalse);
    await tester.pump(const Duration(milliseconds: 102));
    expect(completed, isTrue);
  });

  testWidgets('falls back to the logo if video initialization fails', (
    tester,
  ) async {
    final player = _FakeOpeningVideoPlayer(failInitialization: true);
    var completed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: OpeningExperience(
          player: player,
          reducedMotionDuration: const Duration(milliseconds: 100),
          onComplete: () => completed = true,
        ),
      ),
    );
    await tester.pump();

    expect(
      find.bySemanticsLabel('RideGether. Ride more. Together.'),
      findsOneWidget,
    );
    await tester.pump(const Duration(milliseconds: 102));
    expect(completed, isTrue);
  });
}

class _FakeOpeningVideoPlayer extends ChangeNotifier
    implements OpeningVideoPlayer {
  _FakeOpeningVideoPlayer({
    this.failInitialization = false,
    this.initializationGate,
    this.playbackGate,
    this.automaticFirstFrame = true,
  });

  final bool failInitialization;
  final Completer<void>? initializationGate;
  final Completer<void>? playbackGate;
  final bool automaticFirstFrame;
  bool initialized = false;
  bool muted = false;
  bool played = false;
  bool disposed = false;
  bool completed = false;
  bool renderedFrame = false;

  @override
  bool get isInitialized => initialized;

  @override
  bool get isCompleted => completed;

  @override
  bool get hasRenderedFrame => renderedFrame;

  @override
  double get aspectRatio => 9 / 16;

  @override
  Duration get duration => const Duration(seconds: 6);

  @override
  Future<void> initialize() async {
    if (failInitialization) throw StateError('test initialization failure');
    await initializationGate?.future;
    initialized = true;
  }

  @override
  Future<void> setMuted() async => muted = true;

  @override
  Future<void> play() async {
    played = true;
    if (automaticFirstFrame) {
      renderedFrame = true;
      notifyListeners();
    }
    await playbackGate?.future;
  }

  @override
  Widget buildView() => const ColoredBox(
    key: ValueKey('fake-video-surface'),
    color: Colors.black,
  );

  void finish() {
    completed = true;
    notifyListeners();
  }

  void renderFirstFrame() {
    renderedFrame = true;
    notifyListeners();
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    super.dispose();
  }
}
