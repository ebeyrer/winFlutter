import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/coach/plan_proposal.dart';

void main() {
  test('source wire values match the shared contract', () {
    expect(PlanSource.values.map((s) => s.wire),
        ['heuristic', 'server', 'on_device'],);
    expect(PlanSource.fromWire('on_device'), PlanSource.onDevice);
    expect(() => PlanSource.fromWire('cloud'), throwsFormatException);
  });

  test('toJson uses exactly the contract keys', () {
    final p = PlanProposal(
      source: PlanSource.server,
      capacityMinutes: 120,
      mustWins: const [
        PlanItem(
          taskId: 't1',
          title: 'Ship',
          estimateMinutes: 30,
          reason: 'Due today',
          citations: ['day:2026-12-14'],
        ),
      ],
      niceToDos: const [PlanItem(title: 'New idea', reason: 'If time allows')],
      focusBlocks: [
        FocusBlock(startsAt: DateTime(2026, 12, 15, 9), minutes: 30, taskId: 't1'),
      ],
      notes: const [PlanNote(text: 'Hi')],
    );
    final json = p.toJson();
    expect(json.keys, [
      'source',
      'capacityMinutes',
      'mustWins',
      'niceToDos',
      'focusBlocks',
      'notes',
    ]);
    expect((json['mustWins'] as List).single, {
      'taskId': 't1',
      'title': 'Ship',
      'estimateMinutes': 30,
      'reason': 'Due today',
      'citations': ['day:2026-12-14'],
    });
    expect((json['niceToDos'] as List).single, {
      'title': 'New idea',
      'reason': 'If time allows',
      'citations': <String>[],
    });
    expect((json['focusBlocks'] as List).single, {
      'startsAt': '2026-12-15T09:00:00.000',
      'minutes': 30,
      'taskId': 't1',
    });
    expect((json['notes'] as List).single, {'text': 'Hi', 'citations': <String>[]});
    expect(p.allCitations, {'day:2026-12-14'});
  });

  test('fromJson clamps more than 3 Must-Wins and tolerates missing lists', () {
    final p = PlanProposal.fromJson({
      'source': 'server',
      'capacityMinutes': 90.0,
      'mustWins': [
        for (var i = 0; i < 5; i++) {'title': 'T$i', 'reason': 'r'},
      ],
    });
    expect(p.mustWins.map((i) => i.title), ['T0', 'T1', 'T2']);
    expect(p.capacityMinutes, 90);
    expect(p.niceToDos, isEmpty);
    expect(p.focusBlocks, isEmpty);
    expect(p.notes, isEmpty);
    expect(p.mustWins.first.citations, isEmpty);
  });
}
