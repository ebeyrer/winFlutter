import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../domain/tasks/task.dart';
import '../../ui/design_system.dart';
import '../../ui/dusk_drift_background.dart';
import '../../ui/spacing.dart';
import '../../utils/ymd_utils.dart';
import '../score/day_score.dart';
import '../today/controllers/today_tasks_controller.dart';
import '../today/today_controller.dart';
import '../today/today_date_label.dart';
import 'review_plan.dart';

class CloseDayScreen extends ConsumerStatefulWidget {
  const CloseDayScreen({super.key});

  @override
  ConsumerState<CloseDayScreen> createState() => _CloseDayScreenState();
}

class _CloseDayScreenState extends ConsumerState<CloseDayScreen> {
  final date = DateTime.now();
  late final today = formatYmd(date);
  late final tomorrow = formatYmd(shiftCalendarDays(date, 1));
  final title = TextEditingController();
  final note = TextEditingController();
  ReviewPlan? draft;
  bool edited = false;
  bool saving = false;
  String? error;
  String? fieldError;

  @override
  void dispose() {
    title.dispose();
    note.dispose();
    super.dispose();
  }

  void add(ReviewPlan plan) {
    setState(() {
      fieldError = plan.add(title.text);
      if (fieldError == null) title.clear();
    });
  }

