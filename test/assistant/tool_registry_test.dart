import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:win_flutter/assistant/assistant_models.dart';
import 'package:win_flutter/assistant/tool_registry.dart';

void main() {
  group('ToolRegistry', () {
    test('has the 9 legacy kinds and 5 coach tools, no duplicates', () {
      expect(ToolRegistry.all, hasLength(14));
      expect(ToolRegistry.names.toSet(), hasLength(14));
      expect(
        ToolRegistry.names,
        [...ToolRegistry.legacyKinds, ...ToolRegistry.coachKinds],
      );
      expect(ToolRegistry.coachKinds, [
        'task.setEstimate',
        'task.moveToDate',
        'task.setType',
        'focus.schedule',
        'crew.suggestSession',
      ]);
    });

    test('risk tiers follow the contract', () {
      expect(ToolRegistry.riskOf('task.delete'), ToolRisk.destructive);
      expect(ToolRegistry.riskOf('crew.suggestSession'), ToolRisk.social);
      expect(ToolRegistry.riskOf('date.shift'), ToolRisk.read);
      expect(ToolRegistry.riskOf('date.set'), ToolRisk.read);
      for (final name in [
        'habit.create',
        'task.create',
        'task.setCompleted',
        'habit.setCompleted',
        'reflection.append',
        'reflection.set',
        'task.setEstimate',
        'task.moveToDate',
        'task.setType',
        'focus.schedule',
      ]) {
        expect(ToolRegistry.riskOf(name), ToolRisk.write, reason: name);
      }
    });

    test('unknown tools fail safe as destructive', () {
      expect(ToolRegistry.byName('nope'), isNull);
      expect(ToolRegistry.contains('nope'), isFalse);
      expect(ToolRegistry.riskOf('nope'), ToolRisk.destructive);
    });

    test('risk helpers', () {
      expect(ToolRisk.read.mutates, isFalse);
      expect(ToolRisk.write.mutates, isTrue);
      expect(ToolRisk.destructive.alwaysConfirm, isTrue);
      expect(ToolRisk.social.alwaysConfirm, isTrue);
      expect(ToolRisk.write.alwaysConfirm, isFalse);
      expect(ToolRisk.fromJson('social'), ToolRisk.social);
      expect(ToolRisk.fromJson('bogus'), isNull);
    });

    test('every tool has a description and an object input schema', () {
      for (final t in ToolRegistry.all) {
        expect(t.description, isNotEmpty, reason: t.name);
        expect(t.inputSchema['type'], 'object', reason: t.name);
        expect(t.inputSchema['properties'], isA<Map<String, Object?>>());
        for (final f in t.requiredFields) {
          expect(t.propertyNames, contains(f), reason: '${t.name}.$f');
        }
      }
    });

    test('ToolDefinition JSON round-trips', () {
      final encoded = jsonEncode(ToolRegistry.toJson());
      final decoded = jsonDecode(encoded) as List<Object?>;
      expect(decoded, hasLength(ToolRegistry.all.length));
      for (var i = 0; i < decoded.length; i++) {
        final t = ToolDefinition.fromJson(decoded[i]);
        expect(t, isNotNull);
        expect(t!.name, ToolRegistry.all[i].name);
        expect(t.risk, ToolRegistry.all[i].risk);
        expect(t.requiredFields, ToolRegistry.all[i].requiredFields);
        expect(
          jsonEncode(t.toJson()),
          jsonEncode(ToolRegistry.all[i].toJson()),
        );
      }
      expect(ToolDefinition.fromJson({'name': 'x', 'risk': 'nope'}), isNull);
    });

    test('missingRequired reports absent fields', () {
      final t = ToolRegistry.byName('task.setCompleted')!;
      expect(t.missingRequired({'title': 'a', 'completed': true}), isEmpty);
      expect(t.missingRequired({'title': 'a'}), ['completed']);
    });
  });

  group('legacy commands resolve through the registry', () {
    final samples = <Map<String, Object?>>[
      {'kind': 'date.shift', 'days': 1},
      {'kind': 'date.set', 'ymd': '2026-12-15'},
      {'kind': 'habit.create', 'name': 'Walk'},
      {'kind': 'task.create', 'title': 'Ship', 'taskType': 'must-win'},
      {'kind': 'task.setCompleted', 'title': 'Ship', 'completed': true},
      {'kind': 'task.delete', 'title': 'Ship'},
      {'kind': 'habit.setCompleted', 'name': 'Walk', 'completed': false},
      {'kind': 'reflection.append', 'text': 'Good day'},
      {'kind': 'reflection.set', 'text': ''},
    ];

    test('samples cover every legacy kind', () {
      expect(
        samples.map((s) => s['kind']).toList(),
        ToolRegistry.legacyKinds,
      );
    });

    for (final sample in samples) {
      test('${sample['kind']} parses and satisfies its schema', () {
        final cmd = AssistantCommand.fromJson(sample);
        expect(cmd, isNotNull);
        final tool = ToolRegistry.byName(cmd!.kind);
        expect(tool, isNotNull);
        final args = Map<String, Object?>.from(cmd.toJson())..remove('kind');
        expect(tool!.missingRequired(args), isEmpty);
        expect(tool.propertyNames, containsAll(args.keys));
      });
    }

    test('executor confirmation inputs are unchanged', () {
      // Mirrors the pre-registry rules in AssistantExecutor:
      // actions = not date.*, delete = task.delete.
      for (final kind in ToolRegistry.legacyKinds) {
        final risk = ToolRegistry.riskOf(kind);
        expect(
          risk.mutates,
          kind != 'date.shift' && kind != 'date.set',
          reason: kind,
        );
        expect(
          risk == ToolRisk.destructive,
          kind == 'task.delete',
          reason: kind,
        );
      }
    });
  });
}
