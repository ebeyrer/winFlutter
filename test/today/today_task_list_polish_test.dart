import 'dart:ui' show SemanticsFlag;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:win_flutter/app/app.dart';
import 'package:win_flutter/app/env.dart';
import 'package:win_flutter/app/theme.dart';
import 'package:win_flutter/features/focus/restriction_permissions_provider.dart';
import 'package:win_flutter/features/today/today_controller.dart';
import 'package:win_flutter/features/today/today_models.dart';
import 'package:win_flutter/features/today/widgets/completion_check.dart';
import 'package:win_flutter/features/today/widgets/inline_task_add.dart';
import 'package:win_flutter/features/today/widgets/reflection_status_row.dart';
import 'package:win_flutter/features/today/widgets/task_list_progress.dart';
import 'package:win_flutter/platform/restriction_engine/restriction_engine.dart';
import 'package:win_flutter/utils/ymd_utils.dart';

String _ymd() => formatYmd(DateTime.now());

TodayTask _task(
  String id,
  String title,
  TodayTaskType type, {
  bool done = false,
}) =>
    TodayTask(
      id: id,
      title: title,
      type: type,
      date: _ymd(),
      completed: done,
      inProgress: false,
      createdAt: DateTime.fromMillisecondsSinceEpoch(id.hashCode.abs()),
    );

Future<ProviderContainer> _pumpApp(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390 * 2, 844 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);

  final day = TodayDayData(
    ymd: _ymd(),
    tasks: [
      _task('m1', 'Send the invoice', TodayTaskType.mustWin, done: true),
      _task('m2', 'Call the bank', TodayTaskType.mustWin),
      _task('n1', 'Tidy the desk', TodayTaskType.niceToDo),
    ],
    habits: const [],
    reflection: '',
    focusModeEnabled: false,
    focusTaskId: null,
    activeTimebox: null,
  );
  SharedPreferences.setMockInitialValues({
    'today_day_${_ymd()}': day.toJsonString(),
  });
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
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

List<TodayTask> _tasks(ProviderContainer c) =>
    c.read(todayControllerProvider(_ymd())).tasks;

Finder _scrollable() => find.byType(Scrollable).first;

Widget _host(Widget child, {bool reduceMotion = false}) => MaterialApp(
      theme: themeFor(AppThemeMode.slate, Brightness.light),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: reduceMotion,
          ),
          child: Scaffold(body: Center(child: child)),
        ),
      ),
    );

