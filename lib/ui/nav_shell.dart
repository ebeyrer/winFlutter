import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../app/theme.dart';
import '../app/user_settings.dart';
import 'components/corner_nav_bubble_bar.dart';
import 'haptics.dart';
import 'spacing.dart';

class NavShell extends ConsumerWidget {
  const NavShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;
  static const double navBarHeight = 64;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(userSettingsControllerProvider);
    final oneHandEnabled = settings.oneHandModeEnabled;
    final hand = settings.oneHandModeHand;

    const destinations = [
      CornerNavBubbleDestination(icon: Icons.today, label: 'Today'),
      CornerNavBubbleDestination(
        icon: Icons.check_circle_outline,
        label: 'Tasks',
      ),
      CornerNavBubbleDestination(icon: Icons.lock_outline, label: 'Focus'),
      CornerNavBubbleDestination(icon: Icons.settings, label: 'Settings'),
    ];

    return Scaffold(
      body: oneHandEnabled
          ? Stack(
              children: [
                navigationShell,
                SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpace.s8),
                    child: AnimatedAlign(
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      alignment: hand == OneHandModeHand.left
                          ? Alignment.bottomLeft
                          : Alignment.bottomRight,
                      child: CornerNavBubbleBar(
                        destinations: destinations,
                        selectedIndex: navigationShell.currentIndex,
                        corner: hand == OneHandModeHand.left
                            ? Corner.bottomLeft
                            : Corner.bottomRight,
                        onSelected: (index) {
                          navigationShell.goBranch(
                            index,
                            initialLocation:
                                index == navigationShell.currentIndex,
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ],
            )
          : navigationShell,
      bottomNavigationBar: oneHandEnabled
          ? null
          : DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: AppTokens.of(context).hairline),
                ),
              ),
              child: NavigationBar(
                height: navBarHeight,
                selectedIndex: navigationShell.currentIndex,
                destinations: const [
                  NavigationDestination(
                    icon: Icon(Icons.today_outlined),
                    selectedIcon: Icon(Icons.today),
                    label: 'Today',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.check_circle_outline),
                    selectedIcon: Icon(Icons.check_circle),
                    label: 'Tasks',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.lock_outline),
                    selectedIcon: Icon(Icons.lock),
                    label: 'Focus',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.settings_outlined),
                    selectedIcon: Icon(Icons.settings),
                    label: 'Settings',
                  ),
                ],
                onDestinationSelected: (index) {
                  if (index != navigationShell.currentIndex) {
                    Haptics.selection();
                  }
                  navigationShell.goBranch(
                    index,
                    initialLocation: index == navigationShell.currentIndex,
                  );
                },
              ),
            ),
    );
  }
}
