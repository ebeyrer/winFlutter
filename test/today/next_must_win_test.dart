import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:win_flutter/app/app.dart';
import 'package:win_flutter/app/env.dart';
import 'package:win_flutter/app/theme.dart';
import 'package:win_flutter/features/focus/focus_ticker_provider.dart';
import 'package:win_flutter/features/focus/restriction_permissions_provider.dart';
import 'package:win_flutter/features/today/today_controller.dart';
import 'package:win_flutter/features/today/today_models.dart';
import 'package:win_flutter/features/today/widgets/completion_check.dart';
import 'package:win_flutter/features/today/widgets/next_must_win.dart';
import 'package:win_flutter/platform/restriction_engine/restriction_engine.dart';

import '../open_today_more.dart';

String _todayYmd() {
  final now = DateTime.now();
  return '${now.year.toString().padLeft(4, '0')}-'
      '${now.month.toString().padLeft(2, '0')}-'
      '${now.day.toString().padLeft(2, '0')}';
}

TodayTask _task(String id, String title, {bool completed = false}) => TodayTask(
      id: id,
      title: title,
      type: TodayTaskType.mustWin,
      date: _todayYmd(),
      completed: completed,
      inProgress: false,
      createdAt: DateTime.fromMillisecondsSinceEpoch(1),
    );

