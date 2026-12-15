import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../data/social/social_models.dart';
import '../../../data/social/social_providers.dart';
import '../../../ui/spacing.dart';
import '../../focus/ui/crew_exit_widgets.dart';

/// The data of the exit request screen.
class ExitRequestView {
  const ExitRequestView({
    required this.request,
    this.owner,
    this.plannedEndAt,
    this.myAnswer,
    this.myUserId,
  });

  final ExitRequest request;

  /// The person who wants out, if the app can find them.
  final Profile? owner;
  final DateTime? plannedEndAt;

  /// My answer, or null.
  final ExitResponseKind? myAnswer;
  final String? myUserId;
}

/// AutoDispose: a push tap loads fresh data.
final exitRequestViewProvider = FutureProvider.autoDispose
    .family<ExitRequestView?, String>((ref, id) async {
  ref.watch(socialUserIdProvider);
  final repo = ref.watch(socialRepositoryProvider);
  if (repo == null) return null;
  final request = await repo.exitRequestStatus(id);
  if (request == null) return null;

  // The request has no name. The open crew sessions of my friends have it.
  CrewActivity? activity;
  try {
    final list = await repo.crewActivity();
    for (final a in list) {
      if ((request.sessionId != null && a.sessionId == request.sessionId) ||
          (request.ownerId != null && a.owner.userId == request.ownerId)) {
        activity = a;
        break;
      }
    }
    // Without ids, a single open session is the one that asks.
    if (activity == null &&
        request.sessionId == null &&
        request.ownerId == null &&
        list.length == 1) {
      activity = list.single;
    }
  } catch (_) {
    // Show the request without the name.
  }

  final me = await ref.watch(myProfileProvider.future);
  ExitResponseKind? mine;
  for (final r in request.responses) {
    if (r.member.userId == me?.userId) mine = r.response;
  }
  return ExitRequestView(
    request: request,
    owner: activity?.owner,
    plannedEndAt: activity?.plannedEndAt,
    myAnswer: mine,
    myUserId: me?.userId,
  );
});

/// A crew member answers an exit request: "Sam wants out — 22 min left".
///
/// Route: `/crew/exit/:id` (the `exit_request` push opens it).
class ExitRequestScreen extends ConsumerStatefulWidget {
  const ExitRequestScreen({super.key, required this.requestId});

  final String requestId;

  @override
  ConsumerState<ExitRequestScreen> createState() => _ExitRequestScreenState();
}

class _ExitRequestScreenState extends ConsumerState<ExitRequestScreen> {
  bool _sending = false;
  ExitResponseKind? _sent;

