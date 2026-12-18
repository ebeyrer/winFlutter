import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:win_flutter/app/app.dart';
import 'package:win_flutter/app/env.dart';
import 'package:win_flutter/app/theme.dart';
import 'package:win_flutter/data/notes/local_notes_repository.dart';
import 'package:win_flutter/data/notes/note.dart';
import 'package:win_flutter/domain/focus/pomodoro_timer.dart';
import 'package:win_flutter/features/focus/focus_ticker_provider.dart';
import 'package:win_flutter/features/focus/pomodoro_timer_controller.dart';
import 'package:win_flutter/features/focus/ui/crew_exit_widgets.dart';
import 'package:win_flutter/features/focus/ui/widgets/pomodoro_timer_card.dart';
import 'package:win_flutter/features/notes/note_editor_screen.dart';
import 'package:win_flutter/features/onboarding/onboarding_store.dart';
import 'package:win_flutter/features/today/today_controller.dart';
import 'package:win_flutter/features/today/today_models.dart';
import 'package:win_flutter/features/today/today_screen.dart';

String _ymd(DateTime d) => '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

TodayTask _task(String id, String title, String ymd) => TodayTask(
      id: id,
      title: title,
      type: TodayTaskType.mustWin,
      date: ymd,
      completed: false,
      inProgress: false,
      createdAt: DateTime.fromMillisecondsSinceEpoch(1),
    );

