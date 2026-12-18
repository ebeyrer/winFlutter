// This is a basic Flutter widget test.
//
// To perform an interaction with a widget in your test, use the WidgetTester
// utility in the flutter_test package. For example, you can send tap and scroll
// gestures. You can also use WidgetTester to find child widgets in the widget
// tree, read text, and verify that the values of widget properties are correct.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:win_flutter/app/app.dart';
import 'package:win_flutter/app/env.dart';
import 'package:win_flutter/app/theme.dart';

void main() {
  testWidgets('App boots (smoke test)', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          // In tests, default env has no Supabase config; demo mode avoids redirects to setup/auth.
          envProvider.overrideWithValue(
            Env(supabaseUrl: '', supabaseAnonKey: '', demoMode: true),
          ),
        ],
        child: const AppRoot(),
      ),
    );
    await tester.pumpAndSettle();

    // App defaults to the Today screen (demo mode avoids auth/setup redirects).
    // Today screen reliably includes the Quick add input. The input can be
    // below the first screen, so scroll to it.
    final section = find.text('Add task or command');
    await tester.scrollUntilVisible(
      section,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(section);
    await tester.pumpAndSettle();
    final quickAdd = find.bySemanticsLabel('What’s the task?');
    await tester.scrollUntilVisible(
      quickAdd,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(quickAdd, findsWidgets);
  });
}
