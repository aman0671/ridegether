import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/group_riding/domain/live_rider_state.dart';
import 'package:ridegether_v2/features/rides/domain/ride_location_snapshot.dart';

void main() {
  final now = DateTime.utc(2026, 9, 18, 12);
  final state = LiveRiderState(
    memberId: 'member-1',
    latitude: 12.9716,
    longitude: 77.5946,
    routeProgressM: 321.5,
    navigationState: 'onRoute',
    routeVersion: 2,
    recordedAt: DateTime.utc(2026, 9, 18, 11, 59, 55),
    speedMps: 8.5,
    headingDeg: 90,
    accuracyM: 4.2,
  );

  test('round trips every wire field using UTC timestamps', () {
    final decoded = LiveRiderState.fromJson(state.toJson(), now: now);

    expect(decoded, state);
    expect(decoded.recordedAt.isUtc, isTrue);
    expect(decoded.toJson()['recordedAt'], '2026-09-18T11:59:55.000Z');
  });

  test('rejects malformed live rider payloads', () {
    final invalidPayloads = <Map<String, dynamic>>[
      {...state.toJson(), 'latitude': double.nan},
      {...state.toJson(), 'latitude': 91},
      {
        ...state.toJson(),
        'recordedAt': DateTime.utc(2026, 9, 18, 12, 0, 31).toIso8601String(),
      },
      {...state.toJson(), 'memberId': '   '},
      {...state.toJson()}..remove('routeVersion'),
    ];

    for (final payload in invalidPayloads) {
      expect(
        () => LiveRiderState.fromJson(payload, now: now),
        throwsFormatException,
      );
    }
  });

  test('returns null when a legacy snapshot lacks live rider fields', () {
    final snapshot = RideLocationSnapshot(
      rideId: 'ride-1',
      memberId: 'member-1',
      latitude: 12.9716,
      longitude: 77.5946,
      recordedAt: DateTime.utc(2026, 9, 18, 11, 59, 55),
    );

    expect(LiveRiderState.fromSnapshot(snapshot, now: now), isNull);
  });

  test('creates a valid live rider state from a complete snapshot', () {
    final snapshot = RideLocationSnapshot(
      rideId: 'ride-1',
      memberId: 'member-1',
      latitude: 12.9716,
      longitude: 77.5946,
      recordedAt: DateTime.utc(2026, 9, 18, 11, 59, 55),
      speedMps: 8.5,
      headingDeg: 90,
      accuracyM: 4.2,
      routeProgressM: 321.5,
      navigationState: 'onRoute',
      routeVersion: 2,
    );

    expect(LiveRiderState.fromSnapshot(snapshot, now: now), state);
  });
}
