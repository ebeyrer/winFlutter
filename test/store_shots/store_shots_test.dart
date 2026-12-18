// Captures the raw app screens for the App Store and Google Play images.
//
// It renders the full app in demo mode (no server, no real account) with
// made-up data, at the exact store pixel sizes:
//   - iPhone 6.9": 440 x 956 pt at 3x = 1320 x 2868 px
//   - iPad 13":    1032 x 1376 pt at 2x = 2064 x 2752 px
//   - Play phone:  360 x 800 dp at 3x  = 1080 x 2400 px (Android look)
//
// Run it with `store/build.sh`, or by hand:
//   STORE_SHOTS_OUT=build/store-raw flutter test test/store_shots
//
// Without STORE_SHOTS_OUT the test is skipped.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/app/app.dart';
import 'package:win_flutter/data/focus/focus_session_repository.dart';
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/domain/focus/focus_friction.dart';
import 'package:win_flutter/domain/focus/focus_policy.dart';
import 'package:win_flutter/domain/focus/focus_session.dart';
import 'package:win_flutter/features/focus/focus_policy_controller.dart';
import 'package:win_flutter/features/focus/focus_providers.dart';
import 'package:win_flutter/features/focus/restriction_permissions_provider.dart';
import 'package:win_flutter/features/social/social_badge.dart';
import 'package:win_flutter/features/social/ui/crew_screen.dart';
import 'package:win_flutter/features/today/today_models.dart';
import 'package:win_flutter/features/today/today_screen.dart';
import 'package:win_flutter/features/today/widgets/completion_check.dart';
import 'package:win_flutter/platform/restriction_engine/restriction_engine.dart';
import 'package:win_flutter/utils/ymd_utils.dart';

import '../open_today_more.dart';
import '../social/fake_social_repository.dart';
import '../ui_audit/audit_harness.dart';

final String? storeOut = Platform.environment['STORE_SHOTS_OUT'];

/// One store device: logical size, safe areas and pixel ratio.
class StoreDevice {
  const StoreDevice(this.name, this.size, this.top, this.bottom, this.dpr);
  final String name;
  final Size size;
  final double top;
  final double bottom;
  final double dpr;
}

const iphone69 = StoreDevice('iphone', Size(440, 956), 62, 34, 3);
const ipad13 = StoreDevice('ipad', Size(1032, 1376), 24, 20, 2);

/// Google Play phone: 360 x 800 dp at 3x = 1080 x 2400 px, rendered with
/// the Android look.
const playPhone = StoreDevice('play', Size(360, 800), 32, 16, 3);

final _boundary = GlobalKey();

void _useStoreDevice(WidgetTester tester, StoreDevice d) {
  tester.view.devicePixelRatio = d.dpr;
  tester.view.physicalSize = d.size * d.dpr;
  final pad = FakeViewPadding(top: d.top * d.dpr, bottom: d.bottom * d.dpr);
  tester.view.padding = pad;
  tester.view.viewPadding = pad;
  addTearDown(tester.view.reset);
}

Future<void> _shoot(WidgetTester tester, StoreDevice d, String name) async {
  final out = storeOut;
  if (out == null) return;
  final box =
      _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await box.toImage(pixelRatio: d.dpr);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('$out/${d.name}/$name.png');
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(data!.buffer.asUint8List());
  });
}

// ---------------------------------------------------------------------------
// Demo data. Made-up names and tasks only.
// ---------------------------------------------------------------------------

Profile _p(String id, String name) => Profile(
      userId: id,
      username: id,
      displayName: name,
      discoverableByEmail: true,
    );

final _me = _p('me', 'Alex');
final _sam = _p('sam', 'Sam');
final _maya = _p('maya', 'Maya');
final _jordan = _p('jordan', 'Jordan');

DateTime get _today {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day);
}

const _mustWins = [
  'Send the Q1 proposal',
  '30-minute run',
  'Call the landlord about the lease',
];
const _niceToDos = ['Read 20 pages', 'Plan meals for the week'];

/// The prefs entry of one local day.
MapEntry<String, Object> _day(
  DateTime date,
  List<(String, TodayTaskType, bool)> tasks, {
  bool focusMode = false,
  int? focusIndex,
}) {
  final ymd = formatYmd(date);
  final day = TodayDayData(
    ymd: ymd,
    tasks: [
      for (var i = 0; i < tasks.length; i++)
        TodayTask(
          id: '$ymd-$i',
          title: tasks[i].$1,
          type: tasks[i].$2,
          date: ymd,
          completed: tasks[i].$3,
          inProgress: false,
          createdAt: DateTime.fromMillisecondsSinceEpoch(i + 1),
        ),
    ],
    habits: const [],
    reflection: '',
    focusModeEnabled: focusMode,
    focusTaskId: focusIndex == null ? null : '$ymd-$focusIndex',
    activeTimebox: null,
  );
  return MapEntry('today_day_$ymd', day.toJsonString());
}

