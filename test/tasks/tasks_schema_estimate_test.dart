import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:win_flutter/data/tasks/supabase_task_details_repository.dart';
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
  hasEstimatedMinutes: true,
);

const _withEstimate = TasksSchema(
  hasDetails: true,
  hasGoalDate: true,
  hasInProgress: true,
  hasStarterStep: true,
  hasEstimatedMinutes: true,
  hasEstimate: true,
);

void main() {
  final client = SupabaseClient('http://localhost', 'anon');

  group('hasEstimate probe', () {
    test('detect() probes tasks.estimate_minutes', () async {
      final probe = _FakeProbe({'estimate_minutes': true});
      final schema = await TasksSchemaDetector.detect(client, probe: probe);
      expect(probe.probed, contains('estimate_minutes'));
      expect(schema.hasEstimate, isTrue);
    });

    test('a missing column gives hasEstimate false', () async {
      final schema = await TasksSchemaDetector.detect(
        client,
        probe: _FakeProbe({'estimated_minutes': true}),
      );
      expect(schema.hasEstimate, isFalse);
      // The older Focus v2 column is a separate probe.
      expect(schema.hasEstimatedMinutes, isTrue);
    });

    test('the full schema has the estimate', () {
      expect(TasksSchema.full.hasEstimate, isTrue);
    });
  });

  group('filterUpdatePatch with estimate_minutes', () {
    test('keeps the estimate when the column exists', () {
      final filtered = _withEstimate.filterUpdatePatch(
        {'estimate_minutes': 30},
        attemptedGoalDate: false,
        attemptedInProgress: false,
        attemptedEstimate: true,
      );
      expect(filtered['estimate_minutes'], 30);
    });

    test('throws if the estimate is attempted but missing', () {
      expect(
        () => _noEstimate.filterUpdatePatch(
          {'estimate_minutes': 30},
          attemptedGoalDate: false,
          attemptedInProgress: false,
          attemptedEstimate: true,
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('20261217000002_task_estimate_minutes.sql'),
          ),
        ),
      );
    });

    test('removes the estimate silently when not attempted', () {
      final filtered = _noEstimate.filterUpdatePatch(
        {'title': 't', 'estimate_minutes': 30},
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
