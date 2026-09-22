import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/core/widgets/brand_gradient_button.dart';

void main() {
  testWidgets('renders its label and fires onPressed when tapped', (
    tester,
  ) async {
    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BrandGradientButton(
            label: 'Create Ride',
            onPressed: () => tapped = true,
          ),
        ),
      ),
    );

    expect(find.text('Create Ride'), findsOneWidget);
    await tester.tap(find.text('Create Ride'));
    await tester.pump();
    expect(tapped, isTrue);
  });

  testWidgets('disables the tap handler when onPressed is null', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: BrandGradientButton(label: 'Create Ride', onPressed: null),
        ),
      ),
    );

    final inkWell = tester.widget<InkWell>(find.byType(InkWell));
    expect(inkWell.onTap, isNull);
  });

  testWidgets('renders a leading icon when provided', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BrandGradientButton(
            label: 'Send',
            icon: Icons.send,
            onPressed: () {},
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.send), findsOneWidget);
  });
}
