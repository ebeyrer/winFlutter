import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/today/today_controller.dart';
import '../../utils/calendar_day_provider.dart';
import '../../features/today/today_models.dart';
import '../../ui/responsive.dart';
import 'dock_badge_service.dart';

/// A provider that should be watched to keep the dock badge in sync.
///
/// Call this from a widget that's always mounted (like the app shell).
final dockBadgeSyncProvider = Provider<void>((ref) {
  // Only run on macOS.
  if (!isMacOS) return;

  // Get today's YMD.
  final ymd = ref.watch(calendarDayProvider);

  // Watch today's tasks and update badge when they change.
  final todayData = ref.watch(todayControllerProvider(ymd));
  final incompleteMustWins = todayData.tasks
      .where(
        (t) => t.type == TodayTaskType.mustWin && !t.completed && !t.isDeleted,
      )
      .length;

  // Update the badge.
  DockBadgeService.instance.setBadgeCount(incompleteMustWins);
});
