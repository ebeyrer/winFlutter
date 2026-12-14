import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/features/today/controllers/today_tasks_controller.dart';
import 'package:win_flutter/features/today/today_models.dart';
import 'package:win_flutter/features/today/today_screen.dart';

TodayTask _t(String id) => TodayTask(
      id: id,
      title: id,
      type: TodayTaskType.mustWin,
      date: '2026-12-10',
      completed: false,
      inProgress: false,
      createdAt: DateTime(2026, 12, 10),
    );

Future<void> _pump(WidgetTester tester, ComebackDay day) {
  return tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: RolloverCard(
          day: day,
          today: DateTime(2026, 12, 14),
          loading: false,
          onPressed: () {},
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('yesterday: pick up where you left off', (tester) async {
    await _pump(
      tester,
      ComebackDay(ymd: '2026-12-13', daysAgo: 1, openTasks: [_t('a')]),
    );
    expect(find.text('Pick up where you left off?'), findsOneWidget);
    expect(find.text('You have 1 open task from yesterday.'), findsOneWidget);
    expect(find.text('Bring to today'), findsOneWidget);
  });

  testWidgets('after 2+ days away: a welcome back, no L', (tester) async {
    await _pump(
      tester,
      ComebackDay(
        ymd: '2026-12-10',
        daysAgo: 4,
        openTasks: [_t('a'), _t('b')],
      ),
    );
    expect(
      find.text('Welcome back. Here’s what’s still open.'),
      findsOneWidget,
    );
    expect(
      find.text(
        'You have 2 open tasks from Thursday. Bring them over, or start fresh.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('L'), findsNothing);
    expect(find.textContaining('lost'), findsNothing);
  });

  test('a week or more away names the date', () {
    final day = ComebackDay(
      ymd: '2026-12-02',
      daysAgo: 12,
      openTasks: [_t('a')],
    );
    expect(
      RolloverCard.body(day, DateTime(2026, 12, 14)),
      'You have 1 open task from Dec 2. Bring them over, or start fresh.',
    );
  });
}
