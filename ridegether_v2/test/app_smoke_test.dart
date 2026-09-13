import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/app.dart';

void main() {
  testWidgets('renders RideGether home shell', (tester) async {
    await tester.pumpWidget(const RideGetherApp());
    expect(find.text('RideGether'), findsOneWidget);
  });
}
