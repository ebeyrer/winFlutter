import '../../domain/tasks/task.dart';

class PlanItem {
  PlanItem(this.title, {this.existing, this.mustWin = false});

  final String title;
  final Task? existing;
  bool mustWin;
  TaskType get type => mustWin ? TaskType.mustWin : TaskType.niceToDo;
}

String _key(String title) => title.trim().toLowerCase();

/// Draft changes only. Today's tasks stay in place for scoring and history.
class ReviewPlan {
  ReviewPlan(List<Task> today, List<Task> tomorrow) {
    for (final task in tomorrow.where((t) => !t.isDeleted)) {
      items.add(
        PlanItem(
          task.title,
          existing: task,
          mustWin: task.type == TaskType.mustWin,
        ),
      );
    }
    final seen = items.map((i) => _key(i.title)).toSet();
    for (final task in today) {
      if (!task.isDeleted && !task.completed && seen.add(_key(task.title))) {
        unfinished.add(task);
      }
    }
    carryAll();
  }

  final items = <PlanItem>[];
  final unfinished = <Task>[];
  final carried = <String, PlanItem>{};
  int get count => items.where((item) => item.mustWin).length;
  bool get valid => count >= 1 && count <= 3;

  void carryAll() {
    for (final task in unfinished) {
      if (carried.containsKey(task.id)) continue;
      final added =
          items.where((i) => _key(i.title) == _key(task.title)).firstOrNull;
      if (added != null) {
        carried[task.id] = added;
        continue;
      }
      final item = PlanItem(
        task.title,
        mustWin: task.type == TaskType.mustWin && count < 3,
      );
      carried[task.id] = item;
      items.add(item);
    }
  }

  void remove(PlanItem item) {
    carried.removeWhere((id, value) => value == item);
    items.remove(item);
  }

  void dropAll() {
    items.removeWhere(carried.containsValue);
    carried.clear();
  }

  String? add(String title) {
    if (title.trim().isEmpty) return 'Enter a Must-Win.';
    if (count >= 3) return 'Uncheck a Must-Win to make room.';
    if (items.any((item) => _key(item.title) == _key(title))) {
      return 'Already on tomorrow’s list.';
    }
    items.add(PlanItem(title.trim(), mustWin: true));
    return null;
  }
}
