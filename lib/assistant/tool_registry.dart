/// Dart mirror of the Daily Coach tool registry (`_shared/tools.ts`).
///
/// Every action the assistant or the coach can take is a named tool with a
/// risk tier, a description and a JSON Schema for its input. The model never
/// writes: proposals become tool calls, the user reviews them, and
/// `AssistantExecutor` runs them.
///
/// The 9 legacy command kinds keep their exact names from
/// `supabase/functions/_shared/assistant_schema.ts`. A contract test
/// (`test/assistant/tool_registry_contract_test.dart`) checks that this file
/// and `supabase/functions/_shared/tools.json` agree, tool for tool.
///
/// The `PlanProposal` model lives in `lib/coach/plan_proposal.dart`.
library;

/// How much care a tool needs before it runs.
enum ToolRisk {
  /// Does not change stored data (navigation, lookups).
  read,

  /// Changes the user's own data.
  write,

  /// Removes the user's data. Always asks for confirmation.
  destructive,

  /// Reaches other people. Always needs an explicit tap.
  social;

  static ToolRisk? fromJson(Object? raw) {
    if (raw is! String) return null;
    for (final r in ToolRisk.values) {
      if (r.name == raw) return r;
    }
    return null;
  }

  String get jsonValue => name;

  /// True when the tool changes stored data or reaches other people.
  bool get mutates => this != ToolRisk.read;

  /// True when the tool must never run without an explicit user confirmation.
  bool get alwaysConfirm =>
      this == ToolRisk.destructive || this == ToolRisk.social;
}

/// One tool: `{ name, description, risk, inputSchema }`.
class ToolDefinition {
  const ToolDefinition({
    required this.name,
    required this.description,
    required this.risk,
    required this.inputSchema,
  });

  final String name;
  final String description;
  final ToolRisk risk;

  /// A JSON Schema object describing the tool input (without `kind`).
  final Map<String, Object?> inputSchema;

  /// Required input property names, in declaration order.
  List<String> get requiredFields {
    final raw = inputSchema['required'];
    if (raw is! List) return const [];
    return raw.whereType<String>().toList();
  }

  /// Declared input property names.
  Set<String> get propertyNames {
    final raw = inputSchema['properties'];
    if (raw is! Map) return const {};
    return raw.keys.whereType<String>().toSet();
  }

  /// Required fields absent (or null) in [args]. Empty means the call has
  /// every required field. Types are checked by the command parsers.
  List<String> missingRequired(Map<String, Object?> args) => [
        for (final f in requiredFields)
          if (args[f] == null) f,
      ];

  Map<String, Object?> toJson() => {
        'name': name,
        'description': description,
        'risk': risk.jsonValue,
        'inputSchema': inputSchema,
      };

  static ToolDefinition? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, Object?>.from(raw);
    final name = map['name'];
    final description = map['description'];
    final risk = ToolRisk.fromJson(map['risk']);
    final schema = map['inputSchema'];
    if (name is! String || name.isEmpty) return null;
    if (risk == null || schema is! Map) return null;
    return ToolDefinition(
      name: name,
      description: description is String ? description : '',
      risk: risk,
      inputSchema: Map<String, Object?>.from(schema),
    );
  }
}

// ---------------------------------------------------------------------------
// Schema helpers. They build the same JSON as the helpers in tools.ts, so the
// contract test can compare every tool's full JSON with tools.json.

Map<String, Object?> _obj(
  Map<String, Object?> properties,
  List<String> required,
) =>
    {
      'type': 'object',
      'properties': properties,
      'required': required,
      'additionalProperties': false,
    };

Map<String, Object?> _title(String description) => {
      'type': 'string',
      'minLength': 1,
      'maxLength': 140,
      'description': description,
    };

Map<String, Object?> _int(int minimum, int maximum, String description) => {
      'type': 'integer',
      'minimum': minimum,
      'maximum': maximum,
      'description': description,
    };

Map<String, Object?> _bool(String description) =>
    {'type': 'boolean', 'description': description};

const Map<String, Object?> _taskId = {
  'type': 'string',
  'minLength': 1,
  'maxLength': 64,
  'description':
      'Id of the task when known. The client falls back to title matching.',
};

const Map<String, Object?> _taskType = {
  'type': 'string',
  'enum': ['must-win', 'nice-to-do'],
  'description': 'Task type.',
};

const Map<String, Object?> _ymd = {
  'type': 'string',
  'pattern': r'^\d{4}-\d{2}-\d{2}$',
  'description': 'Local calendar date, YYYY-MM-DD.',
};

const Map<String, Object?> _startsAt = {
  'type': 'string',
  'format': 'date-time',
  'description': 'Start time as an ISO 8601 date-time string.',
};

// ---------------------------------------------------------------------------

/// The full registry, in a stable order: the 9 legacy kinds, then the
/// Daily Coach additions. Mirrors `TOOL_REGISTRY` in `_shared/tools.ts`
/// exactly (names, descriptions, risk tiers and input schemas).
class ToolRegistry {
  ToolRegistry._();

  /// The 9 command kinds that predate the registry (assistant_schema.ts).
  static const List<String> legacyKinds = [
    'date.shift',
    'date.set',
    'habit.create',
    'task.create',
    'task.setCompleted',
    'task.delete',
    'habit.setCompleted',
    'reflection.append',
    'reflection.set',
  ];

  /// Tools added for the Daily Coach (M1).
  static const List<String> coachKinds = [
    'task.setEstimate',
    'task.moveToDate',
    'task.setType',
    'focus.schedule',
    'crew.suggestSession',
  ];

