import 'package:flutter_test/flutter_test.dart';

import 'package:win_flutter/assistant/assistant_heuristics.dart';
import 'package:win_flutter/assistant/assistant_models.dart';

void main() {
  group('assistant heuristics', () {
    test('tomorrow add must-win task emits date.shift then task.create', () {
      final t = heuristicTranslate(
        transcript: 'tomorrow add must win task: renew passport',
        baseDateYmd: '2026-01-05',
      );
      expect(t.commands.length, 2);
      expect(t.commands[0] is DateShiftCommand, true);
      expect((t.commands[0] as DateShiftCommand).days, 1);
      expect(t.commands[1] is TaskCreateCommand, true);
      final c = t.commands[1] as TaskCreateCommand;
      expect(c.title.toLowerCase().contains('renew passport'), true);
      expect(c.taskType, AssistantTaskType.mustWin);
    });

    test('note: emits reflection.append', () {
      final t = heuristicTranslate(
        transcript: 'note: shipped v1',
        baseDateYmd: '2026-01-05',
      );
      expect(t.commands.length, 1);
      expect(t.commands.first is ReflectionAppendCommand, true);
    });

    test('complete task emits task.setCompleted true', () {
      final t = heuristicTranslate(
        transcript: 'complete task call mom',
        baseDateYmd: '2026-01-05',
      );
      expect(t.commands.length, 1);
      final cmd = t.commands.first as TaskSetCompletedCommand;
      expect(cmd.completed, true);
      expect(cmd.title.toLowerCase().contains('call mom'), true);
    });
  });

  group('assistant heuristics date words', () {
    test('date word inside a task title does not shift the date', () {
      final t = heuristicTranslate(
        transcript: "add task prep for tomorrow's call",
        baseDateYmd: '2026-01-05',
      );
      expect(t.commands.length, 1);
      final c = t.commands.single as TaskCreateCommand;
      expect(c.title, "prep for tomorrow's call");
    });

    test('date word later in a note does not shift the date', () {
      final t = heuristicTranslate(
        transcript: 'note: ship it today',
        baseDateYmd: '2026-01-05',
      );
      expect(t.commands.length, 1);
      expect(t.commands.single, isA<ReflectionAppendCommand>());
    });

    test('leading date word with a comma shifts the date', () {
      final t = heuristicTranslate(
        transcript: 'Yesterday, complete task call mom',
        baseDateYmd: '2026-01-05',
      );
      expect(t.commands.length, 2);
      expect((t.commands[0] as DateShiftCommand).days, -1);
      final c = t.commands[1] as TaskSetCompletedCommand;
      expect(c.title, 'call mom');
    });

    test('date word as the full command shifts the date only', () {
      for (final input in ['tomorrow', 'Tomorrow.', 'go to tomorrow']) {
        final t = heuristicTranslate(
          transcript: input,
          baseDateYmd: '2026-01-05',
        );
        expect(t.commands.length, 1, reason: input);
        expect((t.commands.single as DateShiftCommand).days, 1);
        expect(t.say, startsWith('Try:'));
      }
    });

    test('possessive date word at the start is not a date command', () {
      final t = heuristicTranslate(
        transcript: "tomorrow's plan",
        baseDateYmd: '2026-01-05',
      );
      expect(t.commands, isEmpty);
    });
  });
}