/// Demo-mode app with one Must-Win on [day].
Future<(ProviderContainer, SharedPreferences)> _pumpToday(
  WidgetTester tester,
  DateTime day,
) async {
  tester.view.physicalSize = const Size(390 * 2, 844 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final ymd = _ymd(day);
  final data = TodayDayData(
    ymd: ymd,
    tasks: [_task('t1', 'Ship it', ymd)],
    habits: const [],
    reflection: '',
    focusModeEnabled: false,
    focusTaskId: null,
    activeTimebox: null,
  );
  SharedPreferences.setMockInitialValues(
    {'today_day_$ymd': data.toJsonString()},
  );
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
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
  return (container, prefs);
}

/// Sends the app to the background and back, one legal step at a time.
void _backgroundAndResume(WidgetTester tester) {
  for (final state in const [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

void main() {
  group('notes (chaos 1, 2)', () {
    test('note ids use web-safe random parts', () async {
      SharedPreferences.setMockInitialValues({});
      final repo = LocalNotesRepository(await SharedPreferences.getInstance());
      final note = await repo.create(
        Note(
          id: '',
          userId: '',
          title: 'Hello',
          content: '',
          type: NoteType.note,
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
        ),
      );
      final m = RegExp(r'^local-\d+-(\d+)-(\d+)$').firstMatch(note.id);
      expect(m, isNotNull, reason: note.id);
      // On web `1 << 32` is 0 and nextInt(0) threw. Each part is < 2^30.
      expect(int.parse(m!.group(1)!), lessThan(1 << 30));
      expect(int.parse(m.group(2)!), lessThan(1 << 30));
    });

    test('a line prefix at caret 0 does not throw', () {
      const empty = TextEditingValue(
        text: '',
        selection: TextSelection.collapsed(offset: 0),
      );
      final out = insertNoteLinePrefix(empty, '- [ ] ');
      expect(out.text, '- [ ] ');
      expect(out.selection.baseOffset, 6);

      const atStart = TextEditingValue(
        text: 'milk\neggs',
        selection: TextSelection.collapsed(offset: 0),
      );
      expect(insertNoteLinePrefix(atStart, '# ').text, '# milk\neggs');
    });

    test('a line prefix goes to the start of the caret line', () {
      const v = TextEditingValue(
        text: 'milk\neggs',
        selection: TextSelection.collapsed(offset: 7),
      );
      expect(insertNoteLinePrefix(v, '## ').text, 'milk\n## eggs');
    });

    test('no selection, or one past the end, works', () {
      const none = TextEditingValue(text: 'abc');
      expect(insertNoteLinePrefix(none, '# ').text, '# abc');
      const past = TextEditingValue(
        text: 'abc',
        selection: TextSelection.collapsed(offset: 99),
      );
      expect(wrapNoteSelection(past, '**', '**').text, 'abc****');
    });
  });

  group('day won (chaos 3)', () {
    testWidgets('a quick double tap does not celebrate; a real win does',
        (tester) async {
      final today = DateTime.now();
      final (container, prefs) = await _pumpToday(tester, today);
      final controller =
          container.read(todayControllerProvider(_ymd(today)).notifier);

      // Win, then un-win at once (a double tap on the only Must-Win).
      await controller.toggleTaskCompleted('t1');
      await tester.pump();
      await controller.toggleTaskCompleted('t1');
      await tester.pump(TodayScreen.celebrationSettle * 2);
      await tester.pumpAndSettle();
      expect(find.textContaining('won.'), findsNothing);
      expect(
        prefs.getKeys().where((k) => k.startsWith('score.celebrated.')),
        isEmpty,
      );

      // A win that holds still celebrates. The first pump lets the score
      // update; the haptic before the dialog answers on a real platform
      // channel, so real time passes too.
      await controller.toggleTaskCompleted('t1');
      await tester.pump();
      await tester.pump(TodayScreen.celebrationSettle * 2);
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('won.'), findsOneWidget);
    });
  });

  group('midnight (chaos 4)', () {
    tearDown(() => TodayScreen.clock = DateTime.now);

    testWidgets('a resume after midnight moves Today to the new day',
        (tester) async {
      var now = DateTime(2026, 12, 14, 23, 59, 30);
      TodayScreen.clock = () => now;
      await _pumpToday(tester, DateTime(2026, 12, 14));
      expect(find.textContaining('· Day 348'), findsOneWidget);

      now = DateTime(2026, 12, 15, 7);
      _backgroundAndResume(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('· Day 349'), findsOneWidget);
      expect(find.text('Go to today'), findsNothing);
    });

    testWidgets('a past day the user picked stays put', (tester) async {
      var now = DateTime(2026, 12, 14, 23, 59, 30);
      TodayScreen.clock = () => now;
      await _pumpToday(tester, DateTime(2026, 12, 14));
      await tester.tap(find.byTooltip('Change date'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Previous day'));
      await tester.pumpAndSettle();
      expect(find.textContaining('· Day 347'), findsOneWidget);

      now = DateTime(2026, 12, 15, 7);
      _backgroundAndResume(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('· Day 347'), findsOneWidget);
    });
  });

  group('Pomodoro (chaos 5)', () {
    testWidgets('a double tap on Start focus keeps the timer running',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          nowTickerProvider.overrideWith((ref) => Stream.value(DateTime.now())),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: PomodoroTimerCard()),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('Start focus'));
      await tester.pump();
      await tester.tap(find.text('Pause'));
      await tester.pump();
      expect(
        container.read(pomodoroTimerControllerProvider).status,
        PomodoroStatus.running,
      );
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('crew', () {
    test('onboarding resumes at the saved step; finishing clears it', () async {
      SharedPreferences.setMockInitialValues({});
      final store = OnboardingStore(await SharedPreferences.getInstance());
      expect(store.savedStep('u1'), 0);
      await store.saveStep('u1', 2);
      expect(store.savedStep('u1'), 2);
      expect(store.savedStep('u2'), 0);
      await store.markCompleted('u1');
      expect(store.savedStep('u1'), 0);
      expect(store.isCompleted('u1'), isTrue);
    });

    test('minutes left round down, like the push', () {
      final now = DateTime(2026);
      expect(
        minutesLeftUntil(now.add(const Duration(seconds: 12 * 60 + 59)), now),
        12,
      );
      expect(minutesLeftUntil(now.add(const Duration(seconds: 59)), now), 0);
      expect(
        minutesLeftUntil(now.subtract(const Duration(seconds: 1)), now),
        0,
      );
    });
  });
}
