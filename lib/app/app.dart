import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'router.dart';
import '../ui/desktop_nav_shell.dart';
import '../ui/responsive.dart';
import 'theme.dart';
import '../platform/notifications/notification_service.dart';
import '../platform/deep_link/deep_link_handler.dart';
import '../features/opener/app_opener.dart';
import '../ui/dismiss_keyboard_on_tap.dart';

class AppRoot extends ConsumerWidget {
  const AppRoot({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    final themeSettings = ref.watch(themeControllerProvider);

    // Consume pending deep links from notification taps once the router exists.
    ref.listen<String?>(pendingNotificationRouteProvider, (prev, next) {
      if (next == null || next.trim().isEmpty) return;
      router.go(next);
      ref.read(pendingNotificationRouteProvider.notifier).state = null;
    });

    // Consume pending deep links from wintheyear:// URL scheme (iOS shield).
    ref.listen<String?>(pendingDeepLinkRouteProvider, (prev, next) {
      if (next == null || next.trim().isEmpty) return;
      router.go(next);
      ref.read(pendingDeepLinkRouteProvider.notifier).state = null;
    });

    // A cold start tap sets the route before this widget exists. The listener
    // above sees only later changes, so read the current value once after the
    // first frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!context.mounted) return;
      final notification = ref.read(pendingNotificationRouteProvider);
      if (notification != null && notification.trim().isNotEmpty) {
        ref.read(pendingNotificationRouteProvider.notifier).state = null;
        router.go(notification);
      }
      final pending = ref.read(pendingDeepLinkRouteProvider);
      if (pending == null || pending.trim().isEmpty) return;
      ref.read(pendingDeepLinkRouteProvider.notifier).state = null;
      router.go(pending);
    });

    return MaterialApp.router(
      title: 'Win the Year',
      theme: themeFor(themeSettings.palette, Brightness.light),
      darkTheme: themeFor(themeSettings.palette, Brightness.dark),
      themeMode: themeSettings.themeMode,
      routerConfig: router,
      builder: (context, child) => AppOpener(
        child: DismissKeyboardOnTap(
          child: supportsKeyboardShortcuts && child != null
              ? DesktopShortcuts(router: router, child: child)
              : child ?? const SizedBox.shrink(),
        ),
      ),
    );
  }
}
