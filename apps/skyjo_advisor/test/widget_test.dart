import 'package:flutter_test/flutter_test.dart';
import 'package:skyjo_advisor/main.dart';

void main() {
  testWidgets('app boots and reads the deck size from skyjo_engine', (
    tester,
  ) async {
    await tester.pumpWidget(const SkyjoAdvisorApp());

    expect(find.text('Skyjo Advisor'), findsOneWidget);
    expect(find.text('Engine loaded: 150-card reference deck'), findsOneWidget);
  });
}
