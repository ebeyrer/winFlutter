import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:win_flutter/data/tasks/supabase_task_details_repository.dart';
import 'package:win_flutter/data/tasks/task_details_models.dart';
import 'package:win_flutter/data/tasks/tasks_schema.dart';
import 'package:win_flutter/data/tasks/tasks_schema_detector.dart';

class _FakeProbe implements TasksSchemaProbe {
  _FakeProbe(this._columns);

  final Map<String, bool> _columns;
  final List<String> probed = [];

  @override
  Future<bool> hasColumn(String columnName) async {
    probed.add(columnName);
    return _columns[columnName] ?? false;
  }
}

const _noEstimate = TasksSchema(
  hasDetails: true,
  hasGoalDate: true,
  hasInProgress: true,
  hasStarterStep: true,
  hasEstimatedMinutes: false,
);

void main() {
  final client = SupabaseClient('http://localhost', 'anon');

  group('canonical estimate column', () {
    test('detect() probes tasks.estimated_minutes, not estimate_minutes',
        () async {
      final probe = _FakeProbe({'estimated_minutes': true});
      final schema = await TasksSchemaDetector.detect(client, probe: probe);
      expect(probe.probed, contains('estimated_minutes'));
      expect(probe.probed, isNot(contains('estimate_minutes')));
      expect(schema.hasEstimatedMinutes, isTrue);
    });

    test('the full schema has the estimate', () {
      expect(TasksSchema.full.hasEstimatedMinutes, isTrue);
      expect(TasksSchema.full.taskSelectColumns, contains('estimated_minutes'));
    });

    test('Task Details reads the estimate from estimated_minutes', () {
      final details = TaskDetails.fromDbJson('t1', {
        'estimated_minutes': 25,
        'estimate_minutes': 99,
      });
      expect(details.estimateMinutes, 25);
    });
  });

  group('filterUpdatePatch with estimated_minutes', () {
    test('keeps the estimate when the column exists', () {
      final filtered = TasksSchema.full.filterUpdatePatch(
        {'estimated_minutes': 30},
        attemptedGoalDate: false,
        attemptedInProgress: false,
        attemptedEstimate: true,
      );
      expect(filtered['estimated_minutes'], 30);
    });

    test('throws if the estimate is attempted but missing', () {
      expect(
        () => _noEstimate.filterUpdatePatch(
          {'estimated_minutes': 30},
          attemptedGoalDate: false,
          attemptedInProgress: false,
          attemptedEstimate: true,
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('tasks.estimated_minutes'),
              contains('20261217000002_task_estimated_minutes_canonical.sql'),
            ),
          ),
        ),
      );
    });

    test('removes the estimate silently when not attempted', () {
      final filtered = _noEstimate.filterUpdatePatch(
        {'title': 't', 'estimated_minutes': 30},
        attemptedGoalDate: false,
        attemptedInProgress: false,
      );
      expect(filtered.keys, ['title']);
    });
  });

  group('taskEstimateForDb', () {
    test('keeps 1 to 1440', () {
      expect(taskEstimateForDb(1), 1);
      expect(taskEstimateForDb(45), 45);
      expect(taskEstimateForDb(1440), 1440);
    });

    test('0 or less is no estimate', () {
      expect(taskEstimateForDb(0), isNull);
      expect(taskEstimateForDb(-3), isNull);
    });

    test('more than a day is capped', () {
      expect(taskEstimateForDb(5000), 1440);
    });
  });
}
