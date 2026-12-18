import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/app/theme.dart';
import 'package:win_flutter/features/setup/setup_screen.dart';

void main() {
  testWidgets('a debug build with no backend shows both ways to run',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: const MaterialApp(home: SetupScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Choose how to run'), findsOneWidget);
    expect(find.text('Try the demo'), findsOneWidget);
    expect(find.text(kDemoRunCommand), findsOneWidget);
    expect(find.text('Connect Supabase'), findsOneWidget);
    // The developer steps never use the old Markdown-in-a-banner text.
    expect(find.textContaining('`'), findsNothing);
  });
}
