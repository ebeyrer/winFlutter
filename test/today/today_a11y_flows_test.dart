import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:win_flutter/app/app.dart';
import 'package:win_flutter/app/env.dart';
import 'package:win_flutter/app/router.dart';
import 'package:win_flutter/app/theme.dart';
import 'package:win_flutter/domain/focus/pomodoro_timer.dart';
import 'package:win_flutter/features/focus/focus_ticker_provider.dart';
import 'package:win_flutter/features/focus/pomodoro_timer_controller.dart';
import 'package:win_flutter/features/focus/restriction_permissions_provider.dart';
import 'package:win_flutter/features/focus/ui/widgets/pomodoro_timer_card.dart';
import 'package:win_flutter/features/today/today_controller.dart';
import 'package:win_flutter/features/today/today_models.dart';
import 'package:win_flutter/platform/restriction_engine/restriction_engine.dart';

import '../open_today_more.dart';

String _todayYmd() {
  final now = DateTime.now();
  return '${now.year.toString().padLeft(4, '0')}-'
      '${now.month.toString().padLeft(2, '0')}-'
      '${now.day.toString().padLeft(2, '0')}';
}

const _title = 'Send the invoice';

/// Demo mode with one Must-Win today. Returns the container to drive the
/// router.
Future<ProviderContainer> _pumpApp(
  WidgetTester tester, {
  bool focusMode = false,
  bool restrictionsSupported = true,
}) async {
  tester.view.physicalSize = const Size(390 * 2, 844 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);

  final ymd = _todayYmd();
  final day = TodayDayData(
    ymd: ymd,
    tasks: [
      TodayTask(
        id: 't1',
        title: _title,
        type: TodayTaskType.mustWin,
        date: ymd,
        completed: false,
        inProgress: false,
        createdAt: DateTime.fromMillisecondsSinceEpoch(1),
      ),
    ],
    habits: const [],
    reflection: '',
    focusModeEnabled: focusMode,
    focusTaskId: focusMode ? 't1' : null,
    activeTimebox: null,
  );
  SharedPreferences.setMockInitialValues({
    'today_day_$ymd': day.toJsonString(),
  });
  final prefs = await SharedPreferences.getInstance();

  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      envProvider.overrideWithValue(
        Env(supabaseUrl: '', supabaseAnonKey: '', demoMode: true),
      ),
      restrictionPermissionsProvider.overrideWith(
        (ref) async => RestrictionPermissions(
          isSupported: restrictionsSupported,
          isAuthorized: restrictionsSupported,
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

void main() {
  testWidgets('each task row has its own names for screen readers',
      (tester) async {
    final handle = tester.ensureSemantics();
    await _pumpApp(tester);
    await tester.scrollUntilVisible(
      find.text(_title),
      250,
      scrollable: _scrollable(),
    );

    expect(find.bySemanticsLabel('Complete $_title'), findsOneWidget);
    // One trailing action per row: the note lives in the More menu.
    expect(find.byTooltip('Add note to $_title'), findsNothing);
    expect(find.byTooltip('More for $_title'), findsNothing);
    // The section title is a heading of its own.
    final header = tester.getSemantics(find.text('Must-Wins'));
    expect(header.flagsCollection.isHeader, isTrue);
    expect(header.label, 'Must-Wins');
    handle.dispose();
  });

  testWidgets('the voice button is one labelled button', (tester) async {
    final handle = tester.ensureSemantics();
    await _pumpApp(tester);
    await expand(tester, 'Add a Must-Win');
    await tester.tap(find.byTooltip('Assistant and voice'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Voice command'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('Quick add keeps the field focused and announces the add',
      (tester) async {
    final announcements = <String>[];
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(
      SystemChannels.accessibility,
      (message) async {
        final map = message as Map;
        if (map['type'] == 'announce') {
          announcements.add((map['data'] as Map)['message'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<dynamic>(
        SystemChannels.accessibility,
        null,
      ),
    );

    final container = await _pumpApp(tester);
    List<String> titles() => container
        .read(todayControllerProvider(_todayYmd()))
        .tasks
        .map((t) => t.title)
        .toList();
    await expand(tester, 'Add a Must-Win');
    await tester.tap(find.byTooltip('Assistant and voice'));
    await tester.pumpAndSettle();
    final field = find.widgetWithText(TextField, 'What’s the task?');
    await tester.scrollUntilVisible(field, 250, scrollable: _scrollable());
    await Scrollable.ensureVisible(tester.element(field), alignment: 0.4);
    await tester.pumpAndSettle();

    await tester.tap(field);
    await tester.enterText(field, 'Call the bank');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    // Cleared at once, still enabled and focused: the next task can be
    // typed without a tap.
    final textField = tester.widget<TextField>(field);
    expect(textField.controller!.text, isEmpty);
    expect(textField.enabled ?? true, isTrue);
    expect(textField.focusNode!.hasFocus, isTrue);

    await tester.pumpAndSettle();
    expect(titles(), contains('Call the bank'));
    expect(find.byKey(const Key('quick_add_status')), findsOneWidget);
    expect(announcements, contains('Added to Must-Wins'));
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);

    // A second task goes in the same way.
    await tester.enterText(field, 'Pay rent');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(titles(), contains('Pay rent'));

    await tester.pump(const Duration(seconds: 4));
    expect(find.byKey(const Key('quick_add_status')), findsNothing);
  });

  testWidgets('a link to a missing task shows "not found" with a way back',
      (tester) async {
    final container = await _pumpApp(tester);
    unawaited(
      container
          .read(routerProvider)
          .push('/today/task/does-not-exist?ymd=${_todayYmd()}'),
    );
    await tester.pumpAndSettle();

    expect(find.text('This task isn’t here'), findsOneWidget);
    expect(find.byTooltip('Save'), findsNothing);

    await tester.tap(find.text('Back to Today'));
    await tester.pumpAndSettle();
    expect(find.text('This task isn’t here'), findsNothing);
    expect(find.text(_title), findsWidgets);
  });

  testWidgets('demo: every Crew link explains, with a way out', (tester) async {
    final container = await _pumpApp(tester);
    for (final link in ['/social/friends', '/add/someone', '/crew/exit/x']) {
      container.read(routerProvider).go(link);
      await tester.pumpAndSettle();
      expect(
        find.text('Crew isn’t part of the demo'),
        findsOneWidget,
        reason: link,
      );
      expect(find.text('What’s your username?'), findsNothing, reason: link);
    }
    await tester.tap(find.text('Go to Today'));
    await tester.pumpAndSettle();
    expect(find.text('Crew isn’t part of the demo'), findsNothing);
  });

  testWidgets('with no app blocking, 25 min starts the timer for the task',
      (tester) async {
    final container =
        await _pumpApp(tester, focusMode: true, restrictionsSupported: false);

    await openTodayMore(tester);
    await tester.scrollUntilVisible(
      find.widgetWithText(FilledButton, '25'),
      250,
      scrollable: _scrollable(),
    );
    expect(find.text('Start a focus timer (minutes)'), findsOneWidget);

    // The voice button can sit over the row at the screen edge; call the
    // button as a tap would.
    tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, '25'))
        .onPressed!();
    await tester.pumpAndSettle();

    final timer = container.read(pomodoroTimerControllerProvider);
    expect(timer.status, PomodoroStatus.running);
    expect(timer.focusMinutes, 25);
    expect(timer.taskTitle, _title);
    expect(find.text('Working on: $_title'), findsOneWidget);
    expect(find.textContaining('Focus timer started (25 min)'), findsOneWidget);

    // Let the snackbar and the ticker end before the test does.
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('the idle Pomodoro card shows 25:00 and a short bar label',
      (tester) async {
    final handle = tester.ensureSemantics();
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          nowTickerProvider.overrideWith((ref) => Stream.value(DateTime.now())),
        ],
        child: const MaterialApp(
          home:
              Scaffold(body: SingleChildScrollView(child: PomodoroTimerCard())),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Focus • 25:00'), findsOneWidget);
    expect(find.bySemanticsLabel('Timer'), findsOneWidget);
    handle.dispose();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  test('an idle timer shows the picked length, not 0:00', () {
    final idle = PomodoroTimerState.defaults().copyWith(focusMinutes: 45);
    expect(
      idle.displayRemainingAt(DateTime.now()),
      const Duration(minutes: 45),
    );
    final breakIdle = idle.copyWith(phase: PomodoroPhase.break_);
    expect(
      breakIdle.displayRemainingAt(DateTime.now()),
      const Duration(minutes: 5),
    );
  });

  test('the task title survives a save and load', () {
    final s = PomodoroTimerState.defaults().copyWith(taskTitle: 'Write');
    final back = PomodoroTimerState.fromJsonString(
      PomodoroTimerState.toJsonString(s),
    )!;
    expect(back.taskTitle, 'Write');
    expect(back.copyWith(taskTitle: null).taskTitle, isNull);
    expect(back.copyWith(focusMinutes: 15).taskTitle, 'Write');
  });
}

Future<void> expand(WidgetTester tester, String title) async {
  final tile = find.text(title);
  await tester.scrollUntilVisible(tile, 200, scrollable: _scrollable());
  await tester.pumpAndSettle();
  await tester.tap(tile);
  await tester.pumpAndSettle();
}
