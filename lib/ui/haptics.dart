import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Haptic feedback for the design system.
///
/// - [selection]: segments, toggles, tabs and chips.
/// - [light]: a task is done.
/// - [medium]: a day is won.
///
/// On web and desktop, the calls do nothing.
abstract final class Haptics {
  static bool get _enabled =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  static void selection() {
    if (_enabled) HapticFeedback.selectionClick();
  }

  static void light() {
    if (_enabled) HapticFeedback.lightImpact();
  }

  static void medium() {
    if (_enabled) HapticFeedback.mediumImpact();
  }
}
