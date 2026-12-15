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
/// and `supabase/functions/_shared/tools.json` agree.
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
// Schema helpers (kept tiny so the definitions below read like the TS file).

Map<String, Object?> _object(
  Map<String, Object?> properties, {
  List<String> required = const [],
}) =>
    {
      'type': 'object',
      'properties': properties,
      'required': required,
      'additionalProperties': false,
    };

Map<String, Object?> _string({
  int? minLength,
  int? maxLength,
  String? pattern,
  String? format,
  List<String>? enumValues,
  String? description,
}) =>
    {
      'type': 'string',
      if (minLength != null) 'minLength': minLength,
      if (maxLength != null) 'maxLength': maxLength,
      if (pattern != null) 'pattern': pattern,
      if (format != null) 'format': format,
      if (enumValues != null) 'enum': enumValues,
      if (description != null) 'description': description,
    };

Map<String, Object?> _int({int? minimum, int? maximum, String? description}) =>
    {
      'type': 'integer',
      if (minimum != null) 'minimum': minimum,
      if (maximum != null) 'maximum': maximum,
      if (description != null) 'description': description,
    };

const Map<String, Object?> _bool = {'type': 'boolean'};

const String _ymdPattern = r'^\d{4}-\d{2}-\d{2}$';
const List<String> _taskTypes = ['must-win', 'nice-to-do'];

final Map<String, Object?> _title = _string(minLength: 1, maxLength: 140);
final Map<String, Object?> _name = _string(minLength: 1, maxLength: 140);
final Map<String, Object?> _taskId =
    _string(minLength: 1, description: 'Task id from the plan context.');
final Map<String, Object?> _minutes = _int(minimum: 5, maximum: 240);

// ---------------------------------------------------------------------------

