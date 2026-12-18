import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/features/score/score_providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/features/rollups/progress_stats.dart';
import 'package:win_flutter/features/score/day_score.dart';
import 'package:win_flutter/features/score/day_won_celebration.dart';
import 'package:win_flutter/features/share/share_result.dart';
import 'package:win_flutter/features/share/weekly_board.dart';
import 'package:win_flutter/features/today/today_models.dart';
import 'package:win_flutter/utils/ymd_utils.dart';

import '../ui_audit/audit_harness.dart';

DayResult result(int day, bool won, [String id = 'me']) => DayResult(
      userId: id,
      date: DateTime(2026, 12, day),
      won: won,
      mustWinsTotal: 1,
      mustWinsDone: won ? 1 : 0,
    );

void main() {
  test('seven days run oldest first and an open day stays neutral', () {
    final stats = computeProgress(
      today: DateTime(2026, 12, 17),
      todayTally: const DayTally(total: 1, done: 0),
      settled: [
        result(11, true),
        result(12, false),
        result(15, true),
        result(16, true),
      ],
    );
    expect(
      resultText(stats),
      'Win the Year · Day 351 · 2-day streak\n🟩🟥⬜⬜🟩🟩⬜',
    );
    expect(resultText(stats, titles: ['Run']), endsWith('\n• Run'));
  });

  test('weekly counts include Monday, ignore duplicates and future days', () {
    expect(
      weeklyWins(DateTime(2026, 12, 17), [
        result(13, true),
        result(14, true),
        result(14, true),
        result(17, true),
        result(18, true),
        result(15, false, 'friend'),
      ]),
      {'me': 2, 'friend': 0},
    );
  });

  testWidgets('celebration opens the sheet at large text', (tester) async {
    useDevice(tester, iphoneSe, textScale: 2);
    await tester.pumpWidget(
      await auditScope(child: themedScreen(const Scaffold())),
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => null,
    );
    unawaited(
      showDayWonCelebration(
        tester.element(find.byType(Scaffold)),
        date: DateTime.now(),
        streak: 123,
      ),
    );
    await tester.pumpAndSettle();
    final share = find.text('Share your W');
    await tester.ensureVisible(share);
    await tester.tap(share);
    await tester.pumpAndSettle();
    expect(find.text('Share text'), findsOneWidget);
    expect(find.text('Share image'), findsOneWidget);
  });

  testWidgets('image export encodes the preview as a PNG', (tester) async {
    final key = GlobalKey();
    final stats = computeProgress(
      today: DateTime(2026, 12, 17),
      todayTally: const DayTally(total: 1, done: 1),
      settled: const [],
    );
    await tester.pumpWidget(
      themedScreen(
        Scaffold(
          body: RepaintBoundary(key: key, child: ResultCard(stats: stats)),
        ),
      ),
    );
    final boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
    await tester.runAsync(() async {
      final image = await renderResultImage(boundary);
      expect(image.mimeType, 'image/png');
      final bytes = await image.readAsBytes();
      expect(bytes.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
      expect(bytes.buffer.asByteData().getUint32(16), 1080);
    });
  });

  testWidgets('weekly board announces shared ranks and omits private friends',
      (tester) async {
    useDevice(tester, iphoneSe, textScale: 2);
    await tester.pumpWidget(
      await auditScope(
        overrides: [
          acceptedFriendsProvider.overrideWith(
            (ref) async => [
              for (final id in ['Sam', 'Maya', 'Pat'])
                Profile(
                  userId: id,
                  username: id,
                  displayName: id,
                  discoverableByEmail: false,
                ),
            ],
          ),
          myDayResultsProvider.overrideWith((ref) async => [result(15, true)]),
          friendDayResultsProvider.overrideWith(
            (ref) async => [
              result(15, true, 'Sam'),
              result(16, false, 'Maya'),
            ],
          ),
        ],
        child: themedScreen(
          Scaffold(
            body: SingleChildScrollView(
              child: WeeklyBoard(myId: 'me', now: DateTime(2026, 12, 17)),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Rank 1, Sam, 1 win'), findsOneWidget);
    expect(find.bySemanticsLabel('Rank 1, You, 1 win'), findsOneWidget);
    expect(find.bySemanticsLabel('Rank 3, Maya, 0 wins'), findsOneWidget);
    expect(find.text('Pat'), findsNothing);
  });

  testWidgets('title opt-in is limited to Must-Wins and resets on close',
      (tester) async {
    useDevice(tester, iphoneSe, textScale: 2);
    final date = DateTime.now();
    final ymd = formatYmd(date);
    final data = TodayDayData(
      ymd: ymd,
      tasks: [
        for (final type in [TodayTaskType.mustWin, TodayTaskType.niceToDo])
          TodayTask(
            id: type.name,
            title: type.name,
            type: type,
            date: ymd,
            completed: true,
            inProgress: false,
            createdAt: date,
          ),
      ],
      habits: const [],
      reflection: 'private',
      focusModeEnabled: false,
      focusTaskId: null,
      activeTimebox: null,
    );
    await tester.pumpWidget(
      await auditScope(
        prefs: {'today_day_$ymd': data.toJsonString()},
        child: themedScreen(
          Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showShareResult(context, date),
                child: const Text('Open'),
              ),
            ),
          ),
          dark: true,
        ),
      ),
    );
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('• mustWin'), findsNothing);
      final toggle = find.byType(SwitchListTile);
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.text('• mustWin'), findsOneWidget);
      expect(find.text('• niceToDo'), findsNothing);
      Navigator.pop(tester.element(toggle));
      await tester.pumpAndSettle();
    }
  });
}
