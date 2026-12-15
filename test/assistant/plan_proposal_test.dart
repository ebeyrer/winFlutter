import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:win_flutter/assistant/tool_registry.dart';

void main() {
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
