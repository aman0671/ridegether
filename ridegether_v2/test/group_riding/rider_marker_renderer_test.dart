import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/group_riding/domain/rider_marker_state.dart';
import 'package:ridegether_v2/features/group_riding/presentation/rider_marker_renderer.dart';

void main() {
  RiderMarkerState marker({
    RiderFreshness freshness = RiderFreshness.live,
    bool isSos = false,
  }) => RiderMarkerState(
    memberId: 'member-1',
    displayName: 'Aman Kumar',
    avatarPath: null,
    latitude: 12,
    longitude: 77,
    recordedAt: DateTime.utc(2026, 9, 18, 12),
    freshness: freshness,
    isSos: isSos,
  );

  test('derives grapheme-safe initials from a display name', () {
    expect(riderInitials('Aman Kumar'), 'AK');
    expect(riderInitials('  Aman    Kumar  '), 'AK');
    expect(riderInitials('Prince'), 'PR');
    expect(riderInitials('Q'), 'Q');
    expect(riderInitials('👩🏽‍🚀 Rider'), '👩🏽‍🚀R');
  });

  testWidgets('renders a local PNG and falls back when avatar decoding fails', (
    tester,
  ) async {
    final renderer = RiderMarkerRenderer();

    final png = await tester.runAsync(
      () => renderer.render(marker(), Uint8List.fromList([0, 1, 2])),
    );

    expect(png, isNotNull);
    expect(
      png!.buffer.asUint8List(0, 8),
      Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]),
    );
    final dimensions = await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(png.buffer.asUint8List());
      try {
        final frame = await codec.getNextFrame();
        final result = (frame.image.width, frame.image.height);
        frame.image.dispose();
        return result;
      } finally {
        codec.dispose();
      }
    });
    expect(dimensions, (96, 122));
  });

  testWidgets('renders distinct live delayed and stale marker PNGs', (
    tester,
  ) async {
    final renderer = RiderMarkerRenderer();

    final images = await tester.runAsync(() async {
      return [
        await renderer.render(marker(), null),
        await renderer.render(marker(freshness: RiderFreshness.delayed), null),
        await renderer.render(marker(freshness: RiderFreshness.stale), null),
      ];
    });

    final live = images![0].buffer.asUint8List();
    final delayed = images[1].buffer.asUint8List();
    final stale = images[2].buffer.asUint8List();
    expect(delayed, isNot(orderedEquals(live)));
    expect(stale, isNot(orderedEquals(live)));
    expect(stale, isNot(orderedEquals(delayed)));
  });

  testWidgets('renders SOS emphasis inside the existing bitmap footprint', (
    tester,
  ) async {
    final renderer = RiderMarkerRenderer();

    final images = await tester.runAsync(() async {
      return [
        await renderer.render(marker(), null),
        await renderer.render(marker(isSos: true), null),
      ];
    });

    expect(
      images![1].buffer.asUint8List(),
      isNot(orderedEquals(images[0].buffer.asUint8List())),
    );
    final dimensions = await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(
        images[1].buffer.asUint8List(),
      );
      try {
        final frame = await codec.getNextFrame();
        final result = (frame.image.width, frame.image.height);
        frame.image.dispose();
        return result;
      } finally {
        codec.dispose();
      }
    });
    expect(dimensions, (96, 122));
  });

  testWidgets('renders a valid locally decoded photo into a PNG marker', (
    tester,
  ) async {
    final renderer = RiderMarkerRenderer();

    final png = await tester.runAsync(() async {
      final photo = await renderer.render(marker(), null);
      return renderer.render(marker(), photo.buffer.asUint8List());
    });

    expect(
      png!.buffer.asUint8List(0, 8),
      Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]),
    );
  });
}
