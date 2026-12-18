// Renders the crew v2 client screens (Crew tab, my card, start card crew
// row, crew picker with a stake, notification primer).
//
// Run with UI_AUDIT_OUT=<folder> to also write screenshots.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/domain/focus/focus_friction.dart';
import 'package:win_flutter/domain/focus/focus_policy.dart';
import 'package:win_flutter/features/focus/focus_policy_controller.dart';
import 'package:win_flutter/features/focus/restriction_permissions_provider.dart';
import 'package:win_flutter/features/social/social_badge.dart';
import 'package:win_flutter/features/social/ui/crew_picker_sheet.dart';
import 'package:win_flutter/features/social/ui/crew_screen.dart';
import 'package:win_flutter/features/social/ui/notification_primer.dart';
import 'package:win_flutter/platform/restriction_engine/restriction_engine.dart';

import '../social/crew_fixtures.dart';
import '../social/fake_social_repository.dart';
import 'audit_harness.dart';

final log = <String>[];

const _authorized = RestrictionPermissions(
  isSupported: true,
  isAuthorized: true,
  needsOnboarding: false,
  platformDetails: 'test',
);

List<Override> _social(FakeSocialRepository repo) => [
      socialUserIdProvider.overrideWithValue('me'),
      socialRepositoryProvider.overrideWithValue(repo),
      socialBadgePollIntervalProvider.overrideWithValue(null),
      crewClockProvider.overrideWithValue(() => crewNow),
      restrictionPermissionsProvider.overrideWith((ref) async => _authorized),
      focusPolicyListProvider.overrideWith(_OnePolicy.new),
    ];

class _OnePolicy extends FocusPolicyListController {
  @override
  Future<List<FocusPolicy>> build() async => [
        FocusPolicy(
          id: 'p1',
          name: 'Deep work',
          allowedApps: const [],
          friction: FocusFrictionSettings.defaults,
          createdAt: crewNow,
          updatedAt: crewNow,
        ),
      ];
}

/// Shoots the page, then each next screen of it, up to [max] shots.
Future<void> shootPages(WidgetTester tester, String name, {int max = 5}) async {
  await shot(tester, name);
  final states = tester
      .stateList<ScrollableState>(find.byType(Scrollable))
      .where(
        (s) =>
            s.axisDirection == AxisDirection.down &&
            s.position.maxScrollExtent > 0,
      )
      .toList()
    ..sort(
      (a, b) =>
          b.position.viewportDimension.compareTo(a.position.viewportDimension),
    );
  if (states.isEmpty) return;
  final pos = states.first.position;
  for (var i = 1; i < max && pos.pixels < pos.maxScrollExtent; i++) {
    pos.jumpTo(
      (pos.pixels + pos.viewportDimension * 0.85).clamp(0, pos.maxScrollExtent),
    );
    await settle(tester);
    await shot(tester, '$name-$i');
  }
}

