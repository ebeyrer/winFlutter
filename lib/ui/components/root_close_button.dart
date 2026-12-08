import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

/// Returns a close button if the route has nothing below it, else null.
///
/// A screen outside the nav shell (for example, after the onboarding)
/// can be the only route. Without this button the user has no way out.
/// The button goes to Today.
Widget? rootCloseButton(BuildContext context) {
  if (Navigator.of(context).canPop()) return null;
  return IconButton(
    tooltip: 'Close',
    icon: const Icon(Icons.close),
    onPressed: () => context.go('/today'),
  );
}