  Future<void> save(ReviewPlan plan) async {
    if (saving) return;
    if (title.text.trim().isNotEmpty) {
      add(plan);
      if (fieldError != null) return;
    }
    if (!plan.valid) return;
    FocusScope.of(context).unfocus();
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final controller = ref.read(todayControllerProvider(tomorrow).notifier);
      // Demote first to free slots. Re-read on retries after a partial save.
      for (final type in [TaskType.niceToDo, TaskType.mustWin]) {
        for (final item in plan.items.where((i) => i.type == type)) {
          final tasks = ref.read(todayControllerProvider(tomorrow)).tasks;
          final existing = tasks
              .where(
                (t) =>
                    !t.isDeleted &&
                    (item.existing != null
                        ? t.id == item.existing!.id
                        : t.title.trim().toLowerCase() ==
                            item.title.trim().toLowerCase()),
              )
              .firstOrNull;
          if (existing == null) {
            if (item.existing != null ||
                !await controller.addTask(title: item.title, type: type)) {
              throw StateError('Task changed');
            }
          } else if (existing.type != type) {
            await controller.moveTaskType(existing.id, type);
          }
          if (!mounted) return;
        }
      }
      if (edited) {
        await ref
            .read(todayControllerProvider(today).notifier)
            .setReflection(note.text.trim());
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tomorrow’s plan is ready.')),
      );
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/today');
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          saving = false;
          error =
              'Some changes may have saved. Check your connection and try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final day = ref.watch(todayControllerProvider(today));
    final next = ref.watch(todayControllerProvider(tomorrow));
    final loading = ref.watch(todayTasksControllerProvider(today)).isLoading ||
        ref.watch(todayTasksControllerProvider(tomorrow)).isLoading;
    if (!edited && note.text != day.reflection) note.text = day.reflection;
    return PopScope(
      canPop: !saving,
      child: DuskDriftBackground(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            title: const Text('Close the day'),
          ),
          body: loading
              ? const Center(child: CircularProgressIndicator())
              : SafeArea(
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: DesignSpacing.maxContentWidth,
                      ),
                      child: AbsorbPointer(
                        absorbing: saving,
                        child: content(
                          draft ??= ReviewPlan(day.tasks, next.tasks),
                          DayTally.of(day.tasks),
                        ),
                      ),
                    ),
                  ),
                ),
        ),
      ),
    );
  }

  Widget content(ReviewPlan plan, DayTally tally) {
    final theme = Theme.of(context);
    final tokens = AppTokens.of(context);
    final scheme = theme.colorScheme;
    final verdict = tally.allDone ? 'W' : 'L';
    final accent = tally.allDone ? tokens.win : tokens.loss;

    Widget heading(String text) => Semantics(
          header: true,
          child: Text(text, style: theme.textTheme.titleMedium),
        );
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpace.s16),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(AppSpace.s16),
            decoration: BoxDecoration(
              color: scheme.surface,
              borderRadius: DesignRadius.mediumBorder,
            ),
            child: Row(
              children: [
                if (tally.hasPlan) ...[
                  Text(
                    verdict,
                    semanticsLabel: tally.allDone ? 'Win' : 'Loss',
                    style: theme.textTheme.displayLarge
                        ?.copyWith(color: accent, fontWeight: FontWeight.w900),
                  ),
                  Gap.w16,
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        friendlyYmd(today),
                        style: theme.textTheme.labelLarge
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                      Gap.h4,
                      heading(
                        tally.hasPlan
                            ? '${tally.done} of ${tally.total} Must-Wins done'
                            : 'No Must-Wins set',
                      ),
                      Text(
                        tally.allDone
                            ? 'You won today.'
                            : tally.hasPlan
                                ? 'Tomorrow is a fresh start.'
                                : 'No result today.',
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (plan.unfinished.isNotEmpty) ...[
            Gap.h16,
            heading('Unfinished today'),
            Gap.h4,
            Text(plan.unfinished.map((t) => t.title).join(' • ')),
            Gap.h8,
            Wrap(
              spacing: AppSpace.s8,
              children: [
                ChoiceChip(
                  label: const Text('Carry all'),
                  selected: plan.carried.length == plan.unfinished.length,
                  onSelected: (_) => setState(plan.carryAll),
                ),
                ChoiceChip(
                  label: const Text('Drop all'),
                  selected: plan.carried.isEmpty,
                  onSelected: (_) => setState(plan.dropAll),
                ),
              ],
            ),
          ],
          Gap.h16,
          heading('Tomorrow’s Must-Wins · ${plan.count}/3'),
          Gap.h4,
          Text(
            plan.count > 3
                ? 'Uncheck tasks until you have three or fewer.'
                : plan.items.isEmpty
                    ? 'Choose one to three things that matter.'
                    : 'Unchecked tasks stay on tomorrow’s Nice-to-Do list.',
          ),
          Gap.h8,
          for (final item in plan.items)
            Row(
              children: [
                Expanded(
                  child: CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(
                      item.title,
                      semanticsLabel: 'Must-Win, ${item.title}',
                    ),
                    value: item.mustWin,
                    onChanged: !item.mustWin && plan.count >= 3
                        ? null
                        : (value) => setState(() {
                              item.mustWin = value!;
                              fieldError = null;
                            }),
                  ),
                ),
                if (item.existing == null)
                  IconButton(
                    tooltip: 'Remove ${item.title} from tomorrow',
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(() => plan.remove(item)),
                  ),
              ],
            ),
          if (plan.count < 3 || title.text.isNotEmpty)
            TextField(
              controller: title,
              textCapitalization: TextCapitalization.sentences,
              onSubmitted: (_) => add(plan),
              onChanged: (_) => setState(() => fieldError = null),
              decoration: InputDecoration(
                labelText: 'New Must-Win',
                errorText: fieldError,
                errorMaxLines: 3,
                suffixIcon: IconButton(
                  tooltip: 'Add Must-Win',
                  icon: const Icon(Icons.add),
                  onPressed: () => add(plan),
                ),
              ),
            ),
          Gap.h24,
          heading('One line for today'),
          Gap.h8,
          TextField(
            controller: note,
            onChanged: (_) => edited = true,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              hintText: 'What will you remember?',
              labelText: 'Reflection (optional)',
            ),
          ),
          Gap.h24,
          if (error != null)
            Semantics(
              liveRegion: true,
              child: Text(error!, style: TextStyle(color: scheme.error)),
            ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
            onPressed: saving || (!plan.valid && title.text.trim().isEmpty)
                ? null
                : () => save(plan),
            child: Text(
              saving
                  ? 'Saving…'
                  : tally.hasPlan
                      ? 'Confirm $verdict & finish'
                      : 'Save tomorrow’s plan',
              textAlign: TextAlign.center,
            ),
          ),
          Gap.h24,
        ],
      ),
    );
  }
}
