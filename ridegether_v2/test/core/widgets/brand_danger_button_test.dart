import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/core/widgets/brand_danger_button.dart';

void main() {
  testWidgets('renders its label and fires onPressed when tapped', (
    tester,
  ) async {
    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BrandDangerButton(
            label: 'Resolve',
            onPressed: () => tapped = true,
          ),
        ),
      ),
    );

    expect(find.text('Resolve'), findsOneWidget);
    await tester.tap(find.text('Resolve'));
    await tester.pump();
    expect(tapped, isTrue);
  });

  testWidgets('disables the tap handler when onPressed is null', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: BrandDangerButton(label: 'Resolve', onPressed: null),
        ),
      ),
    );

    final button = tester.widget<FilledButton>(find.byType(FilledButton));
    expect(button.onPressed, isNull);
  });

  testWidgets('renders a leading icon when provided', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BrandDangerButton(
            label: 'SOS',
            icon: Icons.sos,
            onPressed: () {},
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.sos), findsOneWidget);
  });
}
