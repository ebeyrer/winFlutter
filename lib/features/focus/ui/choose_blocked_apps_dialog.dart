import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../focus_providers.dart';

/// Tells the user that no apps are chosen to block, and offers the picker.
///
/// Returns true if the user opened the app picker.
Future<bool> showChooseBlockedAppsDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  final choose = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.apps),
          title: const Text('Choose apps to block'),
          content: const Text(
            'Focus blocks the apps that you choose in Screen Time. '
            'You have not chosen any apps yet. '
            'Choose them now, then start the session again.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Not now'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Choose apps'),
            ),
          ],
        ),
      ) ??
      false;
  if (!choose) return false;
  await ref.read(restrictionEngineProvider).configureApps();
  return true;
}
