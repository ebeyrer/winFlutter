/// The plan of one day that the coach proposes (the shared contract).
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
///   "focusBlocks": [{ "startsAt": "2026-12-15T09:00:00.000",
///                     "minutes": 30, "taskId": "…" }],
///   "notes": [{ "text": "…", "citations": ["ledger:…"] }]
/// }
/// ```
///
/// A citation is the id of a day (`day:YYYY-MM-DD`) or a ledger row
/// (`ledger:<taskId>:YYYY-MM-DD`) that was in the context of the plan.
///
/// The integrator may replace this file with the shared Dart models of the
/// tool registry. Keep the JSON keys the same.
library;

/// Where a plan came from.
enum PlanSource {
  heuristic('heuristic'),
  server('server'),
  onDevice('on_device');

  const PlanSource(this.wire);

  /// The value in JSON.
  final String wire;

  static PlanSource fromWire(String raw) {
    for (final s in PlanSource.values) {
      if (s.wire == raw) return s;
    }
    throw FormatException('Unknown plan source: $raw');
  }
}

/// The largest number of Must-Wins in one plan.
const int kMaxMustWins = 3;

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
  final List<String> citations;

  Map<String, Object?> toJson() => {
        if (taskId != null) 'taskId': taskId,
        'title': title,
        if (estimateMinutes != null) 'estimateMinutes': estimateMinutes,
        'reason': reason,
        'citations': List<String>.of(citations),
      };

  factory PlanItem.fromJson(Map<String, Object?> json) => PlanItem(
        taskId: json['taskId'] as String?,
        title: json['title'] as String,
        estimateMinutes: (json['estimateMinutes'] as num?)?.toInt(),
        reason: json['reason'] as String,
        citations: _strings(json['citations']),
      );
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
        'startsAt': startsAt.toIso8601String(),
        'minutes': minutes,
        if (taskId != null) 'taskId': taskId,
      };

  factory FocusBlock.fromJson(Map<String, Object?> json) => FocusBlock(
        startsAt: DateTime.parse(json['startsAt'] as String),
        minutes: (json['minutes'] as num).toInt(),
        taskId: json['taskId'] as String?,
      );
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

  factory PlanNote.fromJson(Map<String, Object?> json) => PlanNote(
        text: json['text'] as String,
        citations: _strings(json['citations']),
      );
}

class PlanProposal {
  const PlanProposal({
    required this.source,
    required this.capacityMinutes,
    this.mustWins = const [],
    this.niceToDos = const [],
    this.focusBlocks = const [],
    this.notes = const [],
  }) : assert(mustWins.length <= kMaxMustWins);

  final PlanSource source;
  final int capacityMinutes;
  final List<PlanItem> mustWins;
  final List<PlanItem> niceToDos;
  final List<FocusBlock> focusBlocks;
  final List<PlanNote> notes;

  /// All citations of the items and the notes.
  Set<String> get allCitations => {
        for (final i in mustWins) ...i.citations,
        for (final i in niceToDos) ...i.citations,
        for (final n in notes) ...n.citations,
      };

  Map<String, Object?> toJson() => {
        'source': source.wire,
        'capacityMinutes': capacityMinutes,
        'mustWins': [for (final i in mustWins) i.toJson()],
        'niceToDos': [for (final i in niceToDos) i.toJson()],
        'focusBlocks': [for (final b in focusBlocks) b.toJson()],
        'notes': [for (final n in notes) n.toJson()],
      };

  /// Parses a proposal. More than [kMaxMustWins] Must-Wins are cut.
  factory PlanProposal.fromJson(Map<String, Object?> json) {
    List<Map<String, Object?>> maps(Object? raw) => [
          for (final v in (raw as List<Object?>?) ?? const [])
            (v as Map).cast<String, Object?>(),
        ];
    final mustWins = [
      for (final m in maps(json['mustWins'])) PlanItem.fromJson(m),
    ];
    return PlanProposal(
      source: PlanSource.fromWire(json['source'] as String),
      capacityMinutes: (json['capacityMinutes'] as num).toInt(),
      mustWins: mustWins.take(kMaxMustWins).toList(),
      niceToDos: [
        for (final m in maps(json['niceToDos'])) PlanItem.fromJson(m),
      ],
      focusBlocks: [
        for (final m in maps(json['focusBlocks'])) FocusBlock.fromJson(m),
      ],
      notes: [for (final m in maps(json['notes'])) PlanNote.fromJson(m)],
    );
  }
}

List<String> _strings(Object? raw) => [
      for (final v in (raw as List<Object?>?) ?? const []) v as String,
    ];