void main() {
  tearDownAll(() {
    final gated = auditOut == null
        ? log.where((e) => !e.contains('-x2.0')).toList()
        : log;
    expect(gated, isEmpty, reason: gated.join('\n'));
    final out = auditOut;
    if (out != null) {
      File('$out/audit-crew.log').writeAsStringSync(log.join('\n'));
    }
    // ignore: avoid_print
    print(log.join('\n'));
  });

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
          'crew $tag',
          (tester) async {
            await loadAuditFonts();
            useDevice(tester, device, textScale: scale);

            // The Crew tab with data.
            await run(tester, 'crew-tab', () async {
              await tester.pumpWidget(
                await auditScope(dark: dark, overrides: _social(fullRepo())),
              );
              await settle(tester);
              await goTo(tester, '/crew');
              await shootPages(tester, '$tag-crew-tab');
            });

            // The Crew tab with no friends.
            await run(tester, 'crew-empty', () async {
              await tester.pumpWidget(
                await auditScope(
                  dark: dark,
                  overrides: _social(FakeSocialRepository(me: crewMe)),
                ),
              );
              await settle(tester);
              await goTo(tester, '/crew');
              await shootPages(tester, '$tag-crew-empty', max: 3);
            });

            // Settings with the username row.
            await run(tester, 'settings-username', () async {
              await tester.pumpWidget(
                await auditScope(dark: dark, overrides: _social(fullRepo())),
              );
              await settle(tester);
              await goTo(tester, '/settings');
              final row = find.byKey(const Key('settings_my_card'));
              await tester.scrollUntilVisible(
                row,
                200,
                scrollable: find.byType(Scrollable).first,
              );
              // Show the section header above the row too.
              await tester.drag(
                find.byType(Scrollable).first,
                const Offset(0, 120),
              );
              await settle(tester);
              await shot(tester, '$tag-settings-username');
            });

            // The focus start card: solo, then with a crew and a stake.
            for (final (label, prefs) in [
              ('start-solo', <String, Object>{}),
              (
                'start-crew',
                <String, Object>{
                  'social.lastCrew.me': ['sam', 'ana'],
                  'social.stakeOn.me': true,
                  'social.stakeCents.me': 1000,
                  'social.stakeCharity.me': 'Red Cross',
                  'social.stakeReferee.me': 'sam',
                },
              ),
            ]) {
              await run(tester, label, () async {
                await tester.pumpWidget(
                  await auditScope(
                    dark: dark,
                    prefs: {
                      'settings_dumb_phone_onboarding_complete_v1': true,
                      ...prefs,
                    },
                    overrides: _social(fullRepo()),
                  ),
                );
                await settle(tester);
                await goTo(tester, '/focus');
                final row = find.byType(CrewRow);
                if (row.evaluate().isEmpty) {
                  await shot(tester, '$tag-$label-missing');
                  log.add('$tag-$label: no CrewRow on /focus');
                  return;
                }
                await tester.ensureVisible(row);
                await tester.pump();
                // Center the row with the photo check below it.
                await tester.drag(
                  find.byType(Scrollable).first,
                  const Offset(0, -120),
                );
                await settle(tester);
                await shot(tester, '$tag-$label');

                if (label == 'start-crew') {
                  // The crew picker with the stake section.
                  await tester.tap(find.byKey(const Key('crew_row')));
                  await settle(tester);
                  await shot(tester, '$tag-picker');
                  final sw = find.byKey(const Key('stake_switch'));
                  await tester.ensureVisible(sw);
                  await settle(tester);
                  await tester.tap(find.byKey(const Key('stake_chip_custom')));
                  await settle(tester);
                  await tester.enterText(
                    find.byKey(const Key('stake_custom_field')),
                    '150',
                  );
                  await settle(tester);
                  final scroll = tester
                      .stateList<ScrollableState>(find.byType(Scrollable))
                      .last
                      .position;
                  scroll.jumpTo(scroll.maxScrollExtent);
                  await settle(tester);
                  await shot(tester, '$tag-picker-stake');
                }
              });
            }

            // The notification primer, both variants.
            for (final variant in NotificationPrimerVariant.values) {
              final label = 'primer-${variant.name}';
              // Dispose the previous sheet before reusing the audit boundary.
              await tester.pumpWidget(const SizedBox.shrink());
              await run(tester, label, () async {
                await tester.pumpWidget(
                  await auditScope(
                    dark: dark,
                    child: themedScreen(
                      Builder(
                        builder: (context) => Scaffold(
                          appBar: AppBar(title: const Text('Crew')),
                          body: Center(
                            child: FilledButton(
                              onPressed: () => showModalBottomSheet<bool>(
                                context: context,
                                showDragHandle: true,
                                isScrollControlled: true,
                                builder: (_) =>
                                    NotificationPrimer(variant: variant),
                              ),
                              child: const Text('open'),
                            ),
                          ),
                        ),
                      ),
                      dark: dark,
                    ),
                  ),
                );
                await settle(tester);
                await tester.tap(find.widgetWithText(FilledButton,'open'));
                await settle(tester);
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
