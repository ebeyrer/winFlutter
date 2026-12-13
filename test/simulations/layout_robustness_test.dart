// Journey 6: layout robustness. Long names, long titles, large text, dark
// mode, and the empty, error and loading states of the social and focus
// screens.
//
// Run with real fonts and screenshots:
//   UI_AUDIT_OUT=/tmp/wty_shots/simulations flutter test test/simulations
// Each overflow is written to $UI_AUDIT_OUT/layout-robustness.log. The test
// does not fail on an overflow: the findings go to the report. (The test
// font is wider than SF, so only a run with real fonts counts.)

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/data/focus/focus_session_repository.dart';
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/domain/focus/focus_policy.dart';
import 'package:win_flutter/domain/focus/focus_session.dart';
import 'package:win_flutter/features/focus/focus_providers.dart';
import 'package:win_flutter/features/today/today_models.dart';

import '../support_demo_day.dart';
import '../ui_audit/audit_harness.dart';
import 'support/sim_app.dart';
import 'support/sim_fakes.dart';

final _log = <String>[];

const longName = 'Maximiliana Alexandra Konstantinopoulou-Whitfield'; // 50
const longUser = 'maximiliana_alexandr'; // 20

Profile _p(String id, String user, [String? name]) => Profile(
      userId: id,
      username: user,
      displayName: name,
      discoverableByEmail: true,
    );

final _me = _p('me', 'jo');
final _long = _p('long', longUser, longName);

QuitAlert _alert(String id, {String? photo}) => QuitAlert(
      id: id,
      sessionId: 's-$id',
      owner: _long,
      kind: AlertKind.earlyExit,
      minutesLeft: 47,
      minutesIn: 13,
      taskTitle: 'Finish the quarterly planning document for the board '
          'meeting, including the budget appendix and the hiring plan',
      createdAt: DateTime.now().subtract(const Duration(minutes: 3)),
      photoPath: photo,
    );

Map<String, Object> _longTasks() {
  final day = demoDay(DateTime.now(), [
    (
      'Finish the quarterly planning document for the board meeting, '
          'including the budget appendix and the hiring plan',
      TodayTaskType.mustWin,
      false,
    ),
    ('Supercalifragilisticexpialidocious_pneumonoultramicroscopic',
        TodayTaskType.mustWin, true,),
    ('Call the dentist', TodayTaskType.niceToDo, false),
  ]);
  return {day.key: day.value};
}

List<Override> _social({
  Future<List<FriendEdge>> Function()? edges,
  Future<List<QuitAlert>> Function()? alerts,
  Future<QuitAlert?> Function()? alert,
  List<Reaction> reactions = const [],
}) =>
    [
      myProfileProvider.overrideWith((ref) async => _me),
      friendEdgesProvider.overrideWith(
        (ref) => (edges ??
            () async => [
                  FriendEdge(
                      id: '1',
                      other: _long,
                      status: FriendStatus.pending,
                      incoming: true,),
                  FriendEdge(
                      id: '2',
                      other: _p('x', 'abcdefghijklmnopqrst'),
                      status: FriendStatus.pending,
                      incoming: false,),
                  FriendEdge(
                      id: '3',
                      other: _p('y', longUser, longName),
                      status: FriendStatus.accepted,
                      incoming: false,),
                ])(),
      ),
      alertsProvider.overrideWith(
          (ref) => (alerts ?? () async => [_alert('a1'), _alert('a2')])(),),
      alertProvider.overrideWith(
          (ref, id) => (alert ?? () async => _alert(id))(),),
      reactionsProvider.overrideWith((ref, id) async => reactions),
    ];

Future<T> _never<T>() => Completer<T>().future;
Future<T> _fail<T>() async => throw const SocketException('offline');

class _BrokenSessions implements FocusSessionRepository {
  @override
  Future<FocusSession?> getActiveSession() async =>
      throw const SocketException('offline');
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(loadAuditFonts);
  tearDownAll(() {
    final out = auditOut;
    if (out != null) {
      File('$out/layout-robustness.log').writeAsStringSync(_log.join('\n'));
    }
    // ignore: avoid_print
    print('LAYOUT FINDINGS (${_log.length}):\n${_log.join('\n')}');
  });

