import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/app.dart';
import 'package:ridegether_v2/core/navigation/app_router.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';

class _FakeRideApiClient implements RideApiClient {
  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async => {};
}

void main() {
  testWidgets('restores a startup ride link missed during bootstrap', (
    tester,
  ) async {
    const channel = MethodChannel('com.llfbandit.app_links/messages');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'getLatestLink') {
        return 'https://ridegether.netlify.app/?ride=abcd1234';
      }
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );

    final router = AppRouter(RideApi(_FakeRideApiClient())).router;
    await tester.pumpWidget(RideGetherApp(router: router));
    await tester.pump();
    await tester.pump();
    expect(router.routeInformationProvider.value.uri.path, '/join');
    expect(
      router.routeInformationProvider.value.uri.queryParameters['code'],
      'ABCD-1234',
    );
  });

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

  testWidgets('long startup diagnostics remain scrollable and dismissible', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final router = AppRouter(RideApi(_FakeRideApiClient())).router;
    await tester.pumpWidget(
      RideGetherApp(
        router: router,
        startupDiagnostic:
            'Previous navigation process exit\n${'stack trace\n' * 200}',
      ),
    );

    expect(tester.takeException(), isNull);
    expect(tester.getRect(find.text('Dismiss')).bottom, lessThanOrEqualTo(640));
    final diagnostic = find.textContaining('Previous navigation process exit');
    final initialTop = tester.getTopLeft(diagnostic).dy;
    await tester.drag(
      find.descendant(
        of: find.byType(MaterialBanner),
        matching: find.byType(SingleChildScrollView),
      ),
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(diagnostic).dy, lessThan(initialTop));
    await tester.tap(find.text('Dismiss'));
    await tester.pump();
    expect(
      find.textContaining('Previous navigation process exit'),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });
}
