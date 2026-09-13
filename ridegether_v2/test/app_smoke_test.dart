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
}
