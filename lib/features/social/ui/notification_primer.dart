import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../app/theme.dart' show sharedPreferencesProvider;
import '../../../data/social/social_providers.dart' show socialUserIdProvider;
import '../../../platform/push/push_notification_service.dart';
import '../../../ui/spacing.dart';
import '../crew_preferences.dart' show userScopedKey;

/// What the primer sheet shows (docs/CREW_V2_SPEC.md R2).
enum NotificationPrimerVariant {
  /// iOS has not asked yet. The primary button shows the system prompt.
  enable,

  /// The user said no before. The primary button opens the Settings app.
  openSettings,
}

/// The rules of the push permission primer.
///
/// - authorized (or provisional, ephemeral, unsupported): show nothing.
/// - notDetermined: the primer, then the system prompt.
/// - denied: the primer with "Open Settings".
/// - "Not now" hides the primer for [snoozeDuration] for this user.
class NotificationPrimerController {
  NotificationPrimerController({
    required PushNotificationService push,
    required SharedPreferences prefs,
    String? userId,
    DateTime Function()? clock,
  })  : _push = push,
        _prefs = prefs,
        _snoozeKey = userScopedKey(snoozeKeyBase, userId),
        _clock = clock ?? DateTime.now;

  static const String snoozeKeyBase = 'social.pushPrimerSnoozedUntil';
  static const Duration snoozeDuration = Duration(days: 3);

  final PushNotificationService _push;
  final SharedPreferences _prefs;
  final String? _snoozeKey;
  final DateTime Function() _clock;

  /// True while "Not now" is in effect.
  bool get isSnoozed {
    final key = _snoozeKey;
    if (key == null) return false;
    final until = _prefs.getInt(key);
    if (until == null) return false;
    return _clock().millisecondsSinceEpoch < until;
  }

  /// Returns the variant to show, or null for no primer. It never throws.
  Future<NotificationPrimerVariant?> variantToShow() async {
    if (isSnoozed) return null;
    final NotificationAuthStatus status;
    try {
      status = await _push.getAuthorizationStatus();
    } catch (_) {
      return null;
    }
    return switch (status) {
      NotificationAuthStatus.notDetermined => NotificationPrimerVariant.enable,
      NotificationAuthStatus.denied => NotificationPrimerVariant.openSettings,
      _ => null,
    };
  }

  /// "Not now": no primer for [snoozeDuration].
  Future<void> notNow() async {
    final key = _snoozeKey;
    if (key == null) return;
    final until = _clock().add(snoozeDuration).millisecondsSinceEpoch;
    await _prefs.setInt(key, until);
  }

  /// The primary button. Returns true if the system prompt was allowed or
  /// the Settings app opened. It never throws.
  Future<bool> accept(NotificationPrimerVariant variant) async {
    try {
      return switch (variant) {
        NotificationPrimerVariant.enable =>
          await _push.requestAlertPermission(),
        NotificationPrimerVariant.openSettings =>
          await _push.openNotificationSettings(),
      };
    } catch (_) {
      return false;
    }
  }
}

final notificationPrimerControllerProvider =
    Provider<NotificationPrimerController>((ref) {
  return NotificationPrimerController(
    push: ref.watch(pushNotificationServiceProvider),
    prefs: ref.watch(sharedPreferencesProvider),
    userId: ref.watch(socialUserIdProvider),
  );
});

/// The bottom sheet that explains why the crew needs push before iOS asks.
class NotificationPrimer extends StatelessWidget {
  const NotificationPrimer({super.key, required this.variant});

  final NotificationPrimerVariant variant;

  static bool _showing = false;

  /// Shows the primer if the push permission needs it. It never throws.
  ///
  /// It reads everything it needs from [context] before the first await.
  /// Thus the caller can close its screen or sheet right after the call.
  /// The sheet opens on the root navigator.
  static Future<void> maybeShow(BuildContext context) async {
    if (_showing || !context.mounted) return;
    final NavigatorState navigator;
    final NotificationPrimerController controller;
    try {
      navigator = Navigator.of(context, rootNavigator: true);
      controller = ProviderScope.containerOf(context, listen: false)
          .read(notificationPrimerControllerProvider);
    } catch (_) {
      return;
    }
    _showing = true;
    try {
      final variant = await controller.variantToShow();
      if (variant == null || !navigator.mounted) return;
      final overlayContext = navigator.overlay?.context;
      if (overlayContext == null || !overlayContext.mounted) return;
      final accepted = await showModalBottomSheet<bool>(
        context: overlayContext,
        useRootNavigator: true,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (_) => NotificationPrimer(variant: variant),
      );
      if (accepted == true) {
        await controller.accept(variant);
      } else {
        // "Not now", a swipe down or a tap outside.
        await controller.notNow();
      }
    } catch (_) {
      // The primer must never break the action that called it.
    } finally {
      _showing = false;
    }
  }

  /// Lets tests reset the guard after a failed test.
  @visibleForTesting
  static void resetForTest() => _showing = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final denied = variant == NotificationPrimerVariant.openSettings;

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppSpace.s24,
          0,
          AppSpace.s24,
          AppSpace.s16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: CircleAvatar(
                radius: 28,
                backgroundColor: scheme.primaryContainer,
                child: Icon(
                  Icons.notifications_active_outlined,
                  size: 28,
                  color: scheme.onPrimaryContainer,
                ),
              ),
            ),
            Gap.h16,
            Text(
              'Let your crew reach you',
              key: const Key('notification_primer_title'),
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            Gap.h8,
            Text(
              denied
                  ? 'Notifications are off for Win the Year. Turn them on in '
                      'Settings so you do not miss your crew.'
                  : 'Accountability only works if you hear from each other.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            Gap.h24,
            const _Benefit(
              icon: Icons.person_add_alt_1_outlined,
              text: 'Know when someone sends or accepts a friend request',
            ),
            Gap.h12,
            const _Benefit(
              icon: Icons.sentiment_very_dissatisfied_outlined,
              text: 'See when a crew member quits early, clown photo included',
            ),
            Gap.h12,
            const _Benefit(
              icon: Icons.celebration_outlined,
              text: 'Get the cheers and reactions from your crew',
            ),
            Gap.h24,
            FilledButton(
              key: const Key('notification_primer_enable'),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(denied ? 'Open Settings' : 'Turn on notifications'),
            ),
            Gap.h8,
            TextButton(
              key: const Key('notification_primer_not_now'),
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Not now'),
            ),
          ],
        ),
      ),
    );
  }
}

class _Benefit extends StatelessWidget {
  const _Benefit({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 22, color: theme.colorScheme.primary),
        Gap.w12,
        Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
      ],
    );
  }
}

/// Starts the primer without waiting for it. For use in action handlers.
void primeNotifications(BuildContext context) {
  unawaited(NotificationPrimer.maybeShow(context));
}
