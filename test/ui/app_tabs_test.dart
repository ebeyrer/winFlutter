// The tab order comes from one list (appTabOrder). Every tab route must
// open its own branch, whatever the order is.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:win_flutter/ui/app_tabs.dart';

import '../ui_audit/audit_harness.dart';

void main() {
  test('order_has_each_tab_once', () {
    expect(appTabOrder.toSet().length, appTabOrder.length);
    expect(appTabOrder.toSet(), AppTab.values.toSet());
    for (var i = 0; i < appTabOrder.length; i++) {
      expect(appTabOrder[i].branchIndex, i);
      expect(AppTab.at(i), appTabOrder[i]);
    }
  });

  test('default_order_is_today_progress_crew', () {
    expect(appTabOrder, [
      AppTab.today,
      AppTab.progress,
      AppTab.crew,
    ]);
  });

  testWidgets('every_tab_route_opens_its_branch', (tester) async {
    useDevice(tester, iphoneProMax);
    await tester.pumpWidget(await auditScope());
    await settle(tester);

    final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(
      [
        for (final d in bar.destinations) (d as NavigationDestination).label,
      ],
      [for (final t in appTabOrder) t.label],
    );

    for (final tab in appTabOrder) {
      await goTo(tester, tab.path);
      final shell = tester.widget<StatefulNavigationShell>(
        find.byType(StatefulNavigationShell),
      );
      expect(shell.currentIndex, tab.branchIndex, reason: tab.path);
      final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(nav.selectedIndex, tab.branchIndex, reason: tab.path);
    }

    for (final path in ['/rollups', '/settings/rollups', '/tasks']) {
      await goTo(tester, path);
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        path == '/tasks' ? 0 : 1,
      );
    }
  });

  testWidgets('each avatar opens Settings and back restores the tab',
      (tester) async {
    useDevice(tester, iphoneProMax);
    await tester.pumpWidget(await auditScope());
    await settle(tester);
    for (final tab in appTabOrder) {
      await goTo(tester, tab.path);
      if (tab.path == '/today') {
        await tester.tap(find.byTooltip('Settings and more'));
        await settle(tester);
        await tester.tap(find.text('Settings'));
      } else {
        await tester.tap(find.byTooltip('Settings'));
      }
      await settle(tester);
      expect(find.text('Settings'), findsOneWidget);
      await tester.pageBack();
      await settle(tester);
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        tab.branchIndex,
      );
    }
  });
  testWidgets('tapping_a_tab_label_opens_that_tab', (tester) async {
    useDevice(tester, iphoneProMax);
    await tester.pumpWidget(await auditScope());
    await settle(tester);

    for (final tab in appTabOrder.reversed) {
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text(tab.label),
        ),
      );
      await settle(tester);
      final ctx = tester.element(find.byType(StatefulNavigationShell));
      expect(
        GoRouter.of(ctx).routeInformationProvider.value.uri.path,
        startsWith(tab.path),
      );
    }
  });
}
