// Renders every screen on small and large iPhones and logs layout errors.
//
// Run with UI_AUDIT_OUT=<folder> to also write screenshots.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/features/auth/auth_screen.dart';
import 'package:win_flutter/features/onboarding/onboarding_flow.dart';
import 'package:win_flutter/features/onboarding/welcome_screen.dart';

import 'audit_harness.dart';

const routes = <String>[
  '/today',
  '/tasks',
  '/all-tasks',
  '/progress',
  '/tasks/cleanup',
  '/focus',
  '/focus/policies',
  '/focus/history',
  '/crew',
  '/settings',
  '/settings/reminders',
  '/settings/rollups',
  '/settings/trackers',
  '/settings/trackers/new',
  '/settings/feedback',
  '/settings/notes',
  '/social/username',
  '/social/friends',
  '/social/alerts',
];

final log = <String>[];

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
    if (out != null) File('$out/audit.log').writeAsStringSync(log.join('\n'));
    // ignore: avoid_print
    print(log.join('\n'));
  });

  for (final device in [iphoneSe, iphoneProMax]) {
    for (final scale in [1.0, 1.5, 2.0]) {
      for (final dark in [false, true]) {
        if (dark && scale != 1.0) continue;
        final tag = '${device.name}-x$scale${dark ? '-dark' : ''}';
        testWidgets(
          'routes $tag',
          (tester) async {
            await loadAuditFonts();
            useDevice(tester, device, textScale: scale);
            for (final route in routes) {
              final name = '$tag${route.replaceAll('/', '_')}';
              final errors = await collectErrors(() async {
                await tester.pumpWidget(await auditScope(dark: dark));
                await settle(tester);
                await goTo(tester, route);
                await shot(tester, name);
                if (await scrollToEnd(tester)) await shot(tester, '$name-end');
              });
              for (final e in errors.toSet()) {
                log.add('$name: $e');
              }
            }
          },
          variant: TargetPlatformVariant.only(TargetPlatform.iOS),
        );

        final screens = <String, Widget Function()>{
          'welcome': () => const WelcomeScreen(),
          'onboarding': () => const OnboardingFlow(),
          'auth': () => const AuthScreen(),
        };
        testWidgets(
          'screens $tag',
          (tester) async {
            await loadAuditFonts();
            useDevice(tester, device, textScale: scale);
            for (final entry in screens.entries) {
              final name = '$tag-${entry.key}';
              final errors = await collectErrors(() async {
                await tester.pumpWidget(
                  await auditScope(
                    dark: dark,
                    child: themedScreen(entry.value(), dark: dark),
                  ),
                );
                await settle(tester);
                await shot(tester, name);
                if (await scrollToEnd(tester)) await shot(tester, '$name-end');
              });
              for (final e in errors.toSet()) {
                log.add('$name: $e');
              }
            }
          },
          variant: TargetPlatformVariant.only(TargetPlatform.iOS),
        );
      }
    }
  }
}
