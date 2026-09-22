import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/core/widgets/brand_icon_chip.dart';

void main() {
  testWidgets('shows the outlined icon and fires onPressed when inactive', (
    tester,
  ) async {
    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BrandIconChip(
            icon: Icons.chat_bubble_outline,
            activeIcon: Icons.chat_bubble,
            semanticLabel: 'Message',
            onPressed: () => tapped = true,
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.chat_bubble_outline), findsOneWidget);
    expect(find.byIcon(Icons.chat_bubble), findsNothing);
    await tester.tap(find.byIcon(Icons.chat_bubble_outline));
    expect(tapped, isTrue);
  });

  testWidgets('swaps to the filled icon when active', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BrandIconChip(
            icon: Icons.chat_bubble_outline,
            activeIcon: Icons.chat_bubble,
            semanticLabel: 'Message',
            isActive: true,
            onPressed: () {},
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.chat_bubble), findsOneWidget);
    expect(find.byIcon(Icons.chat_bubble_outline), findsNothing);
  });

  testWidgets('exposes its semantic label for accessibility', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BrandIconChip(
            icon: Icons.chat_bubble_outline,
            activeIcon: Icons.chat_bubble,
            semanticLabel: 'Message',
            onPressed: () {},
          ),
        ),
      ),
    );

    expect(find.bySemanticsLabel('Message'), findsOneWidget);
  });
}
