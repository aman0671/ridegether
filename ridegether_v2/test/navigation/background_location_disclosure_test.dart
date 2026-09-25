import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/navigation/presentation/background_location_disclosure.dart';

const _disclosureText =
    'RideGether collects location data to provide live rider positions, route progress, and ride safety alerts during an active ride, even when the app is closed or not in use. Your location is shared only with riders in the same active ride and is not used for advertising.';

Future<void> _showDisclosure(
  WidgetTester tester,
  ValueChanged<bool> onResult,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              onResult(await BackgroundLocationDisclosure.show(context));
            },
            child: const Text('Start navigation'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Start navigation'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows the complete approved copy before Continue', (
    tester,
  ) async {
    bool? result;
    await _showDisclosure(tester, (value) => result = value);

    expect(find.text(_disclosureText), findsOneWidget);
    expect(find.text('Continue'), findsOneWidget);
    expect(find.text('Not now'), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });

  testWidgets('Not now returns false', (tester) async {
    bool? result;
    await _showDisclosure(tester, (value) => result = value);

    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();

    expect(result, isFalse);
  });

  testWidgets('system back dismissal returns false', (tester) async {
    bool? result;
    await _showDisclosure(tester, (value) => result = value);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(result, isFalse);
  });
}