/// Today with [done] Must-Wins checked off, plus yesterday (all done).
Map<String, Object> _prefs({
  int done = 1,
  bool focusMode = false,
  int? focusIndex,
}) {
  final today = _day(
    _today,
    [
      for (var i = 0; i < _mustWins.length; i++)
        (_mustWins[i], TodayTaskType.mustWin, i < done),
      (_niceToDos[0], TodayTaskType.niceToDo, true),
      (_niceToDos[1], TodayTaskType.niceToDo, false),
    ],
    focusMode: focusMode,
    focusIndex: focusIndex,
  );
  final yesterday = _day(_today.subtract(const Duration(days: 1)), [
    ('Book the dentist', TodayTaskType.mustWin, true),
    ('Finish the budget sheet', TodayTaskType.mustWin, true),
  ]);
  return {
    today.key: today.value,
    yesterday.key: yesterday.value,
    'settings_dumb_phone_onboarding_complete_v1': true,
  };
}

/// A year of results: mostly Ws, a few Ls, and an 11-day streak to today.
List<DayResult> _year() {
  final results = <DayResult>[];
  final start = DateTime(_today.year, 1, 1);
  // A fixed pattern, so each run gives the same picture.
  const losses = {
    4, 11, 12, 26, 39, 47, 60, 61, 75, 88, 102, 117, 131, 150, 164, 165, //
    181, 197, 212, 230, 244, 263, 279, 280, 296, 311, 327, 338,
  };
  for (var d = start;
      d.isBefore(_today.subtract(const Duration(days: 1)));
      d = d.add(const Duration(days: 1))) {
    final i = d.difference(start).inDays;
    final won = !losses.contains(i);
    results.add(
      DayResult(
        userId: 'me',
        date: d,
        won: won,
        mustWinsTotal: 3,
        mustWinsDone: won ? 3 : 1,
      ),
    );
  }
  return results;
}

FakeSocialRepository _repo() {
  FriendEdge edge(Profile p) => FriendEdge(
        id: 'f-${p.userId}',
        other: p,
        status: FriendStatus.accepted,
        incoming: false,
      );
  final now = DateTime.now();
  final repo = FakeSocialRepository(
    me: _me,
    edges: [edge(_sam), edge(_maya), edge(_jordan)],
    dayResultList: _year(),
    alertList: [
      QuitAlert(
        id: 'a1',
        sessionId: null,
        owner: _jordan,
        kind: AlertKind.lostDay,
        minutesLeft: null,
        minutesIn: null,
        taskTitle: null,
        createdAt: now.subtract(const Duration(hours: 9)),
        mustWinsTotal: 3,
        mustWinsDone: 2,
      ),
    ],
  );
  repo.activityList = [
    CrewActivity(
      sessionId: 'x1',
      owner: _sam,
      startedAt: now.subtract(const Duration(minutes: 12)),
      plannedEndAt: now.add(const Duration(minutes: 33)),
      taskTitle: 'Study for the bar exam',
    ),
    CrewActivity(
      sessionId: 'x2',
      owner: _maya,
      startedAt: now.subtract(const Duration(minutes: 5)),
      plannedEndAt: now.add(const Duration(minutes: 20)),
      taskTitle: 'Clean out the inbox',
    ),
  ];
  repo.streakList = [
    CrewStreak(friend: _sam, current: 14, best: 21),
    CrewStreak(friend: _maya, current: 9, best: 9),
    CrewStreak(friend: _jordan, current: 3, best: 12),
  ];
  return repo;
}

class _MemSessions implements FocusSessionRepository {
  _MemSessions(this.active);
  FocusSession? active;
  @override
  Future<void> appendToHistory(FocusSession session) async {}
  @override
  Future<void> clearActiveSession() async => active = null;
  @override
  Future<void> clearHistory() async {}
  @override
  Future<FocusSession?> getActiveSession() async => active;
  @override
  Future<List<FocusSession>> listHistory() async => const [];
  @override
  Future<void> saveActiveSession(FocusSession session) async =>
      active = session;
}

