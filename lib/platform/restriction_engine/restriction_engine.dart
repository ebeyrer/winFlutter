import '../../domain/focus/app_identifier.dart';
import '../../domain/focus/focus_friction.dart';

class RestrictionPermissions {
  const RestrictionPermissions({
    required this.isSupported,
    required this.isAuthorized,
    required this.needsOnboarding,
    required this.platformDetails,
  });

  final bool isSupported;
  final bool isAuthorized;
  final bool needsOnboarding;
  final String platformDetails;
}

/// The user has not chosen any apps to block, so a session cannot start.
///
/// iOS throws this when the Screen Time app selection is empty. The UI
/// tells the user to open the app picker.
class NoBlockedAppsSelectedException implements Exception {
  const NoBlockedAppsSelectedException();

  static const String userMessage =
      'Choose the apps to block before you start a session.';

  @override
  String toString() => 'NoBlockedAppsSelectedException: $userMessage';
}

/// Abstraction over platform restrictions enforcement.
///
/// iOS: Screen Time APIs (FamilyControls / ManagedSettings / DeviceActivity)
/// Android: AccessibilityService + blocking screen
abstract class RestrictionEngine {
  Future<RestrictionPermissions> getPermissions();
  Future<void> requestPermissions();

  /// Optional: configure platform-native app selection for restrictions.
  ///
  /// iOS requires a native picker (FamilyControls) to produce the tokens needed to
  /// apply Screen Time shields. On Android this is a no-op.
  Future<void> configureApps();

  /// Optional: sync data used by iOS custom Screen Time shields.
  ///
  /// iOS shield extensions run out-of-process and can only read local shared
  /// storage (App Group). This allows Flutter to push the current session/task
  /// headline content to the native layer.
  ///
  /// On non-iOS platforms this should be a no-op.
  Future<void> syncShieldConfig({
    required String? topTaskTitle,
    required DateTime? sessionEndsAt,
    required bool isSessionActive,
  });

  /// Apply restrictions for the duration of the current session.
  ///
  /// The product model is allowlist-based (allowed apps), plus friction settings
  /// which are used for early-exit UX.
  Future<void> startSession({
    required DateTime endsAt,
    required List<AppIdentifier> allowedApps,
    required FocusFrictionSettings friction,
  });

  /// Clear all restrictions applied by `startSession`.
  Future<void> endSession();

  /// Optional: record a short emergency exception window.
  Future<void> startEmergencyException({required Duration duration});

  /// Optional: inform the native layer that the current session should require
  /// an NFC card scan to end early.
  ///
  /// Android uses this to disable any native early-exit controls in the blocking
  /// screen when cardRequired is ON (no bypass).
  Future<void> setCardRequired({required bool required});
}
