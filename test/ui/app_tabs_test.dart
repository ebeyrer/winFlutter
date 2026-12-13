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

  test('default_order_is_today_focus_crew_tasks_settings', () {
    expect(appTabOrder, [
      AppTab.today,
      AppTab.focus,
      AppTab.crew,
      AppTab.tasks,
      AppTab.settings,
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

    // Sub-routes stay in their tab's branch.
    for (final (path, tab) in [
      ('/focus/history', AppTab.focus),
      ('/settings/notes', AppTab.settings),
      ('/tasks/cleanup', AppTab.tasks),
    ]) {
      await goTo(tester, path);
      final shell = tester.widget<StatefulNavigationShell>(
        find.byType(StatefulNavigationShell),
      );
      expect(shell.currentIndex, tab.branchIndex, reason: path);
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
