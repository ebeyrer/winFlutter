// Renders the screen states that need data or interaction.
//
// Run with UI_AUDIT_OUT=<folder> to also write screenshots.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/features/focus/restriction_permissions_provider.dart';
import 'package:win_flutter/features/today/today_models.dart';
import 'package:win_flutter/platform/restriction_engine/restriction_engine.dart';

import '../support_demo_day.dart';
import 'audit_harness.dart';

final log = <String>[];

Profile _p(String u) => Profile(
      userId: u,
      username: u,
      displayName: u[0].toUpperCase() + u.substring(1),
      discoverableByEmail: true,
    );

Map<String, Object> _seed() {
  final day = demoDay(DateTime.now(), [
    (
      'Ship the onboarding polish pass for the new release',
      TodayTaskType.mustWin,
      false
    ),
    ('Call the dentist', TodayTaskType.mustWin, true),
    ('Write the weekly update', TodayTaskType.mustWin, false),
    ('Read 20 pages', TodayTaskType.niceToDo, false),
    ('Stretch', TodayTaskType.niceToDo, true),
  ]);
  return {day.key: day.value};
}

const _authorized = RestrictionPermissions(
  isSupported: true,
  isAuthorized: true,
  needsOnboarding: false,
  platformDetails: 'test',
);
const _unauthorized = RestrictionPermissions(
  isSupported: true,
  isAuthorized: false,
  needsOnboarding: true,
  platformDetails: 'test',
);

void main() {
  tearDownAll(() {
    // Every layout error fails the run. The test font is much wider than
    // SF, so at text scale 2.0 only a run with real fonts (UI_AUDIT_OUT)
    // can fail.
    final gated = auditOut == null
        ? log.where((e) => !e.contains('-x2.0')).toList()
        : log;
    expect(gated, isEmpty, reason: gated.join('\n'));
    final out = auditOut;
    if (out != null) {
      File('$out/audit-states.log').writeAsStringSync(log.join('\n'));
    }
    // ignore: avoid_print
    print(log.join('\n'));
  });

  final social = [
    myProfileProvider.overrideWith((ref) async => _p('evan')),
    friendEdgesProvider.overrideWith(
      (ref) async => [
        FriendEdge(
          id: '1',
          other: _p('maximilian_longname'),
          status: FriendStatus.accepted,
          incoming: false,
        ),
        FriendEdge(
          id: '2',
          other: _p('sam'),
          status: FriendStatus.pending,
          incoming: true,
        ),
        FriendEdge(
          id: '3',
          other: _p('jo'),
          status: FriendStatus.pending,
          incoming: false,
        ),
      ],
    ),
    alertsProvider.overrideWith(
      (ref) async => [
        QuitAlert(
          id: 'a1',
          sessionId: 's1',
          owner: _p('sam'),
          kind: AlertKind.earlyExit,
          minutesLeft: 12,
          minutesIn: 13,
          taskTitle: 'Finish the quarterly planning document',
          createdAt: DateTime.now().subtract(const Duration(minutes: 5)),
        ),
        QuitAlert(
          id: 'a2',
          sessionId: null,
          owner: _p('maximilian_longname'),
          kind: AlertKind.lostDay,
          minutesLeft: null,
          minutesIn: null,
          taskTitle: null,
          createdAt: DateTime.now().subtract(const Duration(hours: 20)),
          mustWinsTotal: 3,
          mustWinsDone: 1,
        ),
      ],
    ),
  ];

  for (final device in [iphoneSe, iphoneProMax]) {
    for (final scale in [1.0, 2.0]) {
      for (final dark in [false, true]) {
        if (dark && scale != 1.0) continue;
        final tag = '${device.name}-x$scale${dark ? '-dark' : ''}';

        Future<void> run(
          WidgetTester tester,
          String name,
          Future<void> Function() body,
        ) async {
          final errors = await collectErrors(body);
          for (final e in errors.toSet()) {
            log.add('$tag-$name: $e');
          }
        }

        testWidgets(
          'states $tag',
          (tester) async {
            await loadAuditFonts();
            useDevice(tester, device, textScale: scale);

            // Today with tasks, then a task's details.
            await run(tester, 'today-tasks', () async {
              await tester
                  .pumpWidget(await auditScope(dark: dark, prefs: _seed()));
              await settle(tester);
              await shot(tester, '$tag-today-tasks');
              if (await scrollToEnd(tester)) {
                await shot(tester, '$tag-today-tasks-end');
              }
              await goTo(tester, '/tasks');
              await shot(tester, '$tag-tasks-list');
            });

            // Focus setup and Focus dashboard.
            for (final (label, perms, done) in [
              ('focus-setup', _unauthorized, false),
              ('focus-dash', _authorized, true),
            ]) {
              await run(tester, label, () async {
                await tester.pumpWidget(
                  await auditScope(
                    dark: dark,
                    prefs: {
                      ..._seed(),
                      'settings_dumb_phone_onboarding_complete_v1': done,
                    },
                    overrides: [
                      restrictionPermissionsProvider
                          .overrideWith((ref) async => perms),
                    ],
                  ),
                );
                await settle(tester);
                await goTo(tester, '/focus');
                await shot(tester, '$tag-$label');
                if (await scrollToEnd(tester)) {
                  await shot(tester, '$tag-$label-end');
                }
              });
            }

            // Social screens with data.
            for (final route in [
              '/social/friends',
              '/social/alerts',
              '/social/username',
            ]) {
              final label = route.replaceAll('/', '_');
              await run(tester, label, () async {
                await tester.pumpWidget(
                  await auditScope(dark: dark, overrides: social),
                );
                await settle(tester);
                await goTo(tester, route);
                await shot(tester, '$tag$label');
                if (await scrollToEnd(tester)) {
                  await shot(tester, '$tag$label-end');
                }
              });
            }

            // One-hand mode.
            await run(tester, 'onehand', () async {
              await tester.pumpWidget(
                await auditScope(
                  dark: dark,
                  prefs: {..._seed(), 'settings_one_hand_mode_enabled': true},
                ),
              );
              await settle(tester);
              await shot(tester, '$tag-onehand-today');
              await goTo(tester, '/settings');
              await shot(tester, '$tag-onehand-settings');
            });
          },
          variant: TargetPlatformVariant.only(TargetPlatform.iOS),
        );

        // Keyboard open (336 pt on iPhone SE, 346 pt on Pro Max).
        testWidgets(
          'keyboard $tag',
          (tester) async {
            await loadAuditFonts();
            final kb = device == iphoneSe ? 260.0 : 346.0;
            useDevice(tester, device, textScale: scale, keyboard: kb);
            for (final route in [
              '/today',
              '/settings/trackers/new',
              '/settings/feedback',
              '/settings/notes',
              '/social/username',
              '/tasks',
            ]) {
              final label = 'kb${route.replaceAll('/', '_')}';
              await run(tester, label, () async {
                await tester.pumpWidget(
                  await auditScope(
                    dark: dark,
                    prefs: _seed(),
                    overrides: social,
                  ),
                );
                await settle(tester);
                await goTo(tester, route);
                await shot(tester, '$tag-$label');
              });
            }
          },
          variant: TargetPlatformVariant.only(TargetPlatform.iOS),
        );
      }
    }
  }
}