/// The full registry, in a stable order: the 9 legacy kinds, then the
/// Daily Coach additions.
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
    ToolDefinition(
      name: 'date.shift',
      description: 'Move the selected day forward or back by a number of days.',
      risk: ToolRisk.read,
      inputSchema: _object(
        {'days': _int(minimum: -365, maximum: 365)},
        required: ['days'],
      ),
    ),
    ToolDefinition(
      name: 'date.set',
      description: 'Select a specific day (YYYY-MM-DD).',
      risk: ToolRisk.read,
      inputSchema: _object(
        {'ymd': _string(pattern: _ymdPattern)},
        required: ['ymd'],
      ),
    ),
    ToolDefinition(
      name: 'habit.create',
      description: 'Create a new habit.',
      risk: ToolRisk.write,
      inputSchema: _object({'name': _name}, required: ['name']),
    ),
    ToolDefinition(
      name: 'task.create',
      description: 'Add a task to the selected day. Defaults to a Must-Win.',
      risk: ToolRisk.write,
      inputSchema: _object(
        {
          'title': _title,
          'taskType': _string(enumValues: _taskTypes),
        },
        required: ['title'],
      ),
    ),
    ToolDefinition(
      name: 'task.setCompleted',
      description: 'Mark a task on the selected day done or not done.',
      risk: ToolRisk.write,
      inputSchema: _object(
        {'title': _title, 'completed': _bool},
        required: ['title', 'completed'],
      ),
    ),
    ToolDefinition(
      name: 'task.delete',
      description: 'Delete a task from the selected day. Always confirmed.',
      risk: ToolRisk.destructive,
      inputSchema: _object({'title': _title}, required: ['title']),
    ),
    ToolDefinition(
      name: 'habit.setCompleted',
      description: 'Mark a habit done or not done for the selected day.',
      risk: ToolRisk.write,
      inputSchema: _object(
        {'name': _name, 'completed': _bool},
        required: ['name', 'completed'],
      ),
    ),
    ToolDefinition(
      name: 'reflection.append',
      description: "Append a line to the selected day's reflection.",
      risk: ToolRisk.write,
      inputSchema: _object(
        {'text': _string(minLength: 1, maxLength: 1500)},
        required: ['text'],
      ),
    ),
    ToolDefinition(
      name: 'reflection.set',
      description: "Replace the selected day's reflection (may be empty).",
      risk: ToolRisk.write,
      inputSchema: _object(
        {'text': _string(maxLength: 4000)},
        required: ['text'],
      ),
    ),
    // --- Daily Coach additions -------------------------------------------
    ToolDefinition(
      name: 'task.setEstimate',
      description: 'Set how many minutes a task is expected to take.',
      risk: ToolRisk.write,
      inputSchema: _object(
        {'title': _title, 'taskId': _taskId, 'minutes': _minutes},
        required: ['title', 'minutes'],
      ),
    ),
    ToolDefinition(
      name: 'task.moveToDate',
      description: 'Move a task from the selected day to another day.',
      risk: ToolRisk.write,
      inputSchema: _object(
        {
          'title': _title,
          'taskId': _taskId,
          'ymd': _string(pattern: _ymdPattern),
        },
        required: ['title', 'ymd'],
      ),
    ),
    ToolDefinition(
      name: 'task.setType',
      description: 'Change a task between Must-Win and Nice-to-Do.',
      risk: ToolRisk.write,
      inputSchema: _object(
        {
          'title': _title,
          'taskId': _taskId,
          'taskType': _string(enumValues: _taskTypes),
        },
        required: ['title', 'taskType'],
      ),
    ),
    ToolDefinition(
      name: 'focus.schedule',
      description: 'Schedule a focus block, optionally for a specific task.',
      risk: ToolRisk.write,
      inputSchema: _object(
        {
          'startsAt': _string(format: 'date-time'),
          'minutes': _minutes,
          'taskId': _taskId,
          'title': _title,
        },
        required: ['startsAt', 'minutes'],
      ),
    ),
    ToolDefinition(
      name: 'crew.suggestSession',
      description:
          'Suggest a shared focus session to your crew. Reaches other people, '
          'so it always needs an explicit tap.',
      risk: ToolRisk.social,
      inputSchema: _object(
        {
          'startsAt': _string(format: 'date-time'),
          'minutes': _minutes,
          'message': _string(maxLength: 280),
        },
        required: ['startsAt', 'minutes'],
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

  /// JSON list of every tool, matching `_shared/tools.json`.
  static List<Map<String, Object?>> toJson() =>
      [for (final t in all) t.toJson()];
}

// ---------------------------------------------------------------------------
// PlanProposal (shared JSON contract).

enum PlanSource {
  heuristic,
  server,
  onDevice;

  static PlanSource? fromJson(Object? raw) => switch (raw) {
        'heuristic' => PlanSource.heuristic,
        'server' => PlanSource.server,
        'on_device' => PlanSource.onDevice,
        _ => null,
      };

  String get jsonValue => switch (this) {
        PlanSource.heuristic => 'heuristic',
        PlanSource.server => 'server',
        PlanSource.onDevice => 'on_device',
      };
}

int? _asInt(Object? raw) {
  if (raw is int) return raw;
  if (raw is num && raw.isFinite && raw == raw.roundToDouble()) {
    return raw.toInt();
  }
  return null;
}

List<String> _asStringList(Object? raw) {
  if (raw is! List) return const [];
  return [
    for (final v in raw)
      if (v is String && v.trim().isNotEmpty) v.trim(),
  ];
}

/// One Must-Win or Nice-to-Do in a plan.
class PlanItem {
  const PlanItem({
    this.taskId,
    required this.title,
    this.estimateMinutes,
    required this.reason,
    this.citations = const [],
  });

  final String? taskId;
  final String title;
  final int? estimateMinutes;
  final String reason;

  /// Ledger row / day ids that were present in the plan context.
  final List<String> citations;

  Map<String, Object?> toJson() => {
        if (taskId != null) 'taskId': taskId,
        'title': title,
        if (estimateMinutes != null) 'estimateMinutes': estimateMinutes,
        'reason': reason,
        'citations': citations,
      };

  /// Returns null when the item has no usable title.
  static PlanItem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, Object?>.from(raw);
    final title = map['title'];
    if (title is! String || title.trim().isEmpty) return null;
    final taskId = map['taskId'];
    final reason = map['reason'];
    final estimate = _asInt(map['estimateMinutes']);
    return PlanItem(
      taskId:
          taskId is String && taskId.trim().isNotEmpty ? taskId.trim() : null,
      title: title.trim(),
      estimateMinutes: estimate != null && estimate > 0 ? estimate : null,
      reason: reason is String ? reason.trim() : '',
      citations: _asStringList(map['citations']),
    );
  }
}