void main() {
  group('CompletionCheck', () {
    testWidgets('is a named checkbox with a 44pt target', (tester) async {
      final handle = tester.ensureSemantics();
      bool? changedTo;
      await tester.pumpWidget(
        _host(
          CompletionCheck(
            value: false,
            semanticLabel: 'Complete Pay rent',
            onChanged: (v) => changedTo = v,
          ),
        ),
      );
      expect(tester.getSize(find.byType(CompletionCheck)), const Size(44, 44));
      final node = tester.getSemantics(find.byType(CompletionCheck));
      expect(node.label, 'Complete Pay rent');
      expect(node.hasFlag(SemanticsFlag.hasCheckedState), isTrue);
      expect(node.hasFlag(SemanticsFlag.isChecked), isFalse);

      await tester.tap(find.byType(CompletionCheck));
      expect(changedTo, isTrue);
      handle.dispose();
    });

    testWidgets('animates on, and changes at once with reduce motion',
        (tester) async {
      Widget check(bool v, {bool reduce = false}) => _host(
            CompletionCheck(value: v, semanticLabel: 'x', onChanged: (_) {}),
            reduceMotion: reduce,
          );
      double progress() {
        final paint = tester.widget<CustomPaint>(
          find.descendant(
            of: find.byType(CompletionCheck),
            matching: find.byType(CustomPaint),
          ),
        );
        // ignore: avoid_dynamic_calls
        return (paint.painter as dynamic).progress as double;
      }

      await tester.pumpWidget(check(false));
      await tester.pumpWidget(check(true));
      // Mid-way through the fill: still animating.
      await tester.pump(CompletionCheck.fillDuration ~/ 2);
      expect(progress(), inExclusiveRange(0.0, 1.0));
      await tester.pumpAndSettle();

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(check(false, reduce: true));
      await tester.pumpAndSettle();
      await tester.pumpWidget(check(true, reduce: true));
      await tester.pump();
      expect(progress(), 1.0);
    });
  });

  group('TaskListProgress', () {
    testWidgets('reads "1 of 3", then "All done" for the Must-Wins',
        (tester) async {
      await tester.pumpWidget(
        _host(const TaskListProgress(done: 1, total: 3, emphasized: true)),
      );
      expect(find.text('1 of 3'), findsOneWidget);
      expect(find.bySemanticsLabel('1 of 3 done'), findsOneWidget);

      await tester.pumpWidget(
        _host(const TaskListProgress(done: 3, total: 3, emphasized: true)),
      );
      await tester.pumpAndSettle();
      expect(find.text('All done'), findsOneWidget);

      // A Nice-to-Do list keeps the count: it never "wins" the day.
      await tester.pumpWidget(_host(const TaskListProgress(done: 2, total: 2)));
      await tester.pumpAndSettle();
      expect(find.text('2 of 2'), findsOneWidget);
    });

    testWidgets('uses a bar past five tasks', (tester) async {
      await tester.pumpWidget(_host(const TaskListProgress(done: 3, total: 8)));
      await tester.pumpAndSettle();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
    });
  });

  testWidgets('ReflectionStatusRow shows Done only while editing',
      (tester) async {
    await tester.pumpWidget(
      _host(ReflectionStatusRow(status: ReflectionStatus.idle, onDone: () {})),
    );
    expect(find.text('Done'), findsNothing);
    await tester.pumpWidget(
      _host(
        ReflectionStatusRow(status: ReflectionStatus.editing, onDone: () {}),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Done'), findsOneWidget);
    await tester.pumpWidget(
      _host(ReflectionStatusRow(status: ReflectionStatus.saved, onDone: () {})),
    );
    await tester.pumpAndSettle();
    expect(find.text('Saved'), findsOneWidget);
  });

  testWidgets('the add row hides after the third Must-Win', (tester) async {
    final container = await _pumpApp(tester);
    final addRow = find.byType(InlineTaskAdd).first;
    await tester.scrollUntilVisible(addRow, 200, scrollable: _scrollable());
    await tester.tap(find.text('Add a Must-Win').first);
    await tester.pumpAndSettle();

    final field = find.descendant(of: addRow, matching: find.byType(TextField));
    await tester.enterText(field, 'Book flights');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(
      _tasks(container).where((t) => t.type == TodayTaskType.mustWin),
      hasLength(3),
    );
    expect(find.byType(InlineTaskAdd), findsNothing);
  });

  testWidgets('swipe right opens editing and a tap completes', (tester) async {
    final container = await _pumpApp(tester);
    await tester.scrollUntilVisible(
      find.text('Call the bank'),
      200,
      scrollable: _scrollable(),
    );
    await tester.drag(find.text('Call the bank'), const Offset(300, 0));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'Edit'), findsOneWidget);
    Navigator.pop(tester.element(find.widgetWithText(ListTile, 'Edit')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Call the bank'));
    await tester.pumpAndSettle();
    expect(
      _tasks(container).firstWhere((t) => t.id == 'm2').completed,
      isTrue,
    );
    // The row stays in the list.
    expect(find.text('Call the bank'), findsOneWidget);
  });

  testWidgets('swipe left deletes a task, and Undo brings it back',
      (tester) async {
    final container = await _pumpApp(tester);
    expect(find.text('Tidy the desk'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('Nice-to-Dos'),
      200,
      scrollable: _scrollable(),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nice-to-Dos'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Tidy the desk'),
      200,
      scrollable: _scrollable(),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.text('Tidy the desk'), const Offset(-400, 0));
    await tester.pumpAndSettle();
    expect(_tasks(container).any((t) => t.id == 'n1' && !t.isDeleted), isFalse);
    expect(find.text('Deleted “Tidy the desk”'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(_tasks(container).any((t) => t.id == 'n1' && !t.isDeleted), isTrue);
  });

  testWidgets('habits start collapsed and can be added and hidden',
      (tester) async {
    await _pumpApp(tester);
    final row = find.text('Habits');
    await tester.scrollUntilVisible(row, 200, scrollable: _scrollable());
    await tester.pumpAndSettle();
    expect(find.text('New habit'), findsNothing);
    await tester.tap(row);
    await tester.pumpAndSettle();
    final field = find.widgetWithText(TextField, 'New habit');
    await tester.ensureVisible(field);
    await tester.pumpAndSettle();
    await tester.enterText(field, 'Stretch');
    await tester.tap(find.byTooltip('Add habit'));
    await tester.pumpAndSettle();
    expect(find.text('Stretch'), findsOneWidget);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text('Stretch'), findsNothing);
  });
}
