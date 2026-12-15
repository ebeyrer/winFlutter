/// The plan of one day that the coach proposes (the shared contract).
///
/// This is the only Dart copy of the `PlanProposal` model. The schema it must
/// satisfy is `PLAN_PROPOSAL_SCHEMA` in `supabase/functions/_shared/tools.ts`
/// (exported to `tools.json` as `planProposalSchema`). The contract test
/// `test/assistant/tool_registry_contract_test.dart` checks the keys against
/// that schema, and `supabase/functions/_shared/plan_goldens_test.ts`
/// validates every heuristic golden against it.
///
/// The JSON shape is the same for every planner (on device, server and
/// heuristic):
///
/// ```json
/// {
///   "source": "heuristic" | "server" | "on_device",
///   "capacityMinutes": 120,
///   "mustWins":  [{ "taskId": "…", "title": "…", "estimateMinutes": 30,
///                   "reason": "…", "citations": ["day:2026-12-14"] }],
///   "niceToDos": [ same shape ],
///   "focusBlocks": [{ "startsAt": "2026-12-15T09:00:00.000-05:00",
///                     "minutes": 30, "taskId": "…" }],
///   "notes": [{ "text": "…", "citations": ["ledger:…"] }]
/// }
/// ```
///
/// A citation is the id of a day (`day:YYYY-MM-DD`) or a ledger row
/// (`ledger:<taskId>:YYYY-MM-DD`) that was in the context of the plan.
library;

/// The largest number of Must-Wins in one plan.
const int kMaxMustWins = 3;

/// The largest task estimate, in minutes (one day). It matches the
/// `tasks.estimated_minutes` check (null or 1..1440), `task.setEstimate` and
/// `PlanItem.estimateMinutes` in PLAN_PROPOSAL_SCHEMA
/// (`MAX_ESTIMATE_MINUTES` in `supabase/functions/_shared/tools.ts`).
const int kMaxEstimateMinutes = 1440;

/// Where a plan came from.
enum PlanSource {
  heuristic('heuristic'),
  server('server'),
  onDevice('on_device');

  const PlanSource(this.jsonValue);

  /// The value in JSON.
  final String jsonValue;

  /// Returns null for anything that is not a known source.
  static PlanSource? fromJson(Object? raw) {
    for (final s in PlanSource.values) {
      if (s.jsonValue == raw) return s;
    }
    return null;
  }
}

int? _asInt(Object? raw) {
  if (raw is int) return raw;
  if (raw is num && raw.isFinite && raw == raw.roundToDouble()) {
    return raw.toInt();
  }
  return null;
}

String? _nonEmpty(Object? raw) {
  if (raw is! String) return null;
  final t = raw.trim();
  return t.isEmpty ? null : t;
}

List<String> _asStringList(Object? raw) {
  if (raw is! List) return const [];
  return [
    for (final v in raw)
      if (v is String && v.trim().isNotEmpty) v.trim(),
  ];
}

/// RFC 3339 date-time with an explicit offset, as `format: "date-time"` in
/// the shared schema requires. Local times keep their wall-clock value and
/// gain the local offset (`2026-12-15T09:00:00.000-05:00`); UTC times end
/// in `Z`.
String rfc3339(DateTime t) {
  if (t.isUtc) return t.toIso8601String();
  final offset = t.timeZoneOffset;
  final sign = offset.isNegative ? '-' : '+';
  final abs = offset.abs();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.toIso8601String()}$sign${two(abs.inHours)}:'
      '${two(abs.inMinutes.remainder(60))}';
}

/// A task in a plan (a Must-Win or a Nice-to-Do).
class PlanItem {
  const PlanItem({
    this.taskId,
    required this.title,
    this.estimateMinutes,
    required this.reason,
    this.citations = const [],
  });

  /// The id of an existing task. Null for a new task.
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
        'citations': List<String>.of(citations),
      };

  /// Returns null when the item has no usable title or reason (the same rule
  /// as `validatePlanProposal` on the server).
  static PlanItem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, Object?>.from(raw);
    final title = _nonEmpty(map['title']);
    final reason = _nonEmpty(map['reason']);
    if (title == null || reason == null) return null;
    final estimate = _asInt(map['estimateMinutes']);
    return PlanItem(
      taskId: _nonEmpty(map['taskId']),
      title: title,
      estimateMinutes: estimate != null && estimate > 0 ? estimate : null,
      reason: reason,
      citations: _asStringList(map['citations']),
    );
  }
}

/// A time block for focused work.
class FocusBlock {
  const FocusBlock({
    required this.startsAt,
    required this.minutes,
    this.taskId,
  });

  final DateTime startsAt;
  final int minutes;
  final String? taskId;

  DateTime get endsAt => startsAt.add(Duration(minutes: minutes));

  Map<String, Object?> toJson() => {
        'startsAt': rfc3339(startsAt),
        'minutes': minutes,
        if (taskId != null) 'taskId': taskId,
      };

  static FocusBlock? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, Object?>.from(raw);
    final startsRaw = map['startsAt'];
    var startsAt = startsRaw is String ? DateTime.tryParse(startsRaw) : null;
    // A numeric offset (`-05:00`) is a local wall-clock time: show it in the
    // local zone. Only an explicit `Z` stays UTC.
    if (startsAt != null &&
        startsAt.isUtc &&
        !(startsRaw as String).trim().toUpperCase().endsWith('Z')) {
      startsAt = startsAt.toLocal();
    }
    final minutes = _asInt(map['minutes']);
    if (startsAt == null || minutes == null || minutes <= 0) return null;
    return FocusBlock(
      startsAt: startsAt,
      minutes: minutes,
      taskId: _nonEmpty(map['taskId']),
    );
  }
}

/// A short coach note. A note with a number cites its sources.
class PlanNote {
  const PlanNote({required this.text, this.citations = const []});

  final String text;
  final List<String> citations;

  Map<String, Object?> toJson() => {
        'text': text,
        'citations': List<String>.of(citations),
      };

  static PlanNote? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, Object?>.from(raw);
    final text = _nonEmpty(map['text']);
    if (text == null) return null;
    return PlanNote(text: text, citations: _asStringList(map['citations']));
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
  }) : assert(mustWins.length <= kMaxMustWins);

  /// Hard cap on Must-Wins in any plan.
  static const int maxMustWins = kMaxMustWins;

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
      if (list is List) {
        for (final item in list) {
          final parsed = parse(item);
          if (parsed != null) out.add(parsed);
        }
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
