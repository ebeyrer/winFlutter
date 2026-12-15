import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/coach/plan_proposal.dart';

void main() {
  test('source JSON values match the shared contract', () {
    expect(PlanSource.values.map((s) => s.jsonValue),
        ['heuristic', 'server', 'on_device'],);
    expect(PlanSource.fromJson('on_device'), PlanSource.onDevice);
    expect(PlanSource.fromJson('cloud'), isNull);
  });

  test('rfc3339 adds the local offset, and Z for UTC', () {
    final local = DateTime(2026, 12, 15, 9);
    final s = rfc3339(local);
    expect(s, startsWith('2026-12-15T09:00:00.000'));
    expect(s, matches(RegExp(r'[+-]\d{2}:\d{2}$')));
    expect(DateTime.parse(s).isAtSameMomentAs(local), isTrue);
    expect(rfc3339(DateTime.utc(2026, 12, 15, 9)), '2026-12-15T09:00:00.000Z');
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
      'startsAt': rfc3339(DateTime(2026, 12, 15, 9)),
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
    })!;
    expect(p.mustWins.map((i) => i.title), ['T0', 'T1', 'T2']);
    expect(p.capacityMinutes, 90);
    expect(p.niceToDos, isEmpty);
    expect(p.focusBlocks, isEmpty);
    expect(p.notes, isEmpty);
    expect(p.mustWins.first.citations, isEmpty);
  });

  // Lenient parsing (merged from test/assistant/plan_proposal_test.dart).

  Map<String, Object?> item(String title, {List<String> cites = const []}) => {
        'title': title,
        'reason': 'because',
        'citations': cites,
      };

  group('PlanProposal', () {
    test('round-trips through JSON', () {
      final plan = PlanProposal(
        source: PlanSource.onDevice,
        capacityMinutes: 160,
        mustWins: const [
          PlanItem(
            taskId: 't1',
            title: 'Write intro',
            estimateMinutes: 45,
            reason: 'Due tomorrow',
            citations: ['day:2026-12-14'],
          ),
        ],
        niceToDos: const [PlanItem(title: 'Inbox zero', reason: 'Quick')],
        focusBlocks: [
          FocusBlock(
            startsAt: DateTime.utc(2026, 12, 15, 9),
            minutes: 50,
            taskId: 't1',
          ),
        ],
        notes: const [
          PlanNote(text: 'You finished 62% last week', citations: ['l1', 'l2']),
        ],
      );
      final json = jsonDecode(jsonEncode(plan.toJson()));
      expect((json as Map)['source'], 'on_device');
      final back = PlanProposal.fromJson(json)!;
      expect(jsonEncode(back.toJson()), jsonEncode(plan.toJson()));
      expect(back.allCitations, {'day:2026-12-14', 'l1', 'l2'});
    });

    test('optional fields are omitted, not null', () {
      final json = const PlanItem(title: 'A', reason: 'r').toJson();
      expect(json.containsKey('taskId'), isFalse);
      expect(json.containsKey('estimateMinutes'), isFalse);
      expect(json['citations'], isEmpty);
    });

    test('clamps Must-Wins to 3', () {
      final plan = PlanProposal.fromJson({
        'source': 'server',
        'capacityMinutes': 120,
        'mustWins': [item('a'), item('b'), item('c'), item('d')],
      })!;
      expect(plan.mustWins.map((i) => i.title), ['a', 'b', 'c']);
      expect(plan.niceToDos, isEmpty);
      expect(plan.focusBlocks, isEmpty);
      expect(plan.notes, isEmpty);
    });

    test('drops invalid entries', () {
      final plan = PlanProposal.fromJson({
        'source': 'heuristic',
        'capacityMinutes': 90.0,
        'mustWins': [
          item('ok'),
          {'title': '  '},
          'junk',
          {'title': 'neg', 'reason': 'x', 'estimateMinutes': -5},
        ],
        'focusBlocks': [
          {'startsAt': 'not a date', 'minutes': 30},
          {'startsAt': '2026-12-15T09:00:00Z', 'minutes': 0},
          {'startsAt': '2026-12-15T09:00:00Z', 'minutes': 25},
        ],
        'notes': [
          {'text': ''},
          {
            'text': 'keep',
            'citations': ['a', 3, ''],
          },
        ],
      })!;
      expect(plan.capacityMinutes, 90);
      expect(plan.mustWins.map((i) => i.title), ['ok', 'neg']);
      expect(plan.mustWins[1].estimateMinutes, isNull);
      expect(plan.focusBlocks, hasLength(1));
      expect(plan.focusBlocks.single.minutes, 25);
      expect(plan.notes.single.citations, ['a']);
    });

    test('rejects missing or unknown source and bad capacity', () {
      expect(PlanProposal.fromJson(null), isNull);
      expect(PlanProposal.fromJson({'capacityMinutes': 10}), isNull);
      expect(
        PlanProposal.fromJson({'source': 'cloud', 'capacityMinutes': 10}),
        isNull,
      );
      expect(
        PlanProposal.fromJson({'source': 'server', 'capacityMinutes': -1}),
        isNull,
      );
      expect(
        PlanProposal.fromJson({'source': 'server', 'capacityMinutes': 1.5}),
        isNull,
      );
    });

    test('source JSON values', () {
      expect(PlanSource.heuristic.jsonValue, 'heuristic');
      expect(PlanSource.server.jsonValue, 'server');
      expect(PlanSource.onDevice.jsonValue, 'on_device');
      expect(PlanSource.fromJson('on_device'), PlanSource.onDevice);
    });
  });
}
