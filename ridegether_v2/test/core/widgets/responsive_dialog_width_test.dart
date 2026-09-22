import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/core/theme/ride_gether_spacing.dart';
import 'package:ridegether_v2/core/widgets/responsive_dialog_width.dart';

void main() {
  testWidgets('caps child width at the tablet dialog max width', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ResponsiveDialogWidth(
            child: Container(
              key: const Key('child'),
              width: double.infinity,
              color: Colors.black,
            ),
          ),
        ),
      ),
    );

    final size = tester.getSize(find.byKey(const Key('child')));
    expect(size.width, RideGetherSpacing.dialogMaxWidthTablet);
  });

  testWidgets('renders its child', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ResponsiveDialogWidth(child: Text('hello')),
        ),
      ),
    );

    expect(find.text('hello'), findsOneWidget);
  });
}
