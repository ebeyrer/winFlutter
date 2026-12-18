import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/features/today/dashboard/dashboard_layout_controller.dart';
import 'package:win_flutter/features/today/dashboard/dashboard_section_id.dart';

void main() {
  test('a new install shows Must-Wins directly after the date', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final c = DashboardLayoutController(prefs: prefs);
    addTearDown(c.dispose);

    expect(c.state, const [
      DashboardSectionId.date,
      DashboardSectionId.mustWins,
      DashboardSectionId.niceToDo,
      DashboardSectionId.habits,
      DashboardSectionId.reflection,
      DashboardSectionId.quickAdd,
      DashboardSectionId.focus,
      DashboardSectionId.trackers,
    ]);
  });

  test('a v1 order is replaced by the new default order', () async {
    SharedPreferences.setMockInitialValues({
      'today_dashboard_section_order_v1': [
        'date',
        'focus',
        'quickAdd',
        'mustWins',
        'trackers',
        'reflection',
      ],
    });
    final prefs = await SharedPreferences.getInstance();
    final c = DashboardLayoutController(prefs: prefs);
    addTearDown(c.dispose);

    expect(c.state, DashboardSectionId.defaultOrder);
    expect(prefs.getStringList('today_dashboard_section_order_v1'), isNull);
  });

  test('a saved v2 order keeps its order and gets missing sections', () async {
    SharedPreferences.setMockInitialValues({
      'today_dashboard_section_order_v2': [
        'reflection',
        'mustWins',
        'date',
        'focus',
        'quickAdd',
        'unknown_section',
      ],
    });
    final prefs = await SharedPreferences.getInstance();
    final c = DashboardLayoutController(prefs: prefs);
    addTearDown(c.dispose);

    expect(c.state, const [
      DashboardSectionId.reflection,
      DashboardSectionId.mustWins,
      DashboardSectionId.niceToDo,
      DashboardSectionId.habits,
      DashboardSectionId.date,
      DashboardSectionId.focus,
      DashboardSectionId.trackers,
      DashboardSectionId.quickAdd,
    ]);
    expect(
      prefs.getStringList('today_dashboard_section_order_v2'),
      contains('niceToDo'),
    );
  });
}
