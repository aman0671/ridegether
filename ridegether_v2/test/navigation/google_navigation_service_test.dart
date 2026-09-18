import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/navigation/infrastructure/google_navigation_service.dart';

void main() {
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
}
