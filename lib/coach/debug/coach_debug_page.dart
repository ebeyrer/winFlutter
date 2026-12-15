/// Dev-only screen: the heuristic plan of each seeded persona.
///
/// It is not in the release navigation. Gate any route or button with
/// [coachDebugAvailable]. For screenshots, run the standalone entry point:
///
/// ```sh
/// flutter run -t lib/coach/debug/main_coach_debug.dart \
///   --dart-define=COACH_PERSONA=over_planner
/// ```
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../ui/app_scaffold.dart';
import '../../ui/spacing.dart';
import '../coach_stats.dart';
import '../heuristic_planner.dart';
import '../plan_context.dart';
import '../plan_proposal.dart';
import 'coach_personas.dart';

/// The suggested route path when the integrator wires the page.
const String coachDebugRoutePath = '/dev/coach';

/// True in debug builds, or in DEMO_MODE outside release builds.
/// Never true in a release build.
bool coachDebugAvailable({
  required bool demoMode,
  bool debug = kDebugMode,
  bool release = kReleaseMode,
}) =>
    !release && (debug || demoMode);

class CoachDebugPage extends StatefulWidget {
  const CoachDebugPage({
    super.key,
    this.initialPersonaKey,
    this.planner = const HeuristicPlanner(),
  });

  final String? initialPersonaKey;
  final HeuristicPlanner planner;

  @override
  State<CoachDebugPage> createState() => _CoachDebugPageState();
}

class _CoachDebugPageState extends State<CoachDebugPage> {
  late CoachPersona _persona;

  @override
  void initState() {
    super.initState();
    final key = widget.initialPersonaKey;
    _persona = coachPersonas.firstWhere(
      (p) => p.key == key,
      orElse: () => coachPersonas.first,
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctx = _persona.context();
    final plan = widget.planner.plan(ctx);
    return AppScaffold(
      title: 'Coach (heuristic)',
      children: [
        Wrap(
          spacing: AppSpace.s8,
          runSpacing: AppSpace.s8,
          children: [
            for (final p in coachPersonas)
              ChoiceChip(
                key: ValueKey('persona-${p.key}'),
                label: Text(p.name),
                selected: p.key == _persona.key,
                onSelected: (_) => setState(() => _persona = p),
              ),
          ],
        ),
        Gap.h16,
        _PersonaHeader(persona: _persona, ctx: ctx, plan: plan),
        Gap.h16,
        _Section(
          title: 'Must-Wins (${plan.mustWins.length}/$kMaxMustWins)',
          empty: 'No open tasks.',
          children: [
            for (final i in plan.mustWins) _ItemTile(item: i, mustWin: true),
          ],
        ),
        Gap.h16,
        _Section(
          title: 'Nice-to-Dos',
          empty: 'None.',
          children: [
            for (final i in plan.niceToDos) _ItemTile(item: i, mustWin: false),
          ],
        ),
        Gap.h16,
        _Section(
          title: 'Focus blocks',
          empty: 'No block fits in the free time.',
          children: [
            for (final b in plan.focusBlocks) _BlockTile(block: b, plan: plan),
          ],
        ),
        Gap.h16,
        _Section(
          title: 'Coach notes',
          empty: 'None.',
          children: [for (final n in plan.notes) _NoteTile(note: n)],
        ),
      ],
    );
  }
}

class _PersonaHeader extends StatelessWidget {
  const _PersonaHeader({
    required this.persona,
    required this.ctx,
    required this.plan,
  });

  final CoachPersona persona;
  final PlanContext ctx;
  final PlanProposal plan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = ctx.now;
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(persona.name, style: theme.textTheme.titleLarge),
            Gap.h4,
            Text(persona.summary, style: theme.textTheme.bodyMedium),
            Gap.h12,
            Wrap(
              spacing: AppSpace.s8,
              runSpacing: AppSpace.s8,
              children: [
                _Stat(label: 'Now', value: '$hh:$mm'),
                _Stat(label: 'Free', value: formatMinutes(ctx.freeMinutes)),
                _Stat(label: 'Busy', value: formatMinutes(ctx.busyMinutes)),
                _Stat(
                  label: 'Capacity',
                  value: formatMinutes(plan.capacityMinutes),
                ),
                _Stat(label: 'Open tasks', value: '${ctx.candidates.length}'),
                _Stat(label: 'History days', value: '${ctx.days.length}'),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.s12,
        vertical: AppSpace.s8,
      ),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppSpace.s12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.labelSmall),
          Text(value, style: theme.textTheme.titleMedium),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.empty,
    required this.children,
  });

  final String title;
  final String empty;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: theme.textTheme.titleMedium),
        Gap.h8,
        if (children.isEmpty)
          Text(empty, style: theme.textTheme.bodyMedium)
        else
          ...children,
      ],
    );
  }
}

class _ItemTile extends StatelessWidget {
  const _ItemTile({required this.item, required this.mustWin});

  final PlanItem item;
  final bool mustWin;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.s12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  mustWin ? Icons.flag : Icons.check_circle_outline,
                  size: 20,
                  color: mustWin
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurfaceVariant,
                ),
                Gap.w8,
                Expanded(
                  child: Text(item.title, style: theme.textTheme.titleSmall),
                ),
                if (item.estimateMinutes != null)
                  Text(
                    formatMinutes(item.estimateMinutes!),
                    style: theme.textTheme.labelLarge,
                  ),
              ],
            ),
            Gap.h4,
            Text(item.reason, style: theme.textTheme.bodySmall),
            if (item.citations.isNotEmpty) ...[
              Gap.h8,
              _Citations(ids: item.citations),
            ],
          ],
        ),
      ),
    );
  }
}

class _BlockTile extends StatelessWidget {
  const _BlockTile({required this.block, required this.plan});

  final FocusBlock block;
  final PlanProposal plan;

  @override
  Widget build(BuildContext context) {
    String hm(DateTime t) =>
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    final title = plan.mustWins
            .where((i) => i.taskId == block.taskId)
            .map((i) => i.title)
            .firstOrNull ??
        'Focus';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.timer_outlined),
      title: Text(title),
      subtitle: Text(
        '${hm(block.startsAt)}-${hm(block.endsAt)} · '
        '${formatMinutes(block.minutes)}',
      ),
    );
  }
}

class _NoteTile extends StatelessWidget {
  const _NoteTile({required this.note});

  final PlanNote note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.s12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(note.text, style: theme.textTheme.bodyMedium),
          if (note.citations.isNotEmpty) ...[
            Gap.h4,
            _Citations(ids: note.citations),
          ],
        ],
      ),
    );
  }
}

/// Shows the cited ids: the first three, then "+N".
class _Citations extends StatelessWidget {
  const _Citations({required this.ids});

  final List<String> ids;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shown = ids.take(3).toList();
    final more = ids.length - shown.length;
    return Wrap(
      spacing: AppSpace.s4,
      runSpacing: AppSpace.s4,
      children: [
        for (final id in shown)
          Chip(
            label: Text(id, style: theme.textTheme.labelSmall),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        if (more > 0)
          Chip(
            label: Text('+$more', style: theme.textTheme.labelSmall),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
      ],
    );
  }
}
