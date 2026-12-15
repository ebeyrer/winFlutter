import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:win_flutter/assistant/tool_registry.dart';

/// Contract: the server registry (`_shared/tools.json`, emitted from
/// `_shared/tools.ts`) and the Dart mirror agree on tool names, risk tiers
/// and required input fields.
const _toolsJsonPath = 'supabase/functions/_shared/tools.json';

List<Object?> _loadServerTools(File file) {
  final decoded = jsonDecode(file.readAsStringSync());
  if (decoded is List) return decoded;
  if (decoded is Map && decoded['tools'] is List) {
    return decoded['tools'] as List<Object?>;
  }
  throw const FormatException(
    'tools.json must be a list of tools or {"tools": [...]}',
  );
}

void main() {
  final file = File(_toolsJsonPath);
  final skip = file.existsSync()
      ? false
      : '$_toolsJsonPath not found in this checkout. It is produced by the '
          'server registry work (Agent A); the integrator enables this test '
          'once both sides are merged.';

  group('tool registry contract (Dart <-> _shared/tools.json)', () {
    late Map<String, ToolDefinition> server;

    setUpAll(() {
      if (!file.existsSync()) return;
      server = {};
      for (final raw in _loadServerTools(file)) {
        final def = ToolDefinition.fromJson(raw);
        expect(def, isNotNull, reason: 'unparseable tool: $raw');
        server[def!.name] = def;
      }
    });

    test(
      'same tool names',
      () {
        expect(server.keys.toSet(), ToolRegistry.names.toSet());
      },
      skip: skip,
    );

    test(
      'same risk per tool',
      () {
        for (final t in ToolRegistry.all) {
          expect(server[t.name]?.risk, t.risk, reason: t.name);
        }
      },
      skip: skip,
    );

    test(
      'same required fields per tool',
      () {
        for (final t in ToolRegistry.all) {
          expect(
            server[t.name]?.requiredFields.toSet(),
            t.requiredFields.toSet(),
            reason: t.name,
          );
        }
      },
      skip: skip,
    );

    test(
      'same property names per tool',
      () {
        for (final t in ToolRegistry.all) {
          expect(
            server[t.name]?.propertyNames,
            t.propertyNames,
            reason: t.name,
          );
        }
      },
      skip: skip,
    );
  });
}