  static final List<ToolDefinition> all = List.unmodifiable(<ToolDefinition>[
    // --- The 9 original assistant command kinds (names and shapes frozen) --
    ToolDefinition(
      name: 'date.shift',
      description:
          'Move the selected day by a number of days (negative goes back).',
      risk: ToolRisk.read,
      inputSchema: _obj({'days': _int(-365, 365, 'Days to move.')}, ['days']),
    ),
    ToolDefinition(
      name: 'date.set',
      description: 'Jump to a specific day.',
      risk: ToolRisk.read,
      inputSchema: _obj({'ymd': _ymd}, ['ymd']),
    ),
    ToolDefinition(
      name: 'habit.create',
      description: 'Create a new recurring habit.',
      risk: ToolRisk.write,
      inputSchema: _obj({'name': _title('Habit name.')}, ['name']),
    ),
    ToolDefinition(
      name: 'task.create',
      description: 'Create a task on the selected day.',
      risk: ToolRisk.write,
      inputSchema: _obj(
        {'title': _title('Task title.'), 'taskType': _taskType},
        ['title'],
      ),
    ),
    ToolDefinition(
      name: 'task.setCompleted',
      description: 'Mark a task on the selected day done or not done.',
      risk: ToolRisk.write,
      inputSchema: _obj(
        {
          'title': _title('Title of the task to update.'),
          'completed': _bool('New completion state.'),
        },
        ['title', 'completed'],
      ),
    ),
    ToolDefinition(
      name: 'task.delete',
      description: 'Delete a task on the selected day.',
      risk: ToolRisk.destructive,
      inputSchema:
          _obj({'title': _title('Title of the task to delete.')}, ['title']),
    ),
    ToolDefinition(
      name: 'habit.setCompleted',
      description: 'Mark a habit done or not done on the selected day.',
      risk: ToolRisk.write,
      inputSchema: _obj(
        {
          'name': _title('Name of the habit to update.'),
          'completed': _bool('New completion state.'),
        },
        ['name', 'completed'],
      ),
    ),
    ToolDefinition(
      name: 'reflection.append',
      description: "Append text to the selected day's reflection.",
      risk: ToolRisk.write,
      inputSchema: _obj(
        {
          'text': {
            'type': 'string',
            'minLength': 1,
            'maxLength': 1500,
            'description': 'Text to append.',
          },
        },
        ['text'],
      ),
    ),
    ToolDefinition(
      name: 'reflection.set',
      description:
          "Replace the selected day's reflection. Empty text clears it.",
      risk: ToolRisk.write,
      inputSchema: _obj(
        {
          'text': {
            'type': 'string',
            'maxLength': 4000,
            'description': 'New reflection text.',
          },
        },
        ['text'],
      ),
    ),

    // --- Daily Coach tools (M1) --------------------------------------------
    // task.setEstimate writes tasks.estimated_minutes (the canonical
    // estimate, null or 1..1440; see MAX_ESTIMATE_MINUTES in tools.ts).
    ToolDefinition(
      name: 'task.setEstimate',
      description: 'Set how many minutes a task is expected to take.',
      risk: ToolRisk.write,
      inputSchema: _obj(
        {
          'title': _title('Title of the task to update.'),
          'taskId': _taskId,
          'estimateMinutes': _int(1, 1440, 'Estimate in minutes.'),
        },
        ['title', 'estimateMinutes'],
      ),
    ),
    ToolDefinition(
      name: 'task.moveToDate',
      description: 'Move a task to another day.',
      risk: ToolRisk.write,
      inputSchema: _obj(
        {
          'title': _title('Title of the task to move.'),
          'taskId': _taskId,
          'ymd': _ymd,
        },
        ['title', 'ymd'],
      ),
    ),
    ToolDefinition(
      name: 'task.setType',
      description: 'Change a task between Must-Win and Nice-to-Do.',
      risk: ToolRisk.write,
      inputSchema: _obj(
        {
          'title': _title('Title of the task to update.'),
          'taskId': _taskId,
          'taskType': _taskType,
        },
        ['title', 'taskType'],
      ),
    ),
    ToolDefinition(
      name: 'focus.schedule',
      description: 'Schedule a focus block, optionally for one task.',
      risk: ToolRisk.write,
      inputSchema: _obj(
        {
          'startsAt': _startsAt,
          'minutes': _int(5, 240, 'Block length in minutes.'),
          'taskId': _taskId,
          'title': _title('Title of the task to focus on.'),
        },
        ['startsAt', 'minutes'],
      ),
    ),
    ToolDefinition(
      name: 'crew.suggestSession',
      description: "Suggest a shared focus session to the user's crew. "
          'Always needs an explicit tap.',
      risk: ToolRisk.social,
      inputSchema: _obj(
        {
          'startsAt': _startsAt,
          'minutes': _int(5, 240, 'Session length in minutes.'),
          'note': {
            'type': 'string',
            'maxLength': 280,
            'description': 'Optional note shown to the crew.',
          },
        },
        ['startsAt', 'minutes'],
      ),
    ),
  ]);

  static final Map<String, ToolDefinition> _byName = {
    for (final t in all) t.name: t,
  };

  /// All tool names, in registry order.
  static List<String> get names => [for (final t in all) t.name];

  /// The tool for [name], or null when it is not registered.
  static ToolDefinition? byName(String name) => _byName[name];

  static bool contains(String name) => _byName.containsKey(name);

  /// Risk for [name]. Unknown tools are treated as destructive so callers
  /// fail safe.
  static ToolRisk riskOf(String name) =>
      _byName[name]?.risk ?? ToolRisk.destructive;

  /// JSON list of every tool, matching `tools` in `_shared/tools.json`.
  static List<Map<String, Object?>> toJson() =>
      [for (final t in all) t.toJson()];
}
