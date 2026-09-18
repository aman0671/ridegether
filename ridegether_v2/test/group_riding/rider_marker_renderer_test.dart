import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/group_riding/domain/rider_marker_state.dart';
import 'package:ridegether_v2/features/group_riding/presentation/rider_marker_renderer.dart';

void main() {
  final marker = RiderMarkerState(
    memberId: 'member-1',
    displayName: 'Aman Kumar',
    avatarPath: null,
    latitude: 12,
    longitude: 77,
    recordedAt: DateTime.utc(2026, 9, 18, 12),
    freshness: RiderFreshness.live,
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
      () => renderer.render(marker, Uint8List.fromList([0, 1, 2])),
    );

    expect(png, isNotNull);
    expect(
      png!.buffer.asUint8List(0, 8),
      Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]),
    );
  });
}
