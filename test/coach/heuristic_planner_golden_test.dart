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

/// Focus block times are local wall-clock times with the machine's offset
/// (`2026-12-15T09:00:00.000-05:00`). The offset depends on the time zone of
/// the machine running the test, so the goldens store the time without it.
/// supabase/functions/_shared/plan_goldens_test.ts adds `Z` back before it
/// validates the goldens against the shared schema.
String _stripOffsets(String json) => json.replaceAllMapped(
      RegExp(r'("startsAt": "[^"]*?)(Z|[+-]\d{2}:\d{2})"'),
      (m) => '${m[1]}"',
    );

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
      final actual =
          '${_stripOffsets(_encoder.convert(proposal.toJson()))}\n';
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
