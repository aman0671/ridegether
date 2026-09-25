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
  });

  final bool failInitialization;
  final Completer<void>? initializationGate;
  bool initialized = false;
  bool muted = false;
  bool played = false;
  bool disposed = false;
  bool completed = false;

  @override
  bool get isInitialized => initialized;

  @override
  bool get isCompleted => completed;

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
  Future<void> play() async => played = true;

  @override
  Widget buildView() => const ColoredBox(
    key: ValueKey('fake-video-surface'),
    color: Colors.black,
  );

  void finish() {
    completed = true;
    notifyListeners();
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    super.dispose();
  }
}
