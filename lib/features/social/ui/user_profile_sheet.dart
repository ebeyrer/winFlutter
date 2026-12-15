import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../app/errors.dart' show NetworkFailure, kNoConnectionMessage;
import '../../../data/social/social_models.dart';
import '../../../data/social/social_providers.dart';
import '../../../ui/spacing.dart';
import 'crew_consent_widgets.dart' show FriendSettingsTiles;
import 'notification_primer.dart';
import '../social_badge.dart';

/// The fixed reasons for a report. The user cannot type a free text.
const List<String> reportReasons = [
  'Offensive name',
  'Inappropriate photo',
  'Impersonation',
  'Spam',
  'Other',
];

/// The neutral message when the server refuses a friend request (for
/// example, the other person blocked me). It does not say why.
const String cannotAddText = "You can't add this person.";

/// Maps an error from the social repository to a short message.
///
/// [notAllowed] is the text for a refused action (code 42501).
String socialErrorMessage(
  Object error, {
  String notAllowed = 'That is not allowed.',
}) {
  if (error is PostgrestException && error.code == '42501') {
    return notAllowed;
  }
  if (NetworkFailure.matches(error)) return kNoConnectionMessage;
  return 'Something went wrong. Try again.';
}

/// A bottom sheet with a profile and the actions for it.
class UserProfileSheet extends ConsumerWidget {
  const UserProfileSheet({
    super.key,
    required this.profile,
    this.alertId,
    this.photoPath,
  });

  final Profile profile;

  /// The alert that the sheet was opened from, if any. A report then names
  /// this content (guideline 1.2), and the server keeps its photo for review.
  final String? alertId;

  /// The clown photo of [alertId], if it still exists.
  final String? photoPath;

  static Future<void> show(
    BuildContext context,
    Profile profile, {
    String? alertId,
    String? photoPath,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => UserProfileSheet(
        profile: profile,
        alertId: alertId,
        photoPath: photoPath,
      ),
    );
  }

  /// Runs one action, closes the sheet and shows a SnackBar.
  /// An exception never leaves this method.
  Future<void> _run(
    BuildContext context,
    WidgetRef ref,
    Future<void> Function() action,
    String done, {
    bool askPushPermission = false,
    String? notAllowed,
  }) async {
    // Capture everything before the await. The sheet can close meanwhile.
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    final container = ProviderScope.containerOf(context);
    String message;
    try {
      await action();
      message = done;
      // R2: ask for push in context. The primer opens on the root navigator,
      // so it stays when this sheet closes.
      if (askPushPermission && context.mounted) primeNotifications(context);
    } catch (e) {
      message = notAllowed == null
          ? socialErrorMessage(e)
          : socialErrorMessage(e, notAllowed: notAllowed);
    }
    container.invalidate(friendEdgesProvider);
    // An answered request no longer waits: the Crew tab badge drops now,
    // not at the next refresh.
    _refreshBadge(container);
    // Close only this sheet, and only if it is still open.
    if (route != null && route.isActive) {
      if (route.isCurrent) {
        navigator.pop();
      } else {
        navigator.removeRoute(route);
      }
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// F20: removing a friend asks first. It also ends the shared streak.
  Future<void> _confirmRemove(BuildContext context, WidgetRef ref) async {
    final repo = ref.read(socialRepositoryProvider);
    if (repo == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove ${profile.label}?'),
        content: const Text(
          'You leave each other\'s crews and your crew streak ends. '
          'You can add each other again later.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('confirm_remove_friend'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    await _run(
      context,
      ref,
      () => repo.removeFriend(profile.userId),
      'Friend removed.',
    );
  }

  Future<void> _confirmBlock(BuildContext context, WidgetRef ref) async {
    final repo = ref.read(socialRepositoryProvider);
    if (repo == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Block ${profile.label}?'),
        content: const Text(
          'You will not see each other. This also removes the friendship.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Block'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    await _run(
      context,
      ref,
      () => repo.block(profile.userId),
      'Blocked ${profile.label}.',
    );
  }

  Future<void> _pickReport(BuildContext context, WidgetRef ref) async {
    final repo = ref.read(socialRepositoryProvider);
    if (repo == null) return;
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Report this user'),
        children: [
          for (final r in reportReasons)
            SimpleDialogOption(
              onPressed: () => Navigator.of(ctx).pop(r),
              child: Text(r),
            ),
        ],
      ),
    );
    if (reason == null || !context.mounted) return;
    await _run(
      context,
      ref,
      () => repo.report(
            profile.userId,
            reason,
            alertId: alertId,
            photoPath: photoPath,
          ),
      'Thanks. We got your report.',
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final repo = ref.watch(socialRepositoryProvider);
    final edges = ref.watch(friendEdgesProvider).value ?? const [];
    FriendEdge? edge;
    for (final e in edges) {
      if (e.other.userId == profile.userId) {
        edge = e;
        break;
      }
    }
    final current = edge;

    final Widget primary;
    if (current == null) {
      primary = FilledButton(
        onPressed: repo == null
            ? null
            : () => _run(
                  context,
                  ref,
                  () => repo.sendRequest(profile.userId),
                  'Request sent.',
                  askPushPermission: true,
                  notAllowed: cannotAddText,
                ),
        child: const Text('Add friend'),
      );
    } else if (current.status == FriendStatus.accepted) {
      primary = OutlinedButton(
        onPressed: repo == null ? null : () => _confirmRemove(context, ref),
        child: const Text('Remove friend'),
      );
    } else if (current.incoming) {
      primary = FilledButton(
        onPressed: repo == null
            ? null
            : () => _run(
                  context,
                  ref,
                  () => repo.respond(current.id, accept: true),
                  'Request accepted.',
                  askPushPermission: true,
                ),
        child: const Text('Accept'),
      );
    } else {
      primary = const FilledButton(onPressed: null, child: Text('Requested'));
    }

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpace.s16,
          0,
          AppSpace.s16,
          AppSpace.s16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              profile.label,
              style: theme.textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            // F27: with no display name the label is already the handle.
            if (profile.handleLine case final handle?)
              Text(
                handle,
                style: theme.textTheme.bodyMedium,
                textAlign: TextAlign.center,
              ),
            Gap.h16,
            primary,
            // R24: per-friend settings, for an accepted friend only.
            if (current != null && current.status == FriendStatus.accepted) ...[
              Gap.h8,
              FriendSettingsTiles(friend: profile),
            ],
            Gap.h8,
            OutlinedButton(
              onPressed:
                  repo == null ? null : () => _confirmBlock(context, ref),
              child: const Text('Block'),
            ),
            Gap.h8,
            TextButton(
              onPressed: repo == null ? null : () => _pickReport(context, ref),
              child: const Text('Report'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Drops the Crew tab badge now. The container can be gone if the app closed
/// during the action: then there is no badge to update.
void _refreshBadge(ProviderContainer container) {
  try {
    unawaited(container.read(socialBadgeCountsProvider.notifier).refresh());
  } on StateError catch (_) {
    // Disposed container.
  }
}