  Future<void> _answer(ExitResponseKind r) async {
    final repo = ref.read(socialRepositoryProvider);
    if (repo == null) return;
    setState(() => _sending = true);
    try {
      await repo.respondExitRequest(widget.requestId, r);
      if (!mounted) return;
      setState(() => _sent = r);
      ref.invalidate(exitRequestViewProvider(widget.requestId));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(crewExitErrorMessage(e))),
      );
      // The request may have closed meanwhile. Show its real state.
      ref.invalidate(exitRequestViewProvider(widget.requestId));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(exitRequestViewProvider(widget.requestId));
    return Scaffold(
      // A push can open this screen with nothing under it. The close button
      // then goes to the Crew tab.
      appBar: AppBar(
        title: const Text('Crew'),
        leading: IconButton(
          tooltip: 'Close',
          icon: const Icon(Icons.close),
          onPressed: () => _leave(context),
        ),
      ),
      body: SafeArea(
        child: async.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, __) => _Message(
            text: 'Couldn’t load this request.',
            onRetry: () =>
                ref.invalidate(exitRequestViewProvider(widget.requestId)),
            onDone: () => _leave(context),
          ),
          data: (view) => view == null
              ? _Message(
                  text: 'This request is no longer available.',
                  onDone: () => _leave(context),
                )
              : _body(context, view),
        ),
      ),
    );
  }

  static void _leave(BuildContext context) {
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
    } else {
      router.go('/crew');
    }
  }

  Widget _body(BuildContext context, ExitRequestView view) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final req = view.request;
    final name = view.owner?.label ?? 'Your friend';
    final emergency = req.kind == ExitRequestKind.emergency;
    final end = view.plannedEndAt;
    final left = end == null ? null : minutesLeftUntil(end, DateTime.now());
    final answer = _sent ?? view.myAnswer;
    final open = req.status == ExitRequestStatus.pending;

    final String? closedText = switch (req.status) {
      ExitRequestStatus.pending => null,
      ExitRequestStatus.withdrawn => '$name decided to stay.',
      ExitRequestStatus.approved ||
      ExitRequestStatus.used =>
        emergency ? '$name was excused.' : 'This request is over.',
      ExitRequestStatus.expired => 'This request is over.',
    };

    // Once the request ends, the header says so: "Talk them down ... right
    // now" is wrong there.
    final headline = !open
        ? (emergency
            ? '$name asked to be excused'
            : '$name wanted out')
        : emergency
            ? '$name asks to be excused'
            : (left != null && left > 0
                ? '$name wants out — $left min left'
                : '$name wants out');
    final sub = !open
        ? 'Nothing to answer now.'
        : emergency
            ? 'An emergency exit. If you let go, $name ends with no alert and '
                'no streak reset.'
            : 'Talk them down. Your answer shows on their screen right now.';

    return ListView(
      padding: const EdgeInsets.all(AppSpace.s24),
      children: [
        Center(child: CrewMemberAvatar(label: name, size: 72)),
        Gap.h16,
        Text(
          headline,
          key: const Key('exit_request_headline'),
          textAlign: TextAlign.center,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        Gap.h8,
        Text(
          sub,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        if (req.reason != null && req.reason!.trim().isNotEmpty) ...[
          Gap.h16,
          Container(
            padding: const EdgeInsets.all(AppSpace.s16),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Text(
              '“${req.reason!.trim()}”',
              style: theme.textTheme.bodyLarge?.copyWith(
                fontStyle: FontStyle.italic,
              ),
            ),
          ),
        ],
        if (req.responses.isNotEmpty) ...[
          Gap.h24,
          Text(
            'ANSWERS',
            style: theme.textTheme.labelMedium?.copyWith(
              color: scheme.onSurfaceVariant,
              letterSpacing: 1.1,
              fontWeight: FontWeight.w700,
            ),
          ),
          Gap.h8,
          for (final r in req.responses)
            CrewAnswerRow(
              label: r.member.userId == view.myUserId ? 'You' : r.member.label,
              answer: r.response,
            ),
        ],
        Gap.h24,
        if (closedText != null && answer == null)
          Text(
            closedText,
            key: const Key('exit_request_closed'),
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium,
          )
        else if (answer != null)
          Container(
            key: const Key('exit_request_answered'),
            padding: const EdgeInsets.all(AppSpace.s16),
            decoration: BoxDecoration(
              color: answer == ExitResponseKind.stay
                  ? scheme.primaryContainer
                  : scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Text(
              answer == ExitResponseKind.stay
                  ? 'You said Stay 💪. $name sees it now.'
                  : (emergency
                      ? 'You let $name go. Hope all is well.'
                      : 'You said Let go.'),
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          )
        else ...[
          FilledButton(
            key: const Key('exit_request_stay'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(56),
              textStyle: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            onPressed:
                _sending || !open ? null : () => _answer(ExitResponseKind.stay),
            child: const Text('Stay 💪'),
          ),
          Gap.h12,
          OutlinedButton(
            key: const Key('exit_request_release'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(56),
            ),
            onPressed: _sending || !open
                ? null
                : () => _answer(ExitResponseKind.release),
            child: const Text('Let go'),
          ),
        ],
        // The server lets a crew member change the answer while it is open.
        if (answer != null && open) ...[
          Gap.h8,
          TextButton(
            key: const Key('exit_request_change'),
            onPressed: _sending
                ? null
                : () => _answer(
                      answer == ExitResponseKind.stay
                          ? ExitResponseKind.release
                          : ExitResponseKind.stay,
                    ),
            child: Text(
              answer == ExitResponseKind.stay
                  ? 'Change to Let go'
                  : 'Change to Stay 💪',
            ),
          ),
        ],
      ],
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text, this.onRetry, this.onDone});

  final String text;
  final VoidCallback? onRetry;
  final VoidCallback? onDone;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.s24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(text, textAlign: TextAlign.center),
            if (onRetry != null) ...[
              Gap.h12,
              TextButton(onPressed: onRetry, child: const Text('Try again')),
            ],
            if (onDone != null) ...[
              Gap.h12,
              FilledButton(
                onPressed: onDone,
                child: const Text('Back to Crew'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
