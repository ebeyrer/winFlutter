import 'package:win_flutter/features/today/today_models.dart';
import 'package:win_flutter/utils/ymd_utils.dart';

/// Returns the prefs key and JSON of one local day with [tasks].
///
/// Each task is (title, type, completed).
MapEntry<String, Object> demoDay(
  DateTime date,
  List<(String, TodayTaskType, bool)> tasks,
) {
  final ymd = formatYmd(date);
  final day = TodayDayData(
    ymd: ymd,
    tasks: [
      for (var i = 0; i < tasks.length; i++)
        TodayTask(
          id: '$ymd-$i',
          title: tasks[i].$1,
          type: tasks[i].$2,
          date: ymd,
          completed: tasks[i].$3,
          inProgress: false,
          createdAt: DateTime.fromMillisecondsSinceEpoch(i + 1),
        ),
    ],
    habits: const [],
    reflection: '',
    focusModeEnabled: false,
    focusTaskId: null,
    activeTimebox: null,
  );
  return MapEntry('today_day_$ymd', day.toJsonString());
}
