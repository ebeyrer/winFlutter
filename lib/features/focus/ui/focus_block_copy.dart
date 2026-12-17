import 'package:flutter/foundation.dart';

import '../../../domain/focus/focus_policy.dart';

/// User-facing text that tells which apps a Focus session blocks.
///
/// The behaviour is different on each platform:
/// - iOS blocks only the apps and categories that the user picks in the
///   Screen Time picker. This one selection applies to all policies.
/// - Android blocks all apps, except this app, the allowed apps of the
///   policy, and the apps that always stay open (home screen, phone app,
///   keyboards and system UI).
/// Other platforms do not block apps.
/// The button that starts the first focus session. With no rules yet, it
/// opens the rules editor first; after save, the user is back to start.
const String kStartFocusSessionLabel = 'Start focus session';

class FocusBlockCopy {
  const FocusBlockCopy._();

  static bool get _isIOS =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// One sentence that tells what a session blocks.
  static String get whatIsBlocked {
    if (_isIOS) {
      return 'During a session, the apps that you choose in Screen Time are '
          'blocked.';
    }
    if (_isAndroid) {
      return 'During a session, all apps are blocked except your allowed '
          'apps, the home screen, the phone app and the keyboard.';
    }
    return 'App blocking works on your iPhone or Android phone.';
  }

  /// Explains what a policy is.
  static String get policyExplainer =>
      'A policy sets the rules to end a session early. $whatIsBlocked';

  /// Short subtitle for one policy in the policy list.
  static String policySubtitle(FocusPolicy policy) {
    if (_isIOS) return 'Blocks the apps that you chose';
    if (_isAndroid) {
      final n = policy.allowedApps.length;
      if (n == 0) return 'Blocks all other apps';
      return 'Blocks all apps except $n allowed app${n == 1 ? '' : 's'}';
    }
    return '${policy.allowedApps.length} allowed apps (Android only)';
  }
}
