import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/app/theme.dart';
import 'package:win_flutter/features/focus/restriction_permissions_provider.dart';
import 'package:win_flutter/features/focus/ui/dumb_phone_onboarding_flow.dart';
import 'package:win_flutter/platform/restriction_engine/restriction_engine.dart';

const _perms = RestrictionPermissions(
  isSupported: true,
  isAuthorized: false,
  needsOnboarding: true,
  platformDetails: 'test',
);

/// The flow shows inside the nav shell, so a 64 pt nav bar is below it.
Widget _app() {
  return ProviderScope(
    overrides: [
      restrictionPermissionsProvider.overrideWith((ref) async => _perms),
    ],
    child: MaterialApp(
      theme: themeFor(AppThemeMode.slate, Brightness.light),
      home: const Scaffold(
        body: DumbPhoneOnboardingFlow(initialPermissions: _perms),
        bottomNavigationBar: SizedBox(height: 64),
      ),
    ),
  );
}

void main() {
  for (final scale in [1.0, 1.3]) {
    testWidgets(
        'Get started shows without a scroll on iPhone SE (text scale $scale)',
        (tester) async {
      // iPhone SE (3rd generation): 375 x 667 pt.
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await tester.pumpWidget(_app());
      await tester.pumpAndSettle();

      final cta = find.text('Get started');
      expect(cta, findsOneWidget);
      final rect = tester.getRect(cta);
      expect(rect.bottom, lessThanOrEqualTo(667 - 64));
      expect(tester.takeException(), isNull);
    });
  }
}
