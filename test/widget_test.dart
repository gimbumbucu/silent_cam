import 'package:flutter_test/flutter_test.dart';

import 'package:silent_cam/main.dart';

void main() {
  testWidgets('SilentCamApp renders without crashing', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const SilentCamApp());
    expect(find.byType(SilentCamApp), findsOneWidget);
  });
}
