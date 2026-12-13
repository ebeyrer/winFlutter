import 'package:flutter/material.dart';

/// The bottom-nav tabs of the app.
enum AppTab {
  today('/today', 'Today', Icons.today_outlined, Icons.today),
  tasks('/tasks', 'Tasks', Icons.check_circle_outline, Icons.check_circle),
  focus('/focus', 'Focus', Icons.lock_outline, Icons.lock),
  crew('/crew', 'Crew', Icons.groups_outlined, Icons.groups),
  settings('/settings', 'Settings', Icons.settings_outlined, Icons.settings);

  const AppTab(this.path, this.label, this.icon, this.selectedIcon);

  /// The root route of the tab.
  final String path;
  final String label;
  final IconData icon;
  final IconData selectedIcon;

  /// The index of this tab's StatefulShellBranch under [appTabOrder].
  int get branchIndex => appTabOrder.indexOf(this);

  /// The tab at branch [index].
  static AppTab at(int index) => appTabOrder[index];
}

/// THE tab order. The router builds its shell branches in this order and
/// every nav bar (bottom bar, one-hand bubble, desktop sidebar) shows the
/// tabs in this order. Change the order here only; no code uses numeric
/// branch indexes.
const List<AppTab> appTabOrder = [
  AppTab.today,
  AppTab.focus,
  AppTab.crew,
  AppTab.tasks,
  AppTab.settings,
];
