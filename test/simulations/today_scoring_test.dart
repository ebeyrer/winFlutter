// Journey 4: Today and day scoring (persona "Jo", plans most days, skips
// Sundays). Uses the real scoring functions and the real Today screen.
//
// Server rules (settle_day_results, day_task_ledger.sql:166-280):
// - at 03:00 local the server settles only local_date - 1;
// - zero Must-Wins: no day_results row and no lost_day alert;
// - a settled day never changes.

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/features/score/day_score.dart';
import 'package:win_flutter/features/today/controllers/today_tasks_controller.dart';
import 'package:win_flutter/features/today/today_date_label.dart';
import 'package:win_flutter/features/today/today_models.dart';
import 'package:win_flutter/utils/ymd_utils.dart';

import '../support_demo_day.dart';
import '../ui_audit/audit_harness.dart';
import 'support/sim_app.dart';
import 'support/sim_fakes.dart';

final today = DateTime(2026, 12, 13);
DateTime d(int back) => shiftCalendarDays(today, -back);
DayResult r(int back, bool won) => DayResult(
      userId: 'jo',
      date: d(back),
      won: won,
      mustWinsTotal: 2,
      mustWinsDone: won ? 2 : 1,
    );

void main() {
  setUpAll(loadAuditFonts);

  test('J4.1 a day with zero Must-Wins is neither W nor L, and no friend '
      'alert, but it resets the streak', () {
    // WEIRD: Jo wins Mon-Fri, plans nothing on Saturday (a rest day), wins
    // Sunday. Saturday has no result on the server (no row, no lost_day
    // alert), so it is not a loss, yet the streak counts only Sunday.
    // "No plan" is treated like an L for the streak, but like nothing for
    // friends. A user who wants a long streak must invent a Must-Win for
    // a rest day; a user who wants to avoid an L can plan nothing.
    final settled = [
      for (final back in [2, 3, 4, 5, 6]) r(back, true),
      // back 1 (yesterday) had no Must-Wins: the server wrote no row.
    ];
    const noPlanYesterday = DayTally(total: 0, done: 0);
    expect(noPlanYesterday.pastState, DayState.noPlan);
    final streak = currentStreak(
      today: today,
      todayTally: const DayTally(total: 1, done: 1),
      settled: settled,
      yesterday: noPlanYesterday,
    );
    expect(streak, 1);
  });

  test('J4.2 a missed day: the streak goes to 0 and today restarts it', () {
    final settled = [r(1, false), r(2, true), r(3, true)];
    expect(
      currentStreak(
        today: today,
        todayTally: const DayTally(total: 2, done: 1),
        settled: settled,
      ),
      0,
    );
    expect(
      currentStreak(
        today: today,
        todayTally: const DayTally(total: 2, done: 2),
        settled: settled,
      ),
      1,
    );
  });

  test('J4.3 editing yesterday after the server settled it: the week strip '
      'keeps the L, Today for yesterday shows it done', () {
    // WEIRD: after 03:00 the server result is final. Jo completes the open
    // Must-Win of yesterday at 09:00 (the app allows it, see J4.4). The
    // week strip still shows yesterday as an L (the server wins), while
    // Today for yesterday says "2 of 2 done". Nothing tells Jo that the
    // day is closed.
    final week = lastSevenDays(
      today: today,
      todayTally: const DayTally(total: 1, done: 0),
      settled: [r(1, false)],
      yesterday: const DayTally(total: 2, done: 2),
    );
    expect(week[5].state, DayState.lost);
  });

  test('J4.4 the app lets Jo add and complete a Must-Win on a past day',
      () async {
    // WEIRD: no guard and no hint for a past date. Before the 03:00
    // settlement this changes the result (allowed grace). After it, the
    // change is silently ignored by the server. On a day that had zero
    // Must-Wins, the server settles local_date - 1 every hour until
    // midnight, so adding an open Must-Win to yesterday at noon makes a
    // loss and sends a lost_day push to every friend within the hour.
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final yesterday = d(1);
    final ymd = formatYmd(yesterday);
    final c = TodayTasksController(
      prefs: prefs,
      ymd: ymd,
      tasksRepository: null,
      taskDetailsRepository: null,
      linearIssueRepository: null,
      recordLinearSyncStatus: ({required DateTime at, String? error}) async {},
    );
    addTearDown(c.dispose);
    expect(await c.addTask(title: 'Late plan', type: TodayTaskType.mustWin),
        isTrue,);
    expect(await c.toggleTaskCompleted(c.state.tasks.single.id), isTrue);
  });

  testWidgets('J4.5 the Today screen for yesterday: no "day is over" note',
      (tester) async {
    useDevice(tester, iphoneProMax);
    final y = demoDay(shiftCalendarDays(DateTime.now(), -1), [
      ('Ship the report', TodayTaskType.mustWin, false),
      ('Call the bank', TodayTaskType.mustWin, true),
    ]);
    await tester.pumpWidget(await simApp(
      userId: 'jo',
      repo: SimServer().repoFor('jo'),
      prefs: {y.key: y.value},
    ),);
    await settle(tester);
    await tapAndSettle(tester, find.byTooltip('Previous day'));
    await shot(tester, 'j4-yesterday-open-mustwin');
    expect(find.text('Ship the report'), findsOneWidget);
    // Actual: the quick add and the check boxes work as on today. There is
    // no W/L for the day and no note that the result is (or will be) final.
    expect(find.textContaining('lost'), findsNothing);
    expect(find.textContaining('final'), findsNothing);
  });
}