class _Engine implements RestrictionEngine {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _Policies extends FocusPolicyListController {
  @override
  Future<List<FocusPolicy>> build() async {
    final now = DateTime.now();
    return [
      FocusPolicy(
        id: 'p1',
        name: 'Deep work',
        allowedApps: const [],
        friction: FocusFrictionSettings.defaults,
        createdAt: now,
        updatedAt: now,
      ),
    ];
  }
}

const _authorized = RestrictionPermissions(
  isSupported: true,
  isAuthorized: true,
  needsOnboarding: false,
  platformDetails: 'store',
);

List<Override> _overrides({FocusSession? active}) => [
      socialUserIdProvider.overrideWithValue('me'),
      socialRepositoryProvider.overrideWithValue(_repo()),
      socialBadgePollIntervalProvider.overrideWithValue(null),
      crewClockProvider.overrideWithValue(DateTime.now),
      restrictionPermissionsProvider.overrideWith((ref) async => _authorized),
      restrictionEngineProvider.overrideWithValue(_Engine()),
      focusPolicyListProvider.overrideWith(_Policies.new),
      focusSessionRepositoryProvider.overrideWithValue(_MemSessions(active)),
    ];

Future<void> _pump(
  WidgetTester tester, {
  Map<String, Object>? prefs,
  FocusSession? active,
}) async {
  await tester.pumpWidget(
    await auditScope(
      prefs: prefs ?? _prefs(),
      overrides: _overrides(active: active),
      child: RepaintBoundary(key: _boundary, child: const AppRoot()),
    ),
  );
  await settle(tester);
}

/// The page body: the tallest vertical scrollable on screen.
ScrollPosition _page(WidgetTester tester) {
  final states = tester
      .stateList<ScrollableState>(find.byType(Scrollable))
      .where((s) => s.axisDirection == AxisDirection.down)
      .toList()
    ..sort(
      (a, b) =>
          b.position.viewportDimension.compareTo(a.position.viewportDimension),
    );
  return states.first.position;
}

/// Scrolls the page so that [finder] sits [fromTop] points below the top.
Future<void> _scrollTo(
  WidgetTester tester,
  Finder finder, {
  required double fromTop,
}) async {
  final pos = _page(tester);
  for (var i = 0; i < 20 && finder.evaluate().isEmpty; i++) {
    pos.jumpTo((pos.pixels + 300).clamp(0, pos.maxScrollExtent));
    await tester.pump(const Duration(milliseconds: 50));
  }
  final y = tester.getTopLeft(finder.first).dy;
  pos.jumpTo((pos.pixels + y - fromTop).clamp(0, pos.maxScrollExtent));
  await settle(tester);
}

void main() {
  for (final (device, platform) in [
    (iphone69, TargetPlatform.iOS),
    (ipad13, TargetPlatform.iOS),
    (playPhone, TargetPlatform.android),
  ]) {
    testWidgets(
      'store shots ${device.name}',
      (tester) async {
        WidgetsApp.debugAllowBannerOverride = false;
        addTearDown(() => WidgetsApp.debugAllowBannerOverride = true);
        // Haptics have no platform side in a test: answer them at once.
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async => null,
        );
        await loadAuditFonts();
        _useStoreDevice(tester, device);

        // 1. Today: three Must-Wins, one done, an 11-day streak.
        await _pump(tester);
        await _shoot(tester, device, '1-today');

        // 2. Next step: pick one Must-Win and one small step.
        await _pump(tester, prefs: _prefs(focusMode: true, focusIndex: 0));
        await openTodayMore(tester);
        await _scrollTo(
          tester,
          find.text('Next step'),
          fromTop: device.top + 64,
        );
        await _shoot(tester, device, '2-next-step');

        // 3. Focus: block apps, with a crew and a rule for an early end.
        await _pump(
          tester,
          prefs: {
            ..._prefs(),
            'social.lastCrew.me': ['sam', 'maya'],
          },
        );
        await goTo(tester, '/focus');
        await _shoot(tester, device, '3-focus');

        // 4. The day is won: check off the last Must-Win.
        await _pump(tester, prefs: _prefs(done: 2));
        await tester.tap(find.byType(CompletionCheck).at(2));
        await tester.pump(TodayScreen.celebrationSettle);
        await settle(tester);
        await _shoot(tester, device, '4-day-won');

        // 5. Crew: friends focus with you and keep score.
        await _pump(tester);
        await goTo(tester, '/crew');
        final focusing = find.text('Focusing now');
        if (focusing.evaluate().isNotEmpty) {
          await _scrollTo(tester, focusing, fromTop: device.top + 64);
        }
        await _shoot(tester, device, '5-crew');

        // 6. Progress: the year fills up with Ws.
        await _pump(tester, prefs: _prefs(done: 3));
        await goTo(tester, '/rollups');
        await _shoot(tester, device, '6-progress');
      },
      variant: TargetPlatformVariant.only(platform),
      skip: storeOut == null,
    );
  }
}
