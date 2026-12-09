import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/app/theme.dart';
import 'package:win_flutter/features/focus/focus_providers.dart';
import 'package:win_flutter/features/focus/restriction_permissions_provider.dart';
import 'package:win_flutter/features/focus/ui/dumb_phone_onboarding_flow.dart';
import 'package:win_flutter/platform/restriction_engine/restriction_engine.dart';

const _perms = RestrictionPermissions(
  isSupported: true,
  isAuthorized: false,
  needsOnboarding: true,
  platformDetails: 'test',
);

class _PickerEngine extends Fake implements RestrictionEngine {
  int pickerOpened = 0;

  @override
  Future<void> configureApps() async => pickerOpened++;
}

/// The flow shows inside the nav shell, so a 64 pt nav bar is below it.
Widget _app({
  RestrictionPermissions perms = _perms,
  bool? showAppPickerStep,
  RestrictionEngine? engine,
}) {
  return ProviderScope(
    overrides: [
      restrictionPermissionsProvider.overrideWith((ref) async => perms),
      if (engine != null) restrictionEngineProvider.overrideWithValue(engine),
    ],
    child: MaterialApp(
      theme: themeFor(AppThemeMode.slate, Brightness.light),
      home: Scaffold(
        body: DumbPhoneOnboardingFlow(
          initialPermissions: perms,
          showAppPickerStep: showAppPickerStep,
        ),
        bottomNavigationBar: const SizedBox(height: 64),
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

  testWidgets('the choose apps step opens the app picker', (tester) async {
    const granted = RestrictionPermissions(
      isSupported: true,
      isAuthorized: true,
      needsOnboarding: false,
      platformDetails: 'test',
    );
    final engine = _PickerEngine();
    await tester.pumpWidget(
      _app(perms: granted, showAppPickerStep: true, engine: engine),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 of 4'), findsOneWidget);

    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(find.text('3 of 4'), findsOneWidget);
    await tester.tap(find.text('Choose apps to block').last);
    await tester.pumpAndSettle();
    expect(engine.pickerOpened, 1);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Apps to block chosen'), findsOneWidget);
  });
}