/// A scheduled block of focus time.
class FocusBlock {
  const FocusBlock({
    required this.startsAt,
    required this.minutes,
    this.taskId,
  });

  final DateTime startsAt;
  final int minutes;
  final String? taskId;

  Map<String, Object?> toJson() => {
        'startsAt': startsAt.toIso8601String(),
        'minutes': minutes,
        if (taskId != null) 'taskId': taskId,
      };

  static FocusBlock? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, Object?>.from(raw);
    final startsRaw = map['startsAt'];
    final startsAt = startsRaw is String ? DateTime.tryParse(startsRaw) : null;
    final minutes = _asInt(map['minutes']);
    if (startsAt == null || minutes == null || minutes <= 0) return null;
    final taskId = map['taskId'];
    return FocusBlock(
      startsAt: startsAt,
      minutes: minutes,
      taskId:
          taskId is String && taskId.trim().isNotEmpty ? taskId.trim() : null,
    );
  }
}

/// A short coach note with its sources.
class PlanNote {
  const PlanNote({required this.text, this.citations = const []});

  final String text;
  final List<String> citations;

  Map<String, Object?> toJson() => {'text': text, 'citations': citations};

  static PlanNote? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, Object?>.from(raw);
    final text = map['text'];
    if (text is! String || text.trim().isEmpty) return null;
    return PlanNote(
      text: text.trim(),
      citations: _asStringList(map['citations']),
    );
  }
}

/// A proposed day plan. Never written directly: accepting it turns it into
/// registry tool calls.
class PlanProposal {
  const PlanProposal({
    required this.source,
    required this.capacityMinutes,
    this.mustWins = const [],
    this.niceToDos = const [],
    this.focusBlocks = const [],
    this.notes = const [],
  });

  /// Hard cap on Must-Wins in any plan.
  static const int maxMustWins = 3;

  final PlanSource source;
  final int capacityMinutes;
  final List<PlanItem> mustWins;
  final List<PlanItem> niceToDos;
  final List<FocusBlock> focusBlocks;
  final List<PlanNote> notes;

  /// Every citation id used anywhere in the plan.
  Set<String> get allCitations => {
        for (final i in mustWins) ...i.citations,
        for (final i in niceToDos) ...i.citations,
        for (final n in notes) ...n.citations,
      };

  Map<String, Object?> toJson() => {
        'source': source.jsonValue,
        'capacityMinutes': capacityMinutes,
        'mustWins': [for (final i in mustWins) i.toJson()],
        'niceToDos': [for (final i in niceToDos) i.toJson()],
        'focusBlocks': [for (final b in focusBlocks) b.toJson()],
        'notes': [for (final n in notes) n.toJson()],
      };

  /// Lenient parse: invalid entries are dropped and Must-Wins are clamped to
  /// [maxMustWins]. Returns null when `source` or `capacityMinutes` is
  /// missing or invalid.
  static PlanProposal? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, Object?>.from(raw);
    final source = PlanSource.fromJson(map['source']);
    final capacity = _asInt(map['capacityMinutes']);
    if (source == null || capacity == null || capacity < 0) return null;

    List<T> parseList<T extends Object>(
      Object? list,
      T? Function(Object?) parse,
    ) {
      final out = <T>[];
      if (list is! List) return List<T>.unmodifiable(out);
      for (final item in list) {
        final parsed = parse(item);
        if (parsed != null) out.add(parsed);
      }
      return List<T>.unmodifiable(out);
    }

    final mustWins = parseList<PlanItem>(map['mustWins'], PlanItem.fromJson);
    return PlanProposal(
      source: source,
      capacityMinutes: capacity,
      mustWins: List<PlanItem>.unmodifiable(mustWins.take(maxMustWins)),
      niceToDos: parseList<PlanItem>(map['niceToDos'], PlanItem.fromJson),
      focusBlocks:
          parseList<FocusBlock>(map['focusBlocks'], FocusBlock.fromJson),
      notes: parseList<PlanNote>(map['notes'], PlanNote.fromJson),
    );
  }
}
