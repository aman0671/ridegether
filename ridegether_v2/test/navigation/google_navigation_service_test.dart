import 'package:flutter_test/flutter_test.dart';
import 'package:google_navigation_flutter/google_navigation_flutter.dart';
import 'package:ridegether_v2/features/navigation/domain/navigation_location.dart';
import 'package:ridegether_v2/features/navigation/infrastructure/google_navigation_service.dart';

void main() {
  test('maps RideGether travel modes to Google Navigation modes', () {
    expect(
      googleNavigationTravelModeFor('TWO_WHEELER'),
      NavigationTravelMode.twoWheeler,
    );
    expect(
      googleNavigationTravelModeFor('DRIVE'),
      NavigationTravelMode.driving,
    );
  });

  test('waits until Android persists navigation terms acceptance', () async {
    var checks = 0;

    final accepted = await waitForAcceptedNavigationTerms(
      check: () async => ++checks == 3,
      retryDelay: Duration.zero,
    );

    expect(accepted, isTrue);
    expect(checks, 3);
  });

  test('stops checking when navigation terms remain unaccepted', () async {
    var checks = 0;

    final accepted = await waitForAcceptedNavigationTerms(
      check: () async {
        checks++;
        return false;
      },
      retryDelay: Duration.zero,
      maxChecks: 4,
    );

    expect(accepted, isFalse);
    expect(checks, 4);
  });

  test('maps Google road-snapped coordinates to a UTC location', () {
    final recordedAt = DateTime(2026, 9, 18, 12, 30);

    final location = googleRoadSnappedNavigationLocation(
      latitude: 12.9716,
      longitude: 77.5946,
      now: () => recordedAt,
    );

    expect(
      location,
      isA<NavigationLocation>()
          .having((value) => value.latitude, 'latitude', 12.9716)
          .having((value) => value.longitude, 'longitude', 77.5946)
          .having((value) => value.accuracyM, 'accuracy', isNull)
          .having((value) => value.headingDeg, 'heading', isNull)
          .having((value) => value.speedMps, 'speed', isNull)
          .having(
            (value) => value.recordedAt,
            'recordedAt',
            recordedAt.toUtc(),
          ),
    );
    expect(location.recordedAt!.isUtc, isTrue);
  });
}
