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
// Without STORE_SHOTS_OUT only the two iPad layout tests run.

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
import 'package:win_flutter/platform/restriction_engine/restriction_engine.dart';
import 'package:win_flutter/utils/ymd_utils.dart';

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
  if (out == null || d.name == 'landscape') return;
  final box =
      _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await box.toImage(pixelRatio: d.dpr);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('$out/${d.name}/$name.png');
    file.parent.createSync(recursive: true);
    image.dispose();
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
  List<(String, TodayTaskType, bool)> tasks,
) {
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
    focusModeEnabled: false,
    focusTaskId: null,
    activeTimebox: null,
  );
  return MapEntry('today_day_$ymd', day.toJsonString());
}

/// Today with [done] Must-Wins checked off, plus yesterday (all done).
Map<String, Object> _prefs({
  int done = 2,
}) {
  final today = _day(
    _today,
    [
      for (var i = 0; i < _mustWins.length; i++)
        (_mustWins[i], TodayTaskType.mustWin, i < done),
      (_niceToDos[0], TodayTaskType.niceToDo, true),
      (_niceToDos[1], TodayTaskType.niceToDo, false),
    ],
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

/// Mostly Ws, with a few Ls and a December streak.
List<DayResult> _year() {
  final results = <DayResult>[];
  final start = DateTime(_today.year, 1, 1);
  // A fixed pattern, so each run gives the same picture.
  const losses = {
    4, 11, 12, 26, 39, 47, 60, 61, 75, 88, 102, 117, 131, 150, 164, 165, //
    181, 197, 212, 230, 244, 263, 279, 280, 296, 311, 327, 338,
  };
  for (var d = start;
      d.isBefore(_today);
      d = DateTime(d.year, d.month, d.day + 1)) {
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
    dayResultList: [
      ..._year(),
      for (final (index, id) in ['sam', 'maya', 'jordan'].indexed)
        for (var i = 1; i <= 4; i++)
          DayResult(
            userId: id,
            date: _today.subtract(Duration(days: i)),
            won: i > index,
            mustWinsTotal: 3,
            mustWinsDone: i > index ? 3 : 2,
          ),
    ],
    alertList: [
      for (final owner in [_jordan, _maya])
        QuitAlert(
          id: 'loss-${owner.userId}',
          sessionId: null,
          owner: owner,
          kind: AlertKind.lostDay,
          minutesLeft: null,
          minutesIn: null,
          taskTitle: null,
          createdAt: now.subtract(const Duration(hours: 9)),
          mustWinsTotal: 3,
          mustWinsDone: 2,
        ),
      QuitAlert(
        id: 'exit',
        sessionId: 'previous',
        owner: _sam,
        kind: AlertKind.earlyExit,
        minutesLeft: 5,
        minutesIn: 20,
        taskTitle: null,
        createdAt: now.subtract(const Duration(hours: 15)),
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
    CrewStreak(friend: _maya, current: 0, best: 9),
    CrewStreak(friend: _jordan, current: 0, best: 12),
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

void main() {
  for (final (device, platform) in [
    (iphone69, TargetPlatform.iOS),
    (ipad13, TargetPlatform.iOS),
    (
      const StoreDevice('landscape', Size(1376, 1032), 24, 20, 2),
      TargetPlatform.iOS
    ),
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

        await _pump(tester);
        if (device.size.width >= 1000) {
          final bar = tester.getRect(find.byType(NavigationBar));
          expect(bar.width, lessThanOrEqualTo(720));
          expect(bar.center.dx, device.size.width / 2);
          expect(bar.height, greaterThanOrEqualTo(48));
        }
        await _shoot(tester, device, '1-today');

        await _pump(tester, prefs: _prefs(done: 3));
        await goTo(tester, '/today/close');
        expect(find.text('W'), findsWidgets);
        await tester.tap(find.byType(CheckboxListTile).first);
        await settle(tester);
        await _shoot(tester, device, '2-close');

        final now = DateTime.now();
        await _pump(
          tester,
          active: FocusSession(
            id: 'proposal',
            policyId: 'p1',
            startedAt: now.subtract(const Duration(minutes: 7)),
            plannedEndAt: now.add(const Duration(minutes: 18)),
            status: FocusSessionStatus.active,
            emergencyUnlocksUsed: 0,
          ),
        );
        await goTo(tester, '/focus');
        expect(find.text('Session Active'), findsOneWidget);
        await _shoot(tester, device, '3-focus');

        await _pump(tester, prefs: _prefs(done: 3));
        await goTo(tester, '/progress');
        await _shoot(tester, device, '6-progress');
        final share = find.text('Share your W').first;
        await Scrollable.ensureVisible(tester.element(share), alignment: 0.5);
        await tester.pump();
        await tester.tap(share);
        await settle(tester);
        expect(find.text('Share image'), findsOneWidget);
        await _shoot(tester, device, '4-share');

        await _pump(tester);
        await goTo(tester, '/crew');
        expect(find.text('Weekly wins'), findsOneWidget);
        expect(find.text('Sam'), findsWidgets);
        // Keep the last alert above the phone's tab bar.
        if (device == iphone69) {
          final board = tester.element(find.text('Weekly wins'));
          Scrollable.of(board).position.jumpTo(27);
          await settle(tester);
        }
        await _shoot(tester, device, '5-crew');
      },
      variant: TargetPlatformVariant.only(platform),
      skip: storeOut == null && device.size.width < 1000,
    );
  }
}