  final cases = <(String, String, List<Override>, Map<String, Object>)>[
    ('today-long', '/today', const [], _longTasks()),
    ('friends-long', '/social/friends', _social(), const {}),
    ('friends-empty', '/social/friends', _social(edges: () async => []), const {}),
    ('friends-error', '/social/friends', _social(edges: _fail), const {}),
    ('friends-loading', '/social/friends', _social(edges: _never), const {}),
    ('alerts-long', '/social/alerts', _social(), const {}),
    ('alerts-empty', '/social/alerts', _social(alerts: () async => []), const {}),
    ('alerts-error', '/social/alerts', _social(alerts: _fail), const {}),
    ('alert-detail-long', '/social/alerts/a1', _social(), const {}),
    (
      'alert-detail-owner-reactions',
      '/social/alerts/a1',
      [
        ..._social(
          alert: () async => QuitAlert(
            id: 'a1',
            sessionId: 's',
            owner: _me,
            kind: AlertKind.earlyExit,
            minutesLeft: 12,
            minutesIn: 13,
            taskTitle: 'Write the essay',
            createdAt: DateTime.now(),
          ),
          reactions: [
            for (final k in ReactionKey.values)
              Reaction(
                  alertId: 'a1',
                  reactor: _long,
                  key: k,
                  createdAt: DateTime.now(),),
          ],
        ),
      ],
      const {},
    ),
    ('alert-detail-photo-missing', '/social/alerts/a1',
        _social(alert: () async => _alert('a1', photo: 'me/s.png')), const {},),
    ('alert-detail-error', '/social/alerts/a1', _social(alert: _fail), const {}),
    ('alert-detail-loading', '/social/alerts/a1', _social(alert: _never), const {}),
    (
      'focus-dash',
      '/focus',
      const [],
      {
        'focus_policies_v1': FocusPolicy.listToJsonString([simPolicy()]),
        'settings_dumb_phone_onboarding_complete_v1': true,
      },
    ),
    (
      'focus-error',
      '/focus',
      [focusSessionRepositoryProvider.overrideWithValue(_BrokenSessions())],
      {
        'focus_policies_v1': FocusPolicy.listToJsonString([simPolicy()]),
        'settings_dumb_phone_onboarding_complete_v1': true,
      },
    ),
  ];

  for (final device in [iphoneSe, iphoneProMax]) {
    for (final (scale, dark) in [(1.0, false), (1.0, true), (1.3, false), (2.0, false)]) {
      final tag = '${device.name}-x$scale${dark ? '-dark' : ''}';
      testWidgets('J6 $tag', (tester) async {
        useDevice(tester, device, textScale: scale);
        for (final (name, route, overrides, prefs) in cases) {
          final errors = await collectErrors(() async {
            await tester.pumpWidget(await simApp(
              userId: 'me',
              repo: SimServer().repoFor('me'),
              overrides: overrides,
              prefs: prefs,
              dark: dark,
            ),);
            await settle(tester);
            await goTo(tester, route);
            // Only Pro Max shots are kept (real fonts, the main device).
            if (device == iphoneProMax) await shot(tester, 'j6-$name-$tag');
            if (await scrollToEnd(tester) && device == iphoneProMax) {
              await shot(tester, 'j6-$name-$tag-end');
            }
          });
          for (final e in errors.toSet()) {
            _log.add('$tag $name: $e');
          }
          if (errors.isNotEmpty && device == iphoneSe) {
            // Keep a shot of an SE anomaly too, so it can be viewed.
            await shot(tester, 'j6-ANOMALY-$name-$tag');
          }
        }
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS),);
    }
  }

  group('J6 states', () {
    Future<void> open(WidgetTester tester, String route, List<Override> o) async {
      useDevice(tester, iphoneProMax);
      await tester.pumpWidget(await simApp(
          userId: 'me', repo: SimServer().repoFor('me'), overrides: o,),);
      await settle(tester);
      await goTo(tester, route);
    }

    testWidgets('J6.1 Friends offline shows an error with Retry, not '
        '"No friends yet"', (tester) async {
      // BUG: friends_screen.dart reads edgesAsync.valueOrNull and shows the
      // empty text when the load failed. An offline user with 10 friends is
      // told they have none. Shot: j6-friends-error-promax-x1.0.png.
      await open(tester, '/social/friends', _social(edges: _fail));
      expect(find.textContaining('No friends yet'), findsNothing);
      expect(find.text('Retry'), findsOneWidget);
    }, skip: true,); // BUG: Friends shows "No friends yet" when the load fails

    testWidgets('J6.2 (actual) Friends offline says "No friends yet"',
        (tester) async {
      await open(tester, '/social/friends', _social(edges: _fail));
      expect(find.textContaining('No friends yet'), findsOneWidget);
    });

    testWidgets('J6.3 Alert detail offline says "no longer available"',
        (tester) async {
      // WEIRD: a network error and a deleted alert show the same text, so
      // an offline tap on a push reads as "the alert was deleted".
      await open(tester, '/social/alerts/a1', _social(alert: _fail));
      expect(find.text('This alert is no longer available.'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets('J6.4 an alert whose photo cannot load keeps a large blank '
        'box above the reactions', (tester) async {
      // WEIRD: _ClownPhoto keeps a 3:4 grey box when the signed URL is null
      // (photo expired, deleted or still uploading). On a Pro Max it fills
      // the screen and pushes the reaction grid below the fold.
      await open(tester, '/social/alerts/a1',
          _social(alert: () async => _alert('a1', photo: 'me/s.png')),);
      final box = tester.getSize(find.byType(AspectRatio).first);
      expect(box.height, greaterThan(500));
    });

    testWidgets('J6.5 Alerts opens on "Mine" even when all alerts are on '
        '"Friends"', (tester) async {
      // WEIRD: a crew member who opens Alerts from Settings sees "No alerts
      // yet." on the first tab, while the friend alerts wait on the second.
      await open(tester, '/social/alerts', _social());
      expect(find.text('No alerts yet.'), findsOneWidget);
    });
  });
}
