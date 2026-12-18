import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/app/env.dart';
import 'package:win_flutter/app/theme.dart' show sharedPreferencesProvider;
import 'package:win_flutter/features/rollups/progress_providers.dart';
import 'package:win_flutter/features/today/today_models.dart';
import 'package:win_flutter/utils/ymd_utils.dart';
import 'package:win_flutter/features/score/day_score.dart';
import 'package:win_flutter/features/score/day_won_celebration.dart';
import 'package:win_flutter/features/score/score_card.dart';
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/features/score/score_providers.dart';
import 'package:win_flutter/features/score/share_results_tile.dart';
import 'package:win_flutter/features/score/timezone_sync.dart';
import 'package:win_flutter/features/social/ui/alert_detail_screen.dart';

import '../social/fake_social_repository.dart';
import '../support_demo_day.dart';

ScoreSummary _summary(
  DayTally tally,
  int streak, {
  bool hasEverWon = true,
}) {
  final today = DateTime(2026, 12, 8);
  return ScoreSummary(
    today: today,
    tally: tally,
    streak: streak,
    hasEverWon: hasEverWon,
    week: lastSevenDays(today: today, todayTally: tally, settled: const []),
  );
}

Future<void> _pump(WidgetTester tester, ScoreSummary s) {
  return tester.pumpWidget(
    MaterialApp(home: Scaffold(body: ScoreCardView(summary: s))),
  );
}

