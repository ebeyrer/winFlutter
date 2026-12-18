// Captures the first-run screens for the PR before and after images.
//
// It renders the full app in demo mode on an iPhone 17 (402 x 874 pt) in
// light and dark: each onboarding step, the empty states of a brand-new
// account, and the setup screen of a debug build with no backend.
//
// Run it by hand:
//   FIRST_RUN_SHOTS_OUT=build/first-run UI_AUDIT_OUT=build/first-run \
//     flutter test test/ui_audit/first_run_shots_test.dart
//
// Without FIRST_RUN_SHOTS_OUT the test is skipped.

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/app/app.dart';
import 'package:win_flutter/app/env.dart';
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/features/social/social_badge.dart';
import 'package:win_flutter/features/social/ui/crew_screen.dart';
import 'package:win_flutter/features/onboarding/onboarding_flow.dart';
import 'package:win_flutter/features/onboarding/onboarding_store.dart';
import 'package:win_flutter/features/today/today_models.dart';
import 'package:win_flutter/utils/ymd_utils.dart';

import '../social/fake_social_repository.dart';
import 'audit_harness.dart';

final String? _out = Platform.environment['FIRST_RUN_SHOTS_OUT'];

/// iPhone 17: 402 x 874 pt. At 1.5x the PNG is 603 px wide.
const _size = Size(402, 874);
const _top = 62.0;
const _bottom = 34.0;
const _pixelRatio = 1.5;

final _boundary = GlobalKey();

void _useIphone17(WidgetTester tester) {
  const dpr = 3.0;
  tester.view.devicePixelRatio = dpr;
  tester.view.physicalSize = _size * dpr;
  const pad = FakeViewPadding(top: _top * dpr, bottom: _bottom * dpr);
  tester.view.padding = pad;
  tester.view.viewPadding = pad;
  addTearDown(tester.view.reset);
}

Future<void> _shoot(WidgetTester tester, String name) async {
  final out = _out;
  if (out == null) return;
  final box =
      _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await box.toImage(pixelRatio: _pixelRatio);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('$out/$name.png');
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(data!.buffer.asUint8List());
  });
}

Future<void> _pumpApp(
  WidgetTester tester, {
  required bool dark,
  Map<String, Object> prefs = const {},
  bool onboarding = false,
  Env? env,
  List<Override> overrides = const [],
}) async {
  await tester.pumpWidget(
    await auditScope(
      dark: dark,
      env: env,
      prefs: {
        if (!onboarding) 'onboarding.completed.$kDemoOnboardingUserId': true,
        'settings_dumb_phone_onboarding_complete_v1': true,
        ...prefs,
      },
      overrides: [
        demoOnboardingEnabledProvider.overrideWithValue(true),
        ...overrides,
      ],
      child: RepaintBoundary(key: _boundary, child: const AppRoot()),
    ),
  );
  await settle(tester);
}

/// Two Must-Wins, one habit and a reminder, as the onboarding saves them.
Map<String, Object> _setUpDay() {
  final ymd = formatYmd(DateTime.now());
  final day = TodayDayData(
    ymd: ymd,
    tasks: [
      for (final (i, title) in ['Send the proposal', 'Run 3 miles'].indexed)
        TodayTask(
          id: '$ymd-$i',
          title: title,
          type: TodayTaskType.mustWin,
          date: ymd,
          completed: false,
          inProgress: false,
          createdAt: DateTime.fromMillisecondsSinceEpoch(i + 1),
        ),
    ],
    habits: const [],
    reflection: '',
    focusModeEnabled: false,
    focusTaskId: null,
    activeTimebox: null,
  );
  return {
    'today_day_$ymd': day.toJsonString(),
    'habits_v1': jsonEncode([
      {'id': 'h1', 'name': 'Drink water', 'createdAtMs': 1},
    ]),
    'reminder.enabled': true,
    'reminder.hour': 8,
    'reminder.minute': 0,
  };
}

void main() {
  for (final dark in [false, true]) {
    final mode = dark ? 'dark' : 'light';
    testWidgets(
      'first-run shots $mode',
      (tester) async {
        WidgetsApp.debugAllowBannerOverride = false;
        addTearDown(() => WidgetsApp.debugAllowBannerOverride = true);
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async => null,
        );
        await loadAuditFonts();
        _useIphone17(tester);

        // Each onboarding step, resumed from the saved step. The last step
        // shows what the earlier steps set up.
        for (var step = 0; step < OnboardingFlow.stepCount; step++) {
          final last = step == OnboardingFlow.stepCount - 1;
          await _pumpApp(
            tester,
            dark: dark,
            onboarding: true,
            prefs: {
              'onboarding.step.$kDemoOnboardingUserId': step,
              if (last) ..._setUpDay(),
            },
          );
          await _shoot(tester, '03-onboarding-${step + 1}-$mode');
        }

        // A brand-new account: every list is empty.
        await _pumpApp(tester, dark: dark);
        await _shoot(tester, '04-today-empty-$mode');
        await goTo(tester, '/tasks');
        await _shoot(tester, '05-tasks-empty-$mode');
        await goTo(tester, '/settings/notes');
        await _shoot(tester, '06-notes-empty-$mode');
        await goTo(tester, '/crew');
        await _shoot(tester, '07-crew-demo-$mode');

        // A signed-in account with no friends yet.
        const me = Profile(
          userId: 'me',
          username: 'alex',
          displayName: 'Alex',
          discoverableByEmail: true,
        );
        await _pumpApp(
          tester,
          dark: dark,
          overrides: [
            socialUserIdProvider.overrideWithValue('me'),
            socialRepositoryProvider.overrideWithValue(
              FakeSocialRepository(me: me),
            ),
            socialBadgePollIntervalProvider.overrideWithValue(null),
            crewClockProvider.overrideWithValue(DateTime.now),
          ],
        );
        await goTo(tester, '/crew');
        await _shoot(tester, '07-crew-no-friends-$mode');

        // A debug build with no backend.
        await _pumpApp(
          tester,
          dark: dark,
          env: Env(supabaseUrl: '', supabaseAnonKey: '', demoMode: false),
        );
        await _shoot(tester, '08-setup-$mode');
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      skip: _out == null,
    );
  }
}
