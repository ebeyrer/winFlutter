import 'package:flutter_test/flutter_test.dart';

Future<void> openTodayMore(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Settings and more'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('More'));
  await tester.pumpAndSettle();
}