void main() {
  group('ScoreCardView', () {
    testWidgets('open day shows the count and the streak', (tester) async {
      await _pump(tester, _summary(const DayTally(total: 3, done: 1), 4));
      expect(find.text('1 of 3 Must-Wins done.'), findsOneWidget);
      expect(find.text('Finish all of them to win the day.'), findsOneWidget);
      expect(find.text('4'), findsOneWidget);
      expect(find.bySemanticsLabel('4 day streak'), findsOneWidget);
      expect(find.bySemanticsLabel('Today: open'), findsOneWidget);
    });

    testWidgets('won day says W', (tester) async {
      await _pump(tester, _summary(const DayTally(total: 1, done: 1), 1));
      expect(find.text('Today is a W.'), findsOneWidget);
      expect(find.bySemanticsLabel('1 day streak'), findsOneWidget);
      expect(find.bySemanticsLabel('Today: win'), findsOneWidget);
    });

    testWidgets('a streak of 0 reads neutrally', (tester) async {
      await _pump(tester, _summary(const DayTally(total: 1, done: 0), 0));
      expect(find.text(kNoStreakText), findsOneWidget);
      expect(find.text('0'), findsNothing);
      expect(find.textContaining('lost'), findsNothing);
    });

    testWidgets('a new user sees a first goal, not a 0 day streak',
        (tester) async {
      await _pump(
        tester,
        _summary(const DayTally(total: 1, done: 0), 0, hasEverWon: false),
      );
      expect(find.text(kFirstStreakText), findsOneWidget);
      expect(find.text('Win today to start your streak'), findsOneWidget);
      expect(find.text(kNoStreakText), findsNothing);
      expect(find.text('0'), findsNothing);
      expect(find.text('day streak'), findsNothing);
    });

    testWidgets('no plan asks for a Must-Win', (tester) async {
      await _pump(tester, _summary(const DayTally(total: 0, done: 0), 0));
      expect(find.text('No Must-Wins yet.'), findsOneWidget);
      expect(find.text('Add one to play today.'), findsOneWidget);
    });
  });

  testWidgets('a past day with no plan is neutral, not an L', (tester) async {
    final today = DateTime(2026, 12, 8);
    const tally = DayTally(total: 1, done: 0);
    await _pump(
      tester,
      ScoreSummary(
        today: today,
        tally: tally,
        streak: 1,
        week: lastSevenDays(
          today: today,
          todayTally: tally,
          settled: [
            DayResult(
              userId: 'me',
              date: DateTime(2026, 12, 3),
              won: true,
              mustWinsTotal: 1,
              mustWinsDone: 1,
            ),
          ],
          yesterday: const DayTally(total: 0, done: 0),
        ),
      ),
    );
    // 'W' is also the Wednesday letter, so count the spoken states.
    expect(find.text('L'), findsNothing);
    expect(find.bySemanticsLabel(RegExp(r': loss$')), findsNothing);
    expect(find.bySemanticsLabel(RegExp(r': win$')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r': no Must-Wins$')), findsNWidgets(5));
  });

  group('ShareResultsTile', () {
    Future<FakeSocialRepository> pumpTile(WidgetTester tester) async {
      final repo = FakeSocialRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            socialUserIdProvider.overrideWithValue('me'),
            socialRepositoryProvider.overrideWithValue(repo),
          ],
          child: const MaterialApp(
            home: Scaffold(body: ShareResultsTile()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return repo;
    }

    testWidgets('is off by default and opts in on tap', (tester) async {
      final repo = await pumpTile(tester);
      expect(find.text(kShareDayResultsLabel), findsOneWidget);
      final tile = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
      expect(tile.value, isFalse);

      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      expect(repo.share, isTrue);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue,
      );
    });
  });

  test('share text has the day and the streak', () {
    expect(
      dayWonShareText(date: DateTime(2026, 12, 8), streak: 5),
      'I won day 342 of 365. 5-day streak. #WinTheYear '
          'Join me: https://testflight.apple.com/join/Y57zJb4q',
    );
    expect(
      dayWonShareText(date: DateTime(2026, 12, 8), streak: 1),
      'I won day 342 of 365. #WinTheYear '
          'Join me: https://testflight.apple.com/join/Y57zJb4q',
    );
  });

  test('lost-day alert header', () {
    const owner = Profile(
      userId: 'u1',
      username: 'sam',
      displayName: 'Sam',
      discoverableByEmail: true,
    );
    QuitAlert alert(int total, int done) => QuitAlert(
          id: 'a1',
          sessionId: null,
          owner: owner,
          kind: AlertKind.lostDay,
          minutesLeft: null,
          minutesIn: null,
          taskTitle: null,
          createdAt: DateTime(2026, 12, 8),
          day: DateTime(2026, 12, 7),
          mustWinsTotal: total,
          mustWinsDone: done,
        );
    expect(alertHeaderText(alert(3, 1)), 'Sam lost the day: 1 of 3 Must-Wins done.');
    expect(alertHeaderText(alert(1, 0)), 'Sam lost the day: 0 of 1 Must-Win done.');
  });

  test('QuitAlert parses a lost-day row', () {
    const owner = Profile(
      userId: 'u1',
      username: 'sam',
      displayName: null,
      discoverableByEmail: true,
    );
    final a = QuitAlert.fromJson({
      'id': 'a1',
      'session_id': null,
      'owner_id': 'u1',
      'kind': 'lost_day',
      'minutes_left': null,
      'minutes_in': null,
      'task_title': null,
      'created_at': '2026-12-08T03:05:00Z',
      'day': '2026-12-07',
      'must_wins_total': 2,
      'must_wins_done': 1,
      'photo_path': null,
    }, owner);
    expect(a.kind, AlertKind.lostDay);
    expect(a.day, DateTime(2026, 12, 7));
    expect((a.mustWinsTotal, a.mustWinsDone), (2, 1));
  });

  group('TimezoneSync', () {
    late SharedPreferences prefs;
    late FakeSocialRepository repo;
    var zone = 'Europe/Berlin';
    String? uid = 'me';

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      repo = FakeSocialRepository();
      zone = 'Europe/Berlin';
      uid = 'me';
    });

    TimezoneSync sync() => TimezoneSync(
          prefs: prefs,
          userId: () => uid,
          repository: () => repo,
          readTimezone: () async => zone,
        );

    test('sends the zone once, and again after a change', () async {
      await sync().sync();
      await sync().sync();
      expect(repo.calls, ['tz:Europe/Berlin']);
      zone = 'America/New_York';
      await sync().sync();
      expect(repo.calls.last, 'tz:America/New_York');
    });

    test('a new user sends the zone again', () async {
      await sync().sync();
      uid = 'other';
      await sync().sync();
      expect(repo.calls, ['tz:Europe/Berlin', 'tz:Europe/Berlin']);
    });

    test('signed out or offline: no throw, no cache', () async {
      uid = null;
      await sync().sync();
      expect(repo.calls, isEmpty);
      uid = 'me';
      repo.offline = true;
      await sync().sync();
      repo.offline = false;
      await sync().sync();
      expect(repo.calls, ['tz:Europe/Berlin']);
    });
  });

  test('the window loads more than a year', () {
    expect(dayResultsWindow, greaterThan(366));
  });

  group('progress link', () {
    testWidgets('shows the year record and opens Progress', (tester) async {
      var opened = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ScoreCardView(
              summary: _summary(const DayTally(total: 3, done: 1), 4),
              year: (wins: 64, losses: 21),
              onOpenProgress: () => opened++,
            ),
          ),
        ),
      );
      final link = find.bySemanticsLabel(
        'See progress. 2026 so far: 64 W, 21 L.',
      );
      expect(link, findsOneWidget);
      await tester.tap(find.textContaining('See progress'));
      expect(opened, 1);
    });

    testWidgets('is hidden without a callback', (tester) async {
      await _pump(tester, _summary(const DayTally(total: 1, done: 0), 0));
      expect(find.textContaining('See progress'), findsNothing);
    });
  });

  test('articleForNumber reads the number aloud', () {
    expect(articleForNumber(1), 'a');
    expect(articleForNumber(2), 'a');
    expect(articleForNumber(8), 'an');
    expect(articleForNumber(11), 'an');
    expect(articleForNumber(18), 'an');
    expect(articleForNumber(80), 'an');
    expect(articleForNumber(100), 'a');
    expect(articleForNumber(111), 'a');
    expect(articleForNumber(11, capital: true), 'An');
  });

  testWidgets(
      'demo mode: the score card streak uses the history on the device '
      '(regression)', (tester) async {
    final now = DateTime.now();
    final d = DateTime(now.year, now.month, now.day);
    DateTime ago(int n) => DateTime(d.year, d.month, d.day - n);
    SharedPreferences.setMockInitialValues(
      Map.fromEntries([
        demoDay(ago(1), [('A', TodayTaskType.mustWin, true)]),
        demoDay(ago(2), [('B', TodayTaskType.mustWin, true)]),
        demoDay(ago(3), [('C', TodayTaskType.mustWin, true)]),
        demoDay(ago(4), [('D', TodayTaskType.mustWin, false)]),
      ]),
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
    final ymd = formatYmd(d);
    final sub = container.listen(scoreSummaryProvider(ymd), (_, __) {});
    addTearDown(sub.close);
    await container.read(progressDayResultsProvider.future);
    await tester.pump();
    final s = container.read(scoreSummaryProvider(ymd));
    // Before the fix, demo mode read only the (missing) server results:
    // the streak was 1 (yesterday) and the week had no older days.
    expect(s.streak, 3);
    expect(
      [for (final w in s.week) w.state].sublist(2, 6),
      [DayState.lost, DayState.won, DayState.won, DayState.won],
    );
  });
}
