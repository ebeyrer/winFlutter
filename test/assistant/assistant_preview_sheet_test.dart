import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:win_flutter/assistant/assistant_models.dart';
import 'package:win_flutter/features/today/today_models.dart';
import 'package:win_flutter/ui/components/assistant_preview_sheet.dart';

TodayTask _task(String id, String title) => TodayTask(
      id: id,
      title: title,
      type: TodayTaskType.mustWin,
      date: '2026-01-05',
      completed: false,
      inProgress: false,
      createdAt: DateTime.fromMillisecondsSinceEpoch(0),
    );

Future<void> _pump(WidgetTester tester, Widget sheet) {
  return tester.pumpWidget(MaterialApp(home: Scaffold(body: sheet)));
}

void main() {
  testWidgets('shows the transcript and the matched title of a part match',
      (tester) async {
    await _pump(
      tester,
      AssistantPreviewSheet(
        baseDate: DateTime(2026, 1, 5),
        say: 'Got it.',
        transcript: 'complete task call',
        commands: const [
          TaskSetCompletedCommand(title: 'call', completed: true),
        ],
        tasksForYmd: (_) => [_task('1', 'Call the bank')],
        habitsForYmd: (_) => const [],
      ),
    );

    expect(find.text('“complete task call”'), findsOneWidget);
    expect(find.text('Complete: Call the bank'), findsOneWidget);
    expect(find.textContaining('Closest match for “call”'), findsOneWidget);
  });

  testWidgets('shows an error row when no task matches', (tester) async {
    await _pump(
      tester,
      AssistantPreviewSheet(
        baseDate: DateTime(2026, 1, 5),
        say: '',
        commands: const [TaskDeleteCommand(title: 'gym')],
        tasksForYmd: (_) => [_task('1', 'Call the bank')],
      ),
    );

    expect(find.text('Delete task: no match'), findsOneWidget);
  });

  testWidgets('shows the reflection text', (tester) async {
    await _pump(
      tester,
      AssistantPreviewSheet(
        baseDate: DateTime(2026, 1, 5),
        say: 'Noted.',
        commands: const [ReflectionAppendCommand(text: 'demo went well')],
      ),
    );

    expect(find.text('“demo went well”'), findsOneWidget);
  });
}
