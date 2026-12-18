import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:win_flutter/app/app.dart';
import 'package:win_flutter/app/env.dart';
import 'package:win_flutter/app/theme.dart';
import 'package:win_flutter/features/today/today_models.dart';

import '../open_today_more.dart';

/// The focus lane on Today must keep its buttons in even rows: one row of
/// focus-session lengths and one row of three secondary actions. Before this, the
/// buttons wrapped as 1 + 4 + 2 + 1 on a small phone.
void main() {
  for (final textScale in const [1.0, 1.3]) {
    testWidgets('focus lane rows stay even on a small phone (x$textScale)',
        (tester) async {
      tester.view.physicalSize = const Size(375 * 2, 812 * 2);
      tester.view.devicePixelRatio = 2;
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final now = DateTime.now();
      final ymd = '${now.year.toString().padLeft(4, '0')}-'
          '${now.month.toString().padLeft(2, '0')}-'
          '${now.day.toString().padLeft(2, '0')}';
      final day = TodayDayData(
        ymd: ymd,
        tasks: [
          TodayTask(
            id: 't1',
            title: 'Write the launch post',
            type: TodayTaskType.mustWin,
            date: ymd,
            completed: false,
            inProgress: false,
            createdAt: DateTime.fromMillisecondsSinceEpoch(1),
          ),
        ],
        habits: const [],
        reflection: '',
        focusModeEnabled: true,
        focusTaskId: 't1',
        activeTimebox: null,
      );
      SharedPreferences.setMockInitialValues({
        'today_day_$ymd': day.toJsonString(),
      });
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            envProvider.overrideWithValue(
              Env(supabaseUrl: '', supabaseAnonKey: '', demoMode: true),
            ),
          ],
          child: const AppRoot(),
        ),
      );
      await tester.pumpAndSettle();

      await openTodayMore(tester);
      final exit = find.text('Close');
      await tester.scrollUntilVisible(
        exit,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // All four focus-session lengths sit on one row.
      final presetYs = <double>{
        for (final m in const ['15', '25', '45', '60'])
          tester.getCenter(find.text(m).last).dy,
      };
      expect(presetYs, hasLength(1));

      // The three secondary actions sit on one row below the presets.
      final actionYs = <double>{
        for (final label in const ['I’m stuck', 'Switch task', 'Close'])
          tester.getCenter(find.text(label)).dy,
      };
      expect(actionYs, hasLength(1));
      expect(actionYs.single, greaterThan(presetYs.single));
    });
  }
}
