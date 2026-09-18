import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/app.dart';
import 'package:ridegether_v2/core/navigation/app_router.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';

class _FakeRideApiClient implements RideApiClient {
  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async => {};
}

void main() {
  testWidgets('renders RideGether home shell', (tester) async {
    final router = AppRouter(RideApi(_FakeRideApiClient())).router;
    await tester.pumpWidget(RideGetherApp(router: router));
    expect(find.text('RideGether'), findsOneWidget);
  });

  testWidgets('keeps a previous native crash visible until dismissed', (
    tester,
  ) async {
    final router = AppRouter(RideApi(_FakeRideApiClient())).router;
    await tester.pumpWidget(
      RideGetherApp(
        router: router,
        startupDiagnostic:
            'Previous navigation process exit\nReason: CRASH_NATIVE (5)\n'
            'Last stage: START_GUIDANCE',
      ),
    );

    expect(find.textContaining('CRASH_NATIVE'), findsOneWidget);
    expect(find.textContaining('START_GUIDANCE'), findsOneWidget);
    await tester.tap(find.text('Dismiss'));
    await tester.pump();
    expect(find.textContaining('CRASH_NATIVE'), findsNothing);
  });
}
