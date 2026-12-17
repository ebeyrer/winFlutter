import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:win_flutter/app/theme.dart';
import 'package:win_flutter/assistant/assistant_executor.dart';
import 'package:win_flutter/assistant/assistant_models.dart';
import 'package:win_flutter/features/today/today_controller.dart';
import 'package:win_flutter/features/today/today_models.dart';

const _ymd = '2026-03-02';

TodayDayData _day() => TodayDayData(
      ymd: _ymd,
      tasks: [
        TodayTask(
          id: 't1',
          title: 'Write report',
          type: TodayTaskType.mustWin,
          date: _ymd,
          completed: false,
          inProgress: false,
          createdAt: DateTime.fromMillisecondsSinceEpoch(1),
        ),
      ],
      habits: const [
        TodayHabit(id: 'h1', name: 'Read', completed: false, createdAtMs: 1),
      ],
      reflection: '',
      focusModeEnabled: false,
      focusTaskId: null,
      activeTimebox: null,
    );

/// A Today controller whose completion writes succeed or fail on demand.
class _FakeTodayController extends TodayController {
  _FakeTodayController({
    required super.ref,
    required super.prefs,
    required this.saveSucceeds,
  }) : super(ymd: _ymd, isSupabaseMode: false) {
    state = _day();
  }

  final bool saveSucceeds;

  @override
  Future<bool> setTaskCompleted(String taskId, bool completed) async =>
      saveSucceeds;

  @override
  Future<bool> setHabitCompleted({
    required String habitId,
    required bool completed,
  }) async =>
      saveSucceeds;
}

Future<AssistantExecutionResult> _run(
  WidgetTester tester,
  List<AssistantCommand> commands, {
  required bool saveSucceeds,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  late BuildContext context;
  late WidgetRef ref;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        todayControllerProvider.overrideWith(
          (ref, ymd) => _FakeTodayController(
            ref: ref,
            prefs: prefs,
            saveSucceeds: saveSucceeds,
          ),
        ),
      ],
      child: Consumer(
        builder: (c, r, _) {
          context = c;
          ref = r;
          return const SizedBox();
        },
      ),
    ),
  );
  return const AssistantExecutor().execute(
    context: context,
    ref: ref,
    baseDate: DateTime(2026, 3, 2),
    onSelectDate: (_) {},
    commands: commands,
    confirm: (_, __) async => true,
    alreadyPreviewed: true,
  );
}

void main() {
  const completeTask =
      TaskSetCompletedCommand(title: 'Write report', completed: true);
  const completeHabit = HabitSetCompletedCommand(name: 'Read', completed: true);

  testWidgets('a task completion that fails to save is not counted',
      (tester) async {
    final result =
        await _run(tester, const [completeTask], saveSucceeds: false);

    expect(result.executedCount, 0);
    expect(result.messages, isEmpty);
    expect(result.errors, ['Could not update task "Write report"']);
  });

  testWidgets('a habit completion that fails to save is not counted',
      (tester) async {
    final result =
        await _run(tester, const [completeHabit], saveSucceeds: false);

    expect(result.executedCount, 0);
    expect(result.messages, isEmpty);
    expect(result.errors, ['Could not update habit "Read"']);
  });

  testWidgets('saved completions are counted', (tester) async {
    final result = await _run(
      tester,
      const [completeTask, completeHabit],
      saveSucceeds: true,
    );

    expect(result.executedCount, 2);
    expect(result.messages, [
      'Completed: Write report',
      'Completed habit: Read',
    ]);
    expect(result.errors, isEmpty);
  });
}
