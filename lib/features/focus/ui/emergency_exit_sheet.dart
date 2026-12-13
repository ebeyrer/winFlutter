import 'dart:async';

import 'package:flutter/material.dart';

import '../../../data/social/social_models.dart';
import '../../../data/social/social_repository.dart';
import '../../../ui/spacing.dart';
import 'crew_exit_widgets.dart';

enum _Phase { compose, sending, waiting, approved, closed }

/// "Emergency? Ask your crew to excuse you" (crew v2 R17).
///
/// The first crew member who taps "Let go" excuses the user. Then the
/// session ends as an approved exit: no alert, no streak reset, no stake.
/// The sheet returns true only when the crew approved the exit and the user
/// tapped "End my session".
class EmergencyExitSheet extends StatefulWidget {
  const EmergencyExitSheet({
    super.key,
    required this.repository,
    required this.sessionId,
    this.pollInterval = const Duration(seconds: 3),
    this.maxWait = maxWaitDefault,
  });

  /// The request expires on the server after 5 minutes.
  static const Duration maxWaitDefault = Duration(minutes: 5);
  static const int maxReasonLength = 140;

  final SocialRepository repository;
  final String sessionId;
  final Duration pollInterval;
  final Duration maxWait;

  static Future<bool> show(
    BuildContext context, {
    required SocialRepository repository,
    required String sessionId,
  }) async {
    final result = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => EmergencyExitSheet(
        repository: repository,
        sessionId: sessionId,
      ),
    );
    return result == true;
  }

  @override
  State<EmergencyExitSheet> createState() => _EmergencyExitSheetState();
}

