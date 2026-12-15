import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:win_flutter/assistant/tool_registry.dart';
import 'package:win_flutter/coach/plan_proposal.dart';

/// Contract: the server registry (`_shared/tools.json`, generated from
/// `_shared/tools.ts` by `supabase/scripts/gen_tools_json.ts`) and the Dart
/// mirror serialize the same JSON for every tool, and the Dart PlanProposal
/// uses exactly the keys of the shared `planProposalSchema`.
///
/// tools.json is committed and `tools_test.ts` fails when it is stale, so this
/// test never skips: a missing file is a failure.
const _toolsJsonPath = 'supabase/functions/_shared/tools.json';

Map<String, Object?> _loadToolsJson() {
  final file = File(_toolsJsonPath);
  if (!file.existsSync()) {
    throw StateError('$_toolsJsonPath is missing. Regenerate it with '
        'deno run --allow-write=$_toolsJsonPath '
        'supabase/scripts/gen_tools_json.ts');
  }
  return (jsonDecode(file.readAsStringSync()) as Map).cast<String, Object?>();
}

Map<String, Object?> _props(Object? schema) =>
    ((schema! as Map)['properties']! as Map).cast<String, Object?>();

Set<String> _required(Object? schema) =>
    {...((schema! as Map)['required']! as List).cast<String>()};

void main() {
  final doc = _loadToolsJson();
  final serverTools = (doc['tools']! as List).cast<Object?>();
  final server = <String, ToolDefinition>{
    for (final raw in serverTools)
      ToolDefinition.fromJson(raw)!.name: ToolDefinition.fromJson(raw)!,
  };

  group('tool registry contract (Dart <-> _shared/tools.json)', () {
    test('tools.json is version 1 and every entry parses', () {
      expect(doc['version'], 1);
      expect(server, hasLength(serverTools.length));
    });

    test('same tool names in the same order', () {
      expect(server.keys.toList(), ToolRegistry.names);
    });

    test('same risk per tool', () {
      for (final t in ToolRegistry.all) {
        expect(server[t.name]?.risk, t.risk, reason: t.name);
      }
    });

    test('same required fields per tool', () {
      for (final t in ToolRegistry.all) {
        expect(server[t.name]?.requiredFields.toSet(),
            t.requiredFields.toSet(), reason: t.name,);
      }
    });

    test('same property names per tool', () {
      for (final t in ToolRegistry.all) {
        expect(server[t.name]?.propertyNames, t.propertyNames, reason: t.name);
      }
    });

    test('identical JSON for every tool', () {
      // Round-trip through JSON so both sides compare as plain maps/lists.
      final dart = jsonDecode(jsonEncode(ToolRegistry.toJson())) as List;
      expect(dart, hasLength(serverTools.length));
      for (var i = 0; i < dart.length; i++) {
        expect(dart[i], equals(serverTools[i]),
            reason: (dart[i] as Map)['name'] as String,);
      }
    });
  });

  group('PlanProposal contract (Dart <-> planProposalSchema)', () {
    final schema = doc['planProposalSchema'];
    final props = _props(schema);
    Object? itemsOf(String key) => (props[key]! as Map)['items'];

    final full = PlanProposal(
      source: PlanSource.onDevice,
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
      niceToDos: const [PlanItem(title: 'Tidy', reason: 'Quick')],
      focusBlocks: [
        FocusBlock(startsAt: DateTime(2026, 12, 15, 9), minutes: 30,
            taskId: 't1',),
      ],
      notes: const [PlanNote(text: 'Hi', citations: ['day:2026-12-14'])],
    );
    final json = jsonDecode(jsonEncode(full.toJson())) as Map;

    test('top-level keys are exactly the schema properties', () {
      expect(json.keys.toSet(), props.keys.toSet());
      expect(_required(schema), props.keys.toSet());
    });

    test('item, focus block and note keys are allowed by the schema', () {
      final item = itemsOf('mustWins');
      final mw = (json['mustWins'] as List).single as Map;
      expect(_props(item).keys, containsAll(mw.keys));
      expect(mw.keys, containsAll(_required(item)));

      final nd = (json['niceToDos'] as List).single as Map;
      expect(_props(itemsOf('niceToDos')).keys, containsAll(nd.keys));
      expect(nd.keys, containsAll(_required(itemsOf('niceToDos'))));

      final fb = (json['focusBlocks'] as List).single as Map;
      expect(_props(itemsOf('focusBlocks')).keys, containsAll(fb.keys));
      expect(fb.keys, containsAll(_required(itemsOf('focusBlocks'))));

      final note = (json['notes'] as List).single as Map;
      expect(_props(itemsOf('notes')).keys, containsAll(note.keys));
      expect(note.keys, containsAll(_required(itemsOf('notes'))));
    });

    test('source enum and Must-Win cap match', () {
      expect(
        ((props['source']! as Map)['enum'] as List).toSet(),
        {for (final s in PlanSource.values) s.jsonValue},
      );
      expect((props['mustWins']! as Map)['maxItems'], kMaxMustWins);
    });

    test('estimate range is 1..kMaxEstimateMinutes everywhere', () {
      // tasks.estimated_minutes allows null or 1..1440.
      expect(kMaxEstimateMinutes, 1440);
      for (final key in ['mustWins', 'niceToDos']) {
        final est = _props(itemsOf(key))['estimateMinutes']! as Map;
        expect(est['minimum'], 1, reason: key);
        expect(est['maximum'], kMaxEstimateMinutes, reason: key);
      }
      final tools = (doc['tools']! as List).cast<Map<String, Object?>>();
      final setEstimate =
          tools.singleWhere((t) => t['name'] == 'task.setEstimate');
      final arg = _props(setEstimate['inputSchema'])['estimateMinutes']! as Map;
      expect(arg['minimum'], 1);
      expect(arg['maximum'], kMaxEstimateMinutes);
    });

    test('focus block startsAt carries an offset (schema date-time)', () {
      final fb = (json['focusBlocks'] as List).single as Map;
      // Same pattern as ISO_DATE_TIME_RE in tools.ts.
      expect(
        fb['startsAt'],
        matches(
          RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d{1,9})?)?'
              r'(Z|[+-]\d{2}:\d{2})$'),
        ),
      );
    });
  });
}