/// Demo mode with three Must-Wins today; the first one is done.
Future<ProviderContainer> _pumpApp(WidgetTester tester, {int hour = 9}) async {
  tester.view.physicalSize = const Size(390 * 2, 844 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);

  final ymd = _todayYmd();
  final day = TodayDayData(
    ymd: ymd,
    tasks: [
      _task('t1', 'Send the invoice', completed: true),
      _task('t2', 'Call the bank'),
      _task('t3', 'Pay rent'),
    ],
    habits: const [],
    reflection: '',
    focusModeEnabled: false,
    focusTaskId: null,
    activeTimebox: null,
  );
  SharedPreferences.setMockInitialValues({
    'today_day_$ymd': day.toJsonString(),
  });
  final prefs = await SharedPreferences.getInstance();

  final container = ProviderContainer(
    overrides: [
      nowTickerProvider.overrideWith(
        (ref) => Stream.value(DateTime.now().copyWith(hour: hour)),
      ),
      sharedPreferencesProvider.overrideWithValue(prefs),
      envProvider.overrideWithValue(
        Env(supabaseUrl: '', supabaseAnonKey: '', demoMode: true),
      ),
      restrictionPermissionsProvider.overrideWith(
        (ref) async => const RestrictionPermissions(
          isSupported: true,
          isAuthorized: true,
          needsOnboarding: false,
          platformDetails: 'test',
        ),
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

Finder _scrollable() => find.byType(Scrollable).first;

/// Scrolls the row with [title] to the middle of the screen, clear of the
/// app bar and the bottom buttons.
Future<void> _centerRow(WidgetTester tester, String title) async {
  await Scrollable.ensureVisible(
    tester.element(find.text(title)),
    alignment: 0.5,
  );
  await tester.pumpAndSettle();
}

/// The list row (ListTile) that holds [title].
Finder _row(String title) =>
    find.ancestor(of: find.text(title), matching: find.byType(ListTile)).first;

void main() {
  for (final hour in [9, 20]) {
    testWidgets('Today feature map at hour $hour', (tester) async {
      await _pumpApp(tester, hour: hour);
      final action = hour == 9 ? 'Start Focus' : 'Review & finish';
      expect(find.text(action), findsOneWidget);
      final card = find
          .ancestor(
            of: find.byType(NextMustWinLabel),
            matching: find.byType(Card),
          )
          .first;
      expect(tester.widget<Card>(card).clipBehavior, Clip.antiAlias);
      final link = find.widgetWithText(TextButton, 'Add a reflection');
      await tester.scrollUntilVisible(link, 200, scrollable: _scrollable());
      await tester.pumpAndSettle();
      expect(tester.getCenter(link).dx, closeTo(195, 1));
      expect(
        find.ancestor(of: link, matching: find.byType(Card)),
        findsNothing,
      );
      expect(
        tester.getCenter(find.text('Nice-to-Dos')).dy,
        lessThan(tester.getCenter(find.text('Habits')).dy),
      );
      expect(
        tester.getCenter(find.text('Habits')).dy,
        lessThan(tester.getCenter(link).dy),
      );
      const tools = [
        'Next step',
        'Trackers',
        'All tasks',
        'Customize dashboard',
      ];
      for (final label in [...tools, 'Add task or command']) {
        expect(find.text(label), findsNothing);
      }
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(find.text('Save reflection'), findsOneWidget);
      await openTodayMore(tester);
      for (final label in tools) {
        expect(find.text(label), findsOneWidget);
      }
      if (hour == 20) expect(find.text('Start Focus'), findsOneWidget);
      await tester.tap(find.text('Assistant'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Voice command'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Must-Wins'), findsOneWidget);
    });
  }

  group('nextMustWinId', () {
    test('is the first task not done, in list order', () {
      expect(
        nextMustWinId([
          _task('a', 'A', completed: true),
          _task('b', 'B'),
          _task('c', 'C'),
        ]),
        'b',
      );
    });

    test('is null when all are done or there are none', () {
      expect(nextMustWinId([_task('a', 'A', completed: true)]), isNull);
      expect(nextMustWinId(const []), isNull);
    });
  });

  testWidgets(
      'Today lists Must-Wins with checkboxes and sets apart only the next one',
      (tester) async {
    final handle = tester.ensureSemantics();
    await _pumpApp(tester);
    await tester.scrollUntilVisible(
      find.text('Pay rent'),
      250,
      scrollable: _scrollable(),
    );

    // Each Must-Win is a row with its own checkbox.
    for (final title in ['Send the invoice', 'Call the bank', 'Pay rent']) {
      expect(
        find.descendant(
          of: _row(title),
          matching: find.byType(CompletionCheck),
        ),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Complete $title'), findsOneWidget);
    }

    // Only the first one not done is highlighted and labelled.
    expect(find.byType(NextMustWinLabel), findsOneWidget);
    expect(
      find.descendant(
        of: _row('Call the bank'),
        matching: find.byType(NextMustWinLabel),
      ),
      findsOneWidget,
    );
    final highlights = tester
        .widgetList<NextMustWinHighlight>(find.byType(NextMustWinHighlight))
        .where((h) => h.active);
    expect(highlights, hasLength(1));
    expect(find.bySemanticsLabel(RegExp('Next Must-Win')), findsOneWidget);
    handle.dispose();
  });

  testWidgets('checking the next Must-Win toggles it and moves the highlight',
      (tester) async {
    final container = await _pumpApp(tester);
    bool done(String id) => container
        .read(todayControllerProvider(_todayYmd()))
        .tasks
        .firstWhere((t) => t.id == id)
        .completed;

    await tester.scrollUntilVisible(
      find.text('Pay rent'),
      250,
      scrollable: _scrollable(),
    );
    await _centerRow(tester, 'Call the bank');
    await tester.tap(find.text('Call the bank'));
    await tester.pumpAndSettle();

    expect(done('t2'), isTrue);
    expect(
      find.descendant(
        of: _row('Pay rent'),
        matching: find.byType(NextMustWinLabel),
      ),
      findsOneWidget,
    );
    expect(find.byType(NextMustWinLabel), findsOneWidget);

    // Done with all of them: nothing is set apart.
    await _centerRow(tester, 'Pay rent');
    await tester.tap(find.text('Pay rent'));
    await tester.pumpAndSettle();
    expect(done('t3'), isTrue);
    expect(find.byType(NextMustWinLabel), findsNothing);
  });

  testWidgets('the highlight paints the accent background with no border',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: NextMustWinHighlight(
            active: true,
            child: ListTile(title: Text('Call the bank')),
          ),
        ),
      ),
    );
    final material = tester.widget<Material>(
      find
          .ancestor(of: find.byType(ListTile), matching: find.byType(Material))
          .first,
    );
    expect(material.color, AppTokens.light.accentSoft);
    expect(material.shape, isNull);
  });
}
