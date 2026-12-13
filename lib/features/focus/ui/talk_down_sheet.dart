import 'dart:async';

import 'package:flutter/material.dart';

import '../../../data/social/social_models.dart';
import '../../../data/social/social_repository.dart';
import '../../../ui/spacing.dart';
import 'crew_exit_widgets.dart';

/// The result of the talk-down step (crew v2 R8).
enum TalkDownOutcome {
  /// The user stays. The session goes on.
  stay,

  /// The window ended (or every crew member answered) and the user ends.
  endAnyway,

  /// The exit request could not go out. The caller runs the old end flow.
  fallback,

  /// The user asks the crew to excuse them (R17).
  emergency,
}

/// "Your crew has 60 seconds to talk you down."
///
/// It shows the live answers of the crew. "End anyway" works only after the
/// window, or as soon as every crew member answered.
class TalkDownSheet extends StatefulWidget {
  const TalkDownSheet({
    super.key,
    required this.repository,
    required this.request,
    required this.crew,
    required this.plannedEndAt,
    this.window = maxWindow,
    this.pollInterval = const Duration(seconds: 2),
    this.showEmergency = true,
  });

  /// The talk-down window. Never longer than 60 s.
  static const Duration maxWindow = Duration(seconds: 60);

  /// The longest wait for the server to accept the request.
  static const Duration requestTimeout = Duration(seconds: 8);

  final SocialRepository repository;
  final ExitRequest request;

  /// The crew members. It can be empty if the app does not know them (for
  /// example after a restart); then the sheet lists the answers only.
  final List<Profile> crew;
  final DateTime plannedEndAt;
  final Duration window;
  final Duration pollInterval;
  final bool showEmergency;

  /// Sends the exit request and shows the sheet.
  ///
  /// If the request fails (offline, server error), it shows nothing and
  /// returns [TalkDownOutcome.fallback]: the user is never trapped.
  /// A swipe down counts as "I'll stay". On "stay" the request is withdrawn.
  static Future<TalkDownOutcome> show(
    BuildContext context, {
    required SocialRepository repository,
    required String sessionId,
    required List<Profile> crew,
    required DateTime plannedEndAt,
    Duration pollInterval = const Duration(seconds: 2),
  }) async {
    ExitRequest request;
    try {
      request = await repository
          .requestExit(sessionId, ExitRequestKind.talkDown)
          .timeout(requestTimeout);
    } catch (_) {
      return TalkDownOutcome.fallback;
    }
    if (!context.mounted) return TalkDownOutcome.stay;
    final result = await showModalBottomSheet<TalkDownOutcome>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      // Cover the tab bar: this is a full-attention moment.
      useRootNavigator: true,
      builder: (ctx) => TalkDownSheet(
        repository: repository,
        request: request,
        crew: crew,
        plannedEndAt: plannedEndAt,
        pollInterval: pollInterval,
      ),
    );
    final outcome = result ?? TalkDownOutcome.stay;
    if (outcome == TalkDownOutcome.stay) {
      // Best effort. The request expires on the server anyway.
      unawaited(
        repository
            .withdrawExitRequest(request.id)
            .then((_) {}, onError: (_) {}),
      );
    }
    return outcome;
  }

  @override
  State<TalkDownSheet> createState() => _TalkDownSheetState();
}

class _TalkDownSheetState extends State<TalkDownSheet> {
  late ExitRequest _request = widget.request;
  late final DateTime _openedAt = DateTime.now();
  Timer? _tick;
  Timer? _poll;
  int _ticks = 0;
  bool _polling = false;

  Duration get _window => widget.window > TalkDownSheet.maxWindow
      ? TalkDownSheet.maxWindow
      : widget.window;

  int get _secondsLeft {
    // Timers stop while the app is in the background. The wall clock does
    // not. Use the larger of the two.
    final wall = DateTime.now().difference(_openedAt).inSeconds;
    final elapsed = wall > _ticks ? wall : _ticks;
    final left = _window.inSeconds - elapsed;
    return left < 0 ? 0 : left;
  }

  bool get _closedOnServer => _request.status != ExitRequestStatus.pending;

  bool get _windowOver => _secondsLeft <= 0 || _closedOnServer;

  Map<String, ExitResponseKind> get _answers => {
        for (final r in _request.responses) r.member.userId: r.response,
      };

  bool get _everyoneAnswered {
    final answers = _answers;
    if (widget.crew.isEmpty) return false;
    return widget.crew.every((p) => answers.containsKey(p.userId));
  }

