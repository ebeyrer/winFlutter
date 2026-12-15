import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/coach/debug/coach_personas.dart';
import 'package:win_flutter/coach/heuristic_planner.dart';
import 'package:win_flutter/coach/plan_context.dart';
import 'package:win_flutter/coach/plan_proposal.dart';
import 'package:win_flutter/domain/tasks/task.dart';

const _planner = HeuristicPlanner();

PlanProposal _plan(String key) => _planner.plan(personaByKey(key).context());

List<String?> _ids(List<PlanItem> items) => [for (final i in items) i.taskId];

void main() {
  group('invariants over every persona', () {
    for (final p in coachPersonas) {
      group(p.key, () {
        final ctx = p.context();
        final plan = _planner.plan(ctx);

        test('is a heuristic plan with at most 3 Must-Wins', () {
          expect(plan.source, PlanSource.heuristic);
          expect(plan.mustWins.length, lessThanOrEqualTo(kMaxMustWins));
          if (ctx.candidates.isNotEmpty) expect(plan.mustWins, isNotEmpty);
        });

        test('cites only ids in the context', () {
          expect(ctx.citableIds.containsAll(plan.allCitations), isTrue,
              reason: '${plan.allCitations.difference(ctx.citableIds)}',);
        });

        test('every note with a number cites its sources', () {
          for (final n in plan.notes) {
            if (RegExp(r'\d').hasMatch(n.text)) {
              expect(n.citations, isNotEmpty, reason: n.text);
            }
          }
        });

        test('uses each task once, only open candidates', () {
          final used = [..._ids(plan.mustWins), ..._ids(plan.niceToDos)];
          expect(used.toSet().length, used.length);
          final open = {for (final c in ctx.candidates) c.taskId};
          expect(open.containsAll(used), isTrue);
        });

        test('focus blocks sit in free time and do not overlap', () {
          final blocks = [...plan.focusBlocks]
            ..sort((a, b) => a.startsAt.compareTo(b.startsAt));
          for (var i = 0; i < blocks.length; i++) {
            final b = blocks[i];
            expect(
              ctx.freeWindows.any((w) =>
                  !b.startsAt.isBefore(w.start) && !b.endsAt.isAfter(w.end),),
              isTrue,
              reason: '${b.toJson()}',
            );
            if (i > 0) {
              expect(b.startsAt.isBefore(blocks[i - 1].endsAt), isFalse);
            }
          }
          final mustWinIds = _ids(plan.mustWins).toSet();
          for (final b in plan.focusBlocks) {
            expect(mustWinIds, contains(b.taskId));
          }
        });

        test('capacity never exceeds the free minutes', () {
          expect(plan.capacityMinutes, lessThanOrEqualTo(ctx.freeMinutes));
          expect(plan.capacityMinutes % 5, 0);
        });

        test('is deterministic and survives a JSON round trip', () {
          final again = _planner.plan(p.context());
          final a = jsonEncode(plan.toJson());
          expect(jsonEncode(again.toJson()), a);
          final decoded = PlanProposal.fromJson(
            (jsonDecode(a) as Map).cast<String, Object?>(),
          )!;
          expect(jsonEncode(decoded.toJson()), a);
        });
      });
    }
  });

  group('personas', () {
    test('new user: capacity is the free time, no ratio, a no-history note', () {
      final plan = _plan('new_user');
      expect(plan.capacityMinutes, 540);
      expect(_ids(plan.mustWins), ['nu-1', 'nu-3', 'nu-2']);
      expect(plan.mustWins[2].estimateMinutes, 30, reason: 'default estimate');
      expect(plan.notes.map((n) => n.text), contains(startsWith('No history yet')));
      expect(plan.notes.any((n) => n.text.contains('x your estimates')), isFalse);
    });

    test('over-planner: cap drops to 2 and the ratio shrinks capacity', () {
      final plan = _plan('over_planner');
      expect(plan.capacityMinutes, 360);
      expect(plan.mustWins, hasLength(2));
      expect(plan.niceToDos, hasLength(3));
      expect(plan.focusBlocks.map((b) => b.minutes), [70, 70]);
      final texts = plan.notes.map((n) => n.text).toList();
      expect(texts, contains('Your tasks took 1.5x your estimates, so the plan uses 6h.'));
      expect(texts, contains('You finished 33% of your Must-Wins over the last 14 days.'));
      expect(texts, contains('2 open tasks are not in this plan.'));
      final capNote = plan.notes.firstWhere((n) => n.text.contains('a day on average'));
      expect(capNote.citations, hasLength(14));
    });

    test('carryover hoarder: oldest carry first, notes cite the ledger', () {
      final plan = _plan('carryover_hoarder');
      expect(_ids(plan.mustWins), ['ch-taxes', 'ch-garage', 'ch-email']);
      expect(plan.mustWins.first.reason, 'Carried for 9 days');
      expect(plan.mustWins.first.citations, hasLength(9));
      final carryNotes = plan.notes.where((n) => n.text.contains('has moved for'));
      expect(carryNotes.map((n) => n.citations.first),
          ['ledger:ch-taxes:2026-12-06', 'ledger:ch-garage:2026-12-11'],);
    });

    test('deadline driven: goal date order, overdue first, no goal last', () {
      final plan = _plan('deadline_driven');
      expect(_ids(plan.mustWins), ['dd-late', 'dd-today', 'dd-fri']);
      expect(_ids(plan.niceToDos), ['dd-jan', 'dd-none']);
      expect(plan.mustWins.map((i) => i.reason),
          ['Goal date passed 2 days ago', 'Due today', 'Due in 3 days'],);
    });

    test('busy calendar: plans only what fits between meetings', () {
      final plan = _plan('busy_calendar');
      expect(plan.capacityMinutes, 150);
      expect(_ids(plan.mustWins), ['bc-1', 'bc-2']);
      expect(
        plan.focusBlocks.map((b) => '${b.taskId}@${b.startsAt.hour}:${b.startsAt.minute}'),
        ['bc-1@16:30', 'bc-2@12:0'],
      );
      expect(plan.notes.first.text,
          'You have 2h 30m free after 6h 30m of calendar events.',);
    });

    test('steady winner: 3 Must-Wins and no cap note', () {
      final plan = _plan('steady_winner');
      expect(plan.mustWins, hasLength(3));
      expect(plan.notes.any((n) => n.text.contains('on average')), isFalse);
      expect(plan.notes.any((n) => n.text.contains('x your estimates')), isFalse);
    });

    test('under-estimator: blocks are twice the estimate', () {
      final plan = _plan('under_estimator');
      expect(plan.capacityMinutes, 270);
      expect(plan.focusBlocks.map((b) => b.minutes), [240, 180, 120]);
      expect(plan.focusBlocks.last.endsAt, DateTime(2026, 12, 15, 18));
    });

    test('full calendar: one Must-Win, no blocks, capacity 0', () {
      final plan = _plan('full_calendar');
      expect(plan.capacityMinutes, 0);
      expect(_ids(plan.mustWins), ['fc-1']);
      expect(plan.focusBlocks, isEmpty);
      expect(plan.notes.first.text, startsWith('No free time'));
    });

    test('late starter: only the rest of the day counts', () {
      final plan = _plan('late_starter');
      expect(plan.capacityMinutes, 165);
      expect(plan.focusBlocks.single.startsAt, DateTime(2026, 12, 15, 15, 15));
    });

    test('nothing open: an empty plan with stats notes', () {
      final plan = _plan('nothing_open');
      expect(plan.mustWins, isEmpty);
      expect(plan.niceToDos, isEmpty);
      expect(plan.focusBlocks, isEmpty);
      expect(plan.notes.any((n) => n.text.contains('this plan has')), isFalse);
    });

    test('nice-to-dos only: the first ones become Must-Wins', () {
      final plan = _plan('nice_to_do_only');
      expect(plan.mustWins, hasLength(3));
      expect(plan.mustWins.every((i) => i.reason == 'Fits in your free time'), isTrue);
    });

    test('unmoved backlog: the oldest past-day task wins', () {
      final plan = _plan('unmoved_backlog');
      expect(_ids(plan.mustWins), ['ub-old']);
      expect(_ids(plan.niceToDos), ['ub-yday', 'ub-today']);
      expect(plan.niceToDos.first.reason, 'Still open from an earlier day');
    });
  });

  group('ordering rules', () {
    PlanCandidate c(
      String id, {
      DateTime? goal,
      int carry = 0,
      TaskType type = TaskType.mustWin,
      int createdDay = 1,
    }) =>
        PlanCandidate(
          taskId: id,
          title: id,
          type: type,
          date: DateTime(2026, 12, 15),
          createdAt: DateTime(2026, 12, createdDay),
          goalDate: goal,
          carryoverDays: carry,
        );

    List<String> order(List<PlanCandidate> list) =>
        [for (final x in [...list]..sort(HeuristicPlanner.compareCandidates)) x.taskId];

    test('goal date beats carryover, carryover beats type', () {
      expect(
        order([
          c('nice', type: TaskType.niceToDo),
          c('must'),
          c('carried', carry: 5, type: TaskType.niceToDo),
          c('goal', goal: DateTime(2026, 12, 30)),
          c('sooner', goal: DateTime(2026, 12, 20)),
        ]),
        ['sooner', 'goal', 'carried', 'must', 'nice'],
      );
    });

    test('ties break by created time, then id', () {
      expect(order([c('b', createdDay: 2), c('c'), c('a')]), ['a', 'c', 'b']);
    });
  });

  test('first fit skips a task that does not fit and takes a later one', () {
    final ctx = const PlanContextBuilder(dayStartMinutes: 9 * 60, dayEndMinutes: 10 * 60)
        .build(now: DateTime(2026, 12, 15, 8), tasks: [
      for (final (id, est) in [('a', 30), ('b', 45), ('c', 20)])
        Task(
          id: id,
          title: id,
          type: TaskType.mustWin,
          date: '2026-12-15',
          completed: false,
          inProgress: false,
          createdAt: DateTime(2026, 12, 15, id.codeUnitAt(0) - 90),
          estimatedMinutes: est,
        ),
    ],);
    final plan = _planner.plan(ctx);
    expect(_ids(plan.mustWins), ['a', 'c']);
    expect(_ids(plan.niceToDos), ['b']);
  });

  test('a plan item estimate stays within the shared schema (1..1440)', () {
    final ctx = const PlanContextBuilder().build(
      now: DateTime(2026, 12, 15, 8),
      tasks: [
        Task(
          id: 'huge',
          title: 'Huge',
          type: TaskType.mustWin,
          date: '2026-12-15',
          completed: false,
          inProgress: false,
          createdAt: DateTime(2026, 12, 15),
          estimatedMinutes: 2000,
        ),
      ],
    );
    final plan = _planner.plan(ctx);
    expect(plan.mustWins.single.estimateMinutes, kMaxEstimateMinutes);
  });
}