class _EmergencyExitSheetState extends State<EmergencyExitSheet> {
  final _reason = TextEditingController();
  _Phase _phase = _Phase.compose;
  int? _left;
  bool _leftFailed = false;
  String? _error;
  ExitRequest? _request;
  DateTime? _sentAt;
  int _ticks = 0;
  Timer? _tick;
  Timer? _poll;
  bool _polling = false;
  bool _resolved = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadLeft());
  }

  Future<void> _loadLeft() async {
    try {
      final left = await widget.repository.emergencyExitsLeft();
      if (mounted) setState(() => _left = left);
    } catch (_) {
      if (mounted) setState(() => _leftFailed = true);
    }
  }

  int get _secondsLeft {
    final sent = _sentAt;
    if (sent == null) return widget.maxWait.inSeconds;
    final wall = DateTime.now().difference(sent).inSeconds;
    final elapsed = wall > _ticks ? wall : _ticks;
    final left = widget.maxWait.inSeconds - elapsed;
    return left < 0 ? 0 : left;
  }

  Future<void> _send() async {
    setState(() {
      _phase = _Phase.sending;
      _error = null;
    });
    try {
      final req = await widget.repository.requestExit(
        widget.sessionId,
        ExitRequestKind.emergency,
        reason: _reason.text.trim().isEmpty ? null : _reason.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        _request = req;
        _sentAt = DateTime.now();
        _phase = _Phase.waiting;
      });
      _startWaiting();
      _apply(req);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.compose;
        if (isEmergencyLimitError(e)) {
          _left = 0;
          _error = emergencyLimitText;
        } else {
          _error = 'Couldn’t reach your crew. Check your connection and try '
              'again.';
        }
      });
    }
  }

  void _startWaiting() {
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _ticks++);
      if (_secondsLeft <= 0 && _phase == _Phase.waiting) {
        unawaited(_refresh());
        _stopTimers();
        setState(() => _phase = _Phase.closed);
      }
    });
    _poll = Timer.periodic(widget.pollInterval, (_) => unawaited(_refresh()));
  }

  void _stopTimers() {
    _tick?.cancel();
    _poll?.cancel();
  }

  Future<void> _refresh() async {
    final id = _request?.id;
    if (id == null || _polling) return;
    _polling = true;
    try {
      final next = await widget.repository.exitRequestStatus(id);
      if (next != null && mounted) _apply(next);
    } catch (_) {
      // Ignore. The next poll tries again.
    } finally {
      _polling = false;
    }
  }

  void _apply(ExitRequest req) {
    setState(() {
      _request = req;
      switch (req.status) {
        case ExitRequestStatus.approved:
        case ExitRequestStatus.used:
          _phase = _Phase.approved;
          _stopTimers();
        case ExitRequestStatus.expired:
        case ExitRequestStatus.withdrawn:
          if (_phase != _Phase.approved) _phase = _Phase.closed;
          _stopTimers();
        case ExitRequestStatus.pending:
          break;
      }
    });
  }

  Future<void> _cancel() async {
    final id = _request?.id;
    _resolved = true;
    Navigator.of(context).pop(false);
    if (id != null && _phase == _Phase.waiting) {
      try {
        await widget.repository.withdrawExitRequest(id);
      } catch (_) {
        // Best effort. The request expires on the server.
      }
    }
  }

  @override
  void dispose() {
    _stopTimers();
    // A swipe down while waiting withdraws the request.
    final id = _request?.id;
    if (!_resolved && id != null && _phase == _Phase.waiting) {
      unawaited(
        widget.repository.withdrawExitRequest(id).then((_) {}, onError: (_) {}),
      );
    }
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        AppSpace.s24,
        0,
        AppSpace.s24,
        AppSpace.s24 + bottom,
      ),
      child: AnimatedSize(
        duration: const Duration(milliseconds: 200),
        alignment: Alignment.topCenter,
        child: switch (_phase) {
          _Phase.compose || _Phase.sending => _compose(context),
          _Phase.waiting => _waiting(context),
          _Phase.approved => _approved(context),
          _Phase.closed => _closed(context),
        },
      ),
    );
  }

  Widget _title(BuildContext context, String text) {
    return Text(
      text,
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w800,
          ),
    );
  }

  Widget _compose(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final left = _left;
    final noneLeft = left != null && left <= 0;
    final sending = _phase == _Phase.sending;
    return Column(
      key: const Key('emergency_compose'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _title(context, 'Ask your crew to excuse you'),
        Gap.h8,
        Text(
          'For real emergencies. The first crew member who taps “Let go” '
          'excuses you: no alert, no streak reset, no stake.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        Gap.h24,
        TextField(
          key: const Key('emergency_reason'),
          controller: _reason,
          enabled: !sending && !noneLeft,
          maxLength: EmergencyExitSheet.maxReasonLength,
          minLines: 2,
          maxLines: 3,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'What’s going on? (optional)',
            hintText: 'My kid is sick, I need to leave',
            border: OutlineInputBorder(),
          ),
        ),
        Gap.h8,
        Row(
          children: [
            Icon(
              Icons.health_and_safety_outlined,
              size: 18,
              color: noneLeft ? scheme.error : scheme.onSurfaceVariant,
            ),
            Gap.w8,
            Expanded(
              child: Text(
                left != null
                    ? emergencyExitsLeftText(left)
                    : _leftFailed
                        ? 'Up to 3 emergency exits every 30 days'
                        : 'Checking your emergency exits…',
                key: const Key('emergency_left'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: noneLeft ? scheme.error : scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        if (_error != null || noneLeft) ...[
          Gap.h12,
          Container(
            padding: const EdgeInsets.all(AppSpace.s12),
            decoration: BoxDecoration(
              color: scheme.errorContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              _error ?? emergencyLimitText,
              key: const Key('emergency_error'),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onErrorContainer,
              ),
            ),
          ),
        ],
        Gap.h24,
        FilledButton(
          key: const Key('emergency_send'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: sending || noneLeft ? null : _send,
          child: sending
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Ask my crew'),
        ),
        Gap.h8,
        TextButton(
          onPressed: sending ? null : _cancel,
          child: const Text('Never mind, I’ll stay'),
        ),
      ],
    );
  }

  Widget _waiting(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final req = _request;
    final reason = _reason.text.trim();
    final stayers = [
      for (final r in req?.responses ?? const <ExitResponse>[])
        if (r.response == ExitResponseKind.stay) r.member.label,
    ];
    return Column(
      key: const Key('emergency_waiting'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _title(context, 'Waiting for your crew'),
        Gap.h8,
        Text(
          'The first “Let go” excuses you. Your session keeps running until '
          'then.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        Gap.h24,
        Center(
          child: CountdownRing(
            secondsLeft: _secondsLeft,
            totalSeconds: widget.maxWait.inSeconds,
          ),
        ),
        if (reason.isNotEmpty) ...[
          Gap.h24,
          Container(
            padding: const EdgeInsets.all(AppSpace.s16),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Text(
              '“$reason”',
              style: theme.textTheme.bodyLarge?.copyWith(
                fontStyle: FontStyle.italic,
              ),
            ),
          ),
        ],
        if (stayers.isNotEmpty) ...[
          Gap.h12,
          Text(
            '${stayers.join(', ')} said Stay 💪. Waiting for a “Let go”.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium,
          ),
        ],
        Gap.h24,
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
          ),
          onPressed: _cancel,
          child: const Text('Never mind, I’ll stay'),
        ),
      ],
    );
  }

  Widget _approved(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    String? who;
    for (final r in _request?.responses ?? const <ExitResponse>[]) {
      if (r.response == ExitResponseKind.release) {
        who = r.member.label;
        break;
      }
    }
    return Column(
      key: const Key('emergency_approved'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(Icons.volunteer_activism, size: 56, color: scheme.primary),
        Gap.h12,
        _title(context,
            who == null ? 'Your crew excused you' : '$who excused you'),
        Gap.h8,
        Text(
          'Go take care of it. No alert, no streak reset.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        Gap.h24,
        FilledButton(
          key: const Key('emergency_end'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: () {
            _resolved = true;
            Navigator.of(context).pop(true);
          },
          child: const Text('End my session'),
        ),
      ],
    );
  }

  Widget _closed(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      key: const Key('emergency_closed'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _title(context, 'No answer in time'),
        Gap.h8,
        Text(
          'Nobody excused you within 5 minutes. Your session keeps running.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        Gap.h24,
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: () {
            _resolved = true;
            Navigator.of(context).pop(false);
          },
          child: const Text('Back to focus'),
        ),
      ],
    );
  }
}
