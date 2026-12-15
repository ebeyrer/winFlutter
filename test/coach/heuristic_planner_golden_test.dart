// Golden expectations of the heuristic planner over the seeded personas.
//
// Each persona has a JSON file in test/coach/goldens/ with its full
// PlanProposal. To update the files after a deliberate change, run:
//
//   UPDATE_COACH_GOLDENS=1 flutter test test/coach/heuristic_planner_golden_test.dart
//
// Then read the diff: each change in a plan must be one you meant.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/coach/debug/coach_personas.dart';
import 'package:win_flutter/coach/heuristic_planner.dart';

const _encoder = JsonEncoder.withIndent('  ');

void main() {
  final update = Platform.environment['UPDATE_COACH_GOLDENS'] == '1';

  test('at least 10 personas are seeded', () {
    expect(coachPersonas.length, greaterThanOrEqualTo(10));
    expect(coachPersonas.map((p) => p.key).toSet().length,
        coachPersonas.length,);
  });

  for (final persona in coachPersonas) {
    test('golden: ${persona.key}', () {
      final proposal = const HeuristicPlanner().plan(persona.context());
      final actual = '${_encoder.convert(proposal.toJson())}\n';
      final file = File('test/coach/goldens/${persona.key}.json');
      if (update) {
        file.writeAsStringSync(actual);
        return;
      }
      expect(file.existsSync(), isTrue,
          reason: 'Missing golden ${file.path}. Run with '
              'UPDATE_COACH_GOLDENS=1.',);
      expect(actual, file.readAsStringSync());
    });
  }
}
