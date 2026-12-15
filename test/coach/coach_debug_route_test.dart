import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:win_flutter/app/app.dart';
import 'package:win_flutter/app/env.dart';
import 'package:win_flutter/app/router.dart';
import 'package:win_flutter/app/theme.dart';
import 'package:win_flutter/coach/debug/coach_debug_page.dart';

void main() {
  testWidgets('/dev/coach opens the coach debug page on the asked persona',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        // Demo mode skips the auth and setup redirects.
        envProvider.overrideWithValue(
          Env(supabaseUrl: '', supabaseAnonKey: '', demoMode: true),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const AppRoot()),
    );
    await tester.pumpAndSettle();

    container
        .read(routerProvider)
        .go('$coachDebugRoutePath?persona=over_planner');
    await tester.pumpAndSettle();

    expect(find.byType(CoachDebugPage), findsOneWidget);
    expect(find.text('Coach (heuristic)'), findsOneWidget);
    expect(find.text('Over-planner'), findsWidgets);
  });
}
