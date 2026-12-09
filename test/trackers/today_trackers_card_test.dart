import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/app/env.dart';
import 'package:win_flutter/app/theme.dart';
import 'package:win_flutter/data/trackers/local_trackers_repository.dart';
import 'package:win_flutter/data/trackers/tracker_models.dart';
import 'package:win_flutter/features/settings/trackers/tracker_editor_screen.dart';
import 'package:win_flutter/features/today/widgets/today_trackers_card.dart';

const _ymd = '2026-12-08';

Future<void> _pump(WidgetTester tester, SharedPreferences prefs) async {
  final router = GoRouter(
    initialLocation: '/today',
    routes: [
      GoRoute(
        path: '/today',
        builder: (_, __) => const Scaffold(body: TodayTrackersCard(ymd: _ymd)),
        routes: [
          GoRoute(
            path: 'trackers/new',
            builder: (_, __) => const TrackerEditorScreen(
              trackerId: null,
              returnTo: '/today',
            ),
          ),
        ],
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        envProvider.overrideWithValue(
          Env(supabaseUrl: '', supabaseAnonKey: '', demoMode: true),
        ),
      ],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('add a tracker opens the editor and returns to Today',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await _pump(tester, prefs);

    expect(find.text('No trackers yet'), findsOneWidget);
    await tester.tap(find.text('Add a tracker'));
    await tester.pumpAndSettle();
    expect(find.text('New tracker'), findsOneWidget);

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

    // Back on Today, with the new tracker and the snackbar.
    expect(find.text('New tracker'), findsNothing);
    expect(find.byType(TodayTrackersCard), findsOneWidget);
    expect(find.text('Water'), findsOneWidget);
    expect(find.text('Tracker created'), findsOneWidget);
  });

  testWidgets('tap adds one, long-press and minus remove one', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await LocalTrackersRepository(prefs).create(
      name: 'Water',
      items: const [
        TrackerItem(
          key: 'a',
          emoji: 'W',
          description: 'Glass',
          targetCadence: TargetCadence.daily,
          targetValue: 8,
        ),
      ],
    );
    await _pump(tester, prefs);

    expect(find.text('Water'), findsOneWidget);
    expect(find.text('0/8'), findsOneWidget);

    await tester.tap(find.text('Glass'));
    await tester.pumpAndSettle();
    expect(find.text('1/8'), findsOneWidget);

    await tester.tap(find.byTooltip('Add one'));
    await tester.pumpAndSettle();
    expect(find.text('2/8'), findsOneWidget);

    await tester.longPress(find.text('Glass'));
    await tester.pumpAndSettle();
    expect(find.text('1/8'), findsOneWidget);

    await tester.tap(find.byTooltip('Remove one'));
    await tester.pumpAndSettle();
    expect(find.text('0/8'), findsOneWidget);

    expect(
      find.bySemanticsLabel('Glass'),
      findsOneWidget,
    );
  });
}
