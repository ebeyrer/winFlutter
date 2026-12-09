import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../app/theme.dart' show sharedPreferencesProvider;
import 'dashboard_section_id.dart';

final dashboardLayoutControllerProvider = StateNotifierProvider<
    DashboardLayoutController, List<DashboardSectionId>>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return DashboardLayoutController(prefs: prefs);
});

class DashboardLayoutController extends StateNotifier<List<DashboardSectionId>> {
  DashboardLayoutController({
    required SharedPreferences prefs,
  })  : _prefs = prefs,
        super(_loadMerged(prefs)) {
    // Ensure we persist a merged layout once (future-proof for newly added sections).
    // This is synchronous SharedPreferences, so it's safe to do here.
    _save(state);
    _prefs.remove(_kLegacyOrderKeyV1);
  }

  final SharedPreferences _prefs;

  static const String _kLegacyOrderKeyV1 = 'today_dashboard_section_order_v1';

  /// v2 puts Must-Wins first and adds Nice-to-Do. A v1 order put Focus and
  /// Quick add above Must-Wins, so the controller does not read it. Users
  /// with a v1 order get the new default order one time.
  static const String _kOrderKey = 'today_dashboard_section_order_v2';

  List<DashboardSectionId> get orderedSections => state;

  void onReorder(int oldIndex, int newIndex) {
    final current = [...state];
    if (oldIndex < 0 || oldIndex >= current.length) return;

    var target = newIndex;
    // ReorderableListView's newIndex is the "insertion index" after removing
    // the old item, so when moving down we must adjust.
    if (target > oldIndex) target -= 1;
    if (target < 0) target = 0;
    if (target > current.length - 1) target = current.length - 1;

    final item = current.removeAt(oldIndex);
    current.insert(target, item);
    state = current;
    _save(state);
  }

  void resetToDefault() {
    state = [...DashboardSectionId.defaultOrder];
    _save(state);
  }

  static List<DashboardSectionId> _loadMerged(SharedPreferences prefs) {
    final stored = prefs.getStringList(_kOrderKey) ?? const <String>[];
    final ids = <DashboardSectionId>[];

    final seen = <DashboardSectionId>{};
    const hidden = DashboardSectionId.hiddenSectionIds;
    for (final raw in stored) {
      final id = DashboardSectionId.tryParse(raw);
      if (id == null) continue;
      if (hidden.contains(id)) continue;
      if (seen.contains(id)) continue;
      seen.add(id);
      ids.add(id);
    }

    // Add each missing visible section. Put it after the section that comes
    // before it in the default order. If that section is not present, put it
    // at the end.
    const defaults = DashboardSectionId.defaultOrder;
    for (var i = 0; i < defaults.length; i++) {
      final id = defaults[i];
      if (hidden.contains(id)) continue;
      if (seen.contains(id)) continue;
      var insertAt = ids.length;
      for (var j = i - 1; j >= 0; j--) {
        final prevIndex = ids.indexOf(defaults[j]);
        if (prevIndex >= 0) {
          insertAt = prevIndex + 1;
          break;
        }
      }
      ids.insert(insertAt, id);
      seen.add(id);
    }

    return ids;
  }

  void _save(List<DashboardSectionId> order) {
    _prefs.setStringList(_kOrderKey, [for (final id in order) id.name]);
  }
}