  bool get _canEnd => _windowOver || _everyoneAnswered;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final wasOver = _windowOver;
      setState(() => _ticks++);
      if (!wasOver && _windowOver) {
        // One last read for the late answers, then stop.
        unawaited(_refresh());
        _poll?.cancel();
        _tick?.cancel();
      }
    });
    _poll = Timer.periodic(widget.pollInterval, (_) => unawaited(_refresh()));
  }

  Future<void> _refresh() async {
    if (_polling) return;
    _polling = true;
    try {
      final next = await widget.repository.exitRequestStatus(_request.id);
      if (next != null && mounted) setState(() => _request = next);
    } catch (_) {
      // Ignore. The next poll tries again; the window still ends.
    } finally {
      _polling = false;
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    _poll?.cancel();
    super.dispose();
  }

  /// The crew rows: the known crew first, then any other person who answered.
  List<(String label, ExitResponseKind? answer)> _rows() {
    final byMember = {
      for (final r in _request.responses) r.member.userId: r,
    };
    // The answer has the real name, also for a crew member that is not a
    // known friend.
    final rows = <(String, ExitResponseKind?)>[
      for (final p in widget.crew)
        (
          byMember[p.userId]?.member.label ?? p.label,
          byMember[p.userId]?.response,
        ),
    ];
    final known = {for (final p in widget.crew) p.userId};
    for (final r in _request.responses) {
      if (!known.contains(r.member.userId)) {
        rows.add((r.member.label, r.response));
      }
    }
    return rows;
  }

  String? _stayHeadline() {
    final stayers = [
      for (final r in _request.responses)
        if (r.response == ExitResponseKind.stay) r.member.label,
    ];
    if (stayers.isEmpty) return null;
    final who = stayers.length == 1
        ? stayers.first
        : '${stayers.first} +${stayers.length - 1}';
    final left = minutesLeftUntil(widget.plannedEndAt, DateTime.now());
    final tail = left > 0 ? " — you've got $left min left" : '';
    return '$who: Stay 💪$tail';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final rows = _rows();
    final stay = _stayHeadline();
    final secondsLeft = _closedOnServer ? 0 : _secondsLeft;
    // Short phones (iPhone SE): a smaller ring and gaps keep the buttons
    // on screen.
    final compact = MediaQuery.sizeOf(context).height < 700;
    final gap = compact ? Gap.h16 : Gap.h24;

    final String status;
    if (_everyoneAnswered && !_windowOver) {
      status = 'Everyone answered.';
    } else if (_windowOver) {
      status = 'Time’s up. You can still stay.';
    } else {
      status = 'They see your request now. Give them a moment.';
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.s24,
        0,
        AppSpace.s24,
        AppSpace.s24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            // The break keeps "down" off a line of its own.
            'Your crew has ${_window.inSeconds} seconds\nto talk you down',
            textAlign: TextAlign.center,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          Gap.h8,
          Text(
            status,
            key: const Key('talk_down_status'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          gap,
          Center(
            child: CountdownRing(
              secondsLeft: secondsLeft,
              totalSeconds: _window.inSeconds,
              size: compact ? 88 : 112,
            ),
          ),
          if (stay != null) ...[
            gap,
            Container(
              key: const Key('talk_down_stay_banner'),
              padding: const EdgeInsets.all(AppSpace.s16),
              decoration: BoxDecoration(
                color: scheme.primaryContainer,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                stay,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: scheme.onPrimaryContainer,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
          gap,
          Text(
            'YOUR CREW',
            style: theme.textTheme.labelMedium?.copyWith(
              color: scheme.onSurfaceVariant,
              letterSpacing: 1.1,
              fontWeight: FontWeight.w700,
            ),
          ),
          Gap.h8,
          if (rows.isEmpty)
            Text(
              'Waiting for your crew…',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
                fontStyle: FontStyle.italic,
              ),
            )
          else
            for (final r in rows) CrewAnswerRow(label: r.$1, answer: r.$2),
          gap,
          FilledButton(
            key: const Key('talk_down_stay'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            onPressed: () => Navigator.of(context).pop(TalkDownOutcome.stay),
            child: const Text('I’ll stay'),
          ),
          Gap.h12,
          OutlinedButton(
            key: const Key('talk_down_end'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              foregroundColor: scheme.error,
            ),
            onPressed: _canEnd
                ? () => Navigator.of(context).pop(TalkDownOutcome.endAnyway)
                : null,
            child: Text(
              _canEnd ? 'End anyway' : 'End anyway in ${secondsLeft}s',
            ),
          ),
          if (widget.showEmergency) ...[
            Gap.h8,
            TextButton(
              key: const Key('talk_down_emergency'),
              onPressed: () =>
                  Navigator.of(context).pop(TalkDownOutcome.emergency),
              child: const Text('Emergency? Ask your crew to excuse you'),
            ),
          ],
        ],
      ),
    );
  }
}
