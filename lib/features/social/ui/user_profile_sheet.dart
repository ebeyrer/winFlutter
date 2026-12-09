import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../data/social/social_models.dart';
import '../../../data/social/social_providers.dart';
import '../../../platform/push/push_notification_service.dart';
import '../../../ui/spacing.dart';

/// The fixed reasons for a report. The user cannot type a free text.
const List<String> reportReasons = [
  'Offensive name',
  'Inappropriate photo',
  'Impersonation',
  'Spam',
  'Other',
];

/// Maps an error from the social repository to a short message.
String socialErrorMessage(Object error) {
  if (error is PostgrestException && error.code == '42501') {
    return 'That is not allowed.';
  }
  if (error is SocketException) {
    return 'No connection. Try again.';
  }
  return 'Something went wrong. Try again.';
}

/// A bottom sheet with a profile and the actions for it.
class UserProfileSheet extends ConsumerWidget {
  const UserProfileSheet({super.key, required this.profile});

  final Profile profile;

  static Future<void> show(BuildContext context, Profile profile) {
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => UserProfileSheet(profile: profile),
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
      if (askPushPermission) {
        // A failure here must not break the action.
        try {
          unawaited(
            container
                .read(pushNotificationServiceProvider)
                .requestAlertPermission(),
          );
        } catch (_) {}
      }
    } catch (e) {
      message = socialErrorMessage(e);
    }
    container.invalidate(friendEdgesProvider);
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
      () => repo.report(profile.userId, reason),
      'Thanks. We got your report.',
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final repo = ref.watch(socialRepositoryProvider);
    final edges = ref.watch(friendEdgesProvider).valueOrNull ?? const [];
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
                ),
        child: const Text('Add friend'),
      );
    } else if (current.status == FriendStatus.accepted) {
      primary = OutlinedButton(
        onPressed: repo == null
            ? null
            : () => _run(
                  context,
                  ref,
                  () => repo.removeFriend(profile.userId),
                  'Friend removed.',
                ),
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
            Text(
              '@${profile.username}',
              style: theme.textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
            Gap.h16,
            primary,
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
