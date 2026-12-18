import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../app/theme.dart';
import '../app/user_settings.dart';
import '../features/social/social_badge.dart';
import '../features/social/ui/crew_screen.dart';
import 'app_tabs.dart';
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

    // R6: the Crew tab shows the count of things that wait for the user.
    final crewBadge = ref.watch(socialBadgeCountsProvider).value?.total ?? 0;
    int badgeFor(AppTab tab) => tab == AppTab.crew ? crewBadge : 0;

    final destinations = [
      for (final tab in appTabOrder)
        CornerNavBubbleDestination(
          icon: tab.selectedIcon,
          label: tab.label,
          badgeCount: badgeFor(tab),
        ),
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
                          _onTabOpened(ref, index);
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
                color: AppTokens.of(context).card,
                border: Border(
                  top: BorderSide(color: AppTokens.of(context).hairline),
                ),
              ),
              child: Center(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: NavigationBar(
                    height: navBarHeight,
                    selectedIndex: navigationShell.currentIndex,
                    destinations: [
                      for (final tab in appTabOrder)
                        NavigationDestination(
                          icon: _withBadge(Icon(tab.icon), badgeFor(tab)),
                          selectedIcon:
                              _withBadge(Icon(tab.selectedIcon), badgeFor(tab)),
                          label: tab.label,
                        ),
                    ],
                    onDestinationSelected: (index) {
                      if (index != navigationShell.currentIndex) {
                        Haptics.selection();
                      }
                      _onTabOpened(ref, index);
                      navigationShell.goBranch(
                        index,
                        initialLocation: index == navigationShell.currentIndex,
                      );
                    },
                  ),
                ),
              ),
            ),
    );
  }

  /// The Crew tab marks the alerts as seen and loads fresh data.
  static void _onTabOpened(WidgetRef ref, int index) {
    if (AppTab.at(index) == AppTab.crew) CrewScreen.onOpened(ref);
  }

  static Widget _withBadge(Widget icon, int count) {
    if (count <= 0) return icon;
    return Badge(
      label: Text(count > 99 ? '99+' : '$count'),
      child: icon,
    );
  }
}
