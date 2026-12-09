import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/domain/focus/app_identifier.dart';
import 'package:win_flutter/domain/focus/focus_friction.dart';
import 'package:win_flutter/domain/focus/focus_policy.dart';
import 'package:win_flutter/features/focus/ui/focus_block_copy.dart';

FocusPolicy _policy(int allowed) => FocusPolicy(
      id: 'p1',
      name: 'Deep work',
      allowedApps: [
        for (var i = 0; i < allowed; i++)
          AppIdentifier(platform: AppPlatform.android, id: 'app.$i'),
      ],
      friction: FocusFrictionSettings.defaults,
    );

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('iOS copy says that the chosen apps are blocked', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(FocusBlockCopy.whatIsBlocked, contains('apps that you choose'));
    expect(FocusBlockCopy.policySubtitle(_policy(0)),
        'Blocks the apps that you chose');
    expect(FocusBlockCopy.policyExplainer, isNot(contains('allowed')));
  });

  test('Android copy says that all other apps are blocked', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(FocusBlockCopy.whatIsBlocked, contains('all apps are blocked except'));
    expect(FocusBlockCopy.whatIsBlocked, contains('home screen'));
    expect(FocusBlockCopy.policySubtitle(_policy(0)), 'Blocks all other apps');
    expect(FocusBlockCopy.policySubtitle(_policy(1)),
        'Blocks all apps except 1 allowed app');
    expect(FocusBlockCopy.policySubtitle(_policy(3)),
        'Blocks all apps except 3 allowed apps');
  });
}
