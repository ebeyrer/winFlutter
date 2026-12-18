import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:win_flutter/app/app.dart';
import 'package:win_flutter/app/env.dart';
import 'package:win_flutter/app/router.dart';
import 'package:win_flutter/app/theme.dart';

import '../open_today_more.dart';

Future<ProviderContainer> _pumpApp(WidgetTester tester) async {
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
  return container;
}

String _location(ProviderContainer container) => container
    .read(routerProvider)
    .routerDelegate
    .currentConfiguration
    .uri
    .toString();

Future<void> _fillAndCreate(WidgetTester tester) async {
  await tester.enterText(
    find.widgetWithText(TextField, 'Tracker name'),
    'Water',
  );
  await tester.enterText(find.widgetWithText(TextField, 'Symbol'), 'W');
  await tester.enterText(
    find.widgetWithText(TextField, 'Description'),
    'Glass',
  );
  await tester.tap(find.text('Create'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a tracker created from Today returns the user to Today',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final container = await _pumpApp(tester);

    await openTodayMore(tester);
    final section = find.text('Trackers');
    await tester.scrollUntilVisible(
      section,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(section);
    await tester.pumpAndSettle();
    final add = find.text('Add a tracker');
    await tester.scrollUntilVisible(
      add,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(add);
    await tester.pumpAndSettle();

    expect(find.text('New tracker'), findsOneWidget);

    await _fillAndCreate(tester);

    expect(_location(container), '/today');
    expect(find.text('New tracker'), findsNothing);
    expect(find.text('Tracker created'), findsOneWidget);
  });

  testWidgets('a tracker created from the list returns to the list',
      (tester) async {
    final container = await _pumpApp(tester);
    container.read(routerProvider).go('/settings/trackers');
    await tester.pumpAndSettle();

    await tester.tap(find.text('Create tracker'));
    await tester.pumpAndSettle();
    expect(find.text('New tracker'), findsOneWidget);

    await _fillAndCreate(tester);

    expect(_location(container), '/settings/trackers');
    expect(find.text('Water'), findsOneWidget);
    expect(find.text('Tracker created'), findsOneWidget);

    // Wait for the snackbar to close. It covers the Save button.
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();

    // Edit still works and keeps the user on the form.
    await tester.tap(find.text('Water'));
    await tester.pumpAndSettle();
    expect(find.text('Edit tracker'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Tracker name'),
      'Water 2',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Edit tracker'), findsOneWidget);

    GoRouter.of(tester.element(find.text('Edit tracker'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Water 2'), findsOneWidget);
  });
}
