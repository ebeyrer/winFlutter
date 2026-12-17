import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/features/focus/restriction_permissions_provider.dart';
import 'package:win_flutter/features/focus/ui/focus_block_copy.dart';
import 'package:win_flutter/features/focus/ui/focus_policy_editor_screen.dart';
import 'package:win_flutter/platform/restriction_engine/restriction_engine.dart';

import '../ui_audit/audit_harness.dart';

const _authorized = RestrictionPermissions(
  isSupported: true,
  isAuthorized: true,
  needsOnboarding: false,
  platformDetails: 'test',
);

void main() {
  testWidgets('with no rules yet, the Focus button says Start focus session',
      (tester) async {
    useDevice(tester, iphoneProMax);
    await tester.pumpWidget(
      await auditScope(
        prefs: {'settings_dumb_phone_onboarding_complete_v1': true},
        overrides: [
          restrictionPermissionsProvider
              .overrideWith((ref) async => _authorized),
        ],
      ),
    );
    await settle(tester);
    await goTo(tester, '/focus');

    expect(kStartFocusSessionLabel, 'Start focus session');
    final button = find.ancestor(
      of: find.text('Start focus session'),
      matching: find.byWidgetPredicate((w) => w is FilledButton),
    );
    expect(button, findsOneWidget);
    expect(find.text('Create a policy'), findsNothing);

    // The first step of the first session is to set its rules.
    await tester.tap(button);
    await settle(tester);
    expect(find.byType(FocusPolicyEditorScreen), findsOneWidget);
  });
}
