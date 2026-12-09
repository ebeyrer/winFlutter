import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../app/errors.dart';
import '../../ui/haptics.dart';
import '../../ui/spacing.dart';
import '../today/today_controller.dart';
import '../today/today_models.dart';

/// The task that the quick-add sheet created.
class TaskQuickAddResult {
  const TaskQuickAddResult({
    required this.title,
    required this.type,
    required this.ymd,
  });

  final String title;
  final TodayTaskType type;
  final String ymd;
}

/// Opens the quick-add sheet. Returns the created task, or null if the user
/// closed the sheet without a task.
Future<TaskQuickAddResult?> showTaskQuickAddSheet(BuildContext context) {
  return showModalBottomSheet<TaskQuickAddResult>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => const TaskQuickAddSheet(),
  );
}

/// A bottom sheet to add one task: title, type and date.
///
/// It uses the same controller path as Today
/// (`todayControllerProvider(ymd).notifier.addTask`).
class TaskQuickAddSheet extends ConsumerStatefulWidget {
  const TaskQuickAddSheet({super.key});

  @override
  ConsumerState<TaskQuickAddSheet> createState() => _TaskQuickAddSheetState();
}

class _TaskQuickAddSheetState extends ConsumerState<TaskQuickAddSheet> {
  final _titleController = TextEditingController();
  var _type = TodayTaskType.mustWin;
  var _date = DateUtils.dateOnly(DateTime.now());
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _titleController.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  String _dateLabel() {
    final today = DateUtils.dateOnly(DateTime.now());
    final diff = _date.difference(today).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Tomorrow';
    return DateFormat('EEE, MMM d').format(_date);
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() => _date = DateUtils.dateOnly(picked));
  }

  Future<void> _submit() async {
    // Ignore a second tap while the first create runs.
    if (_saving) return;
    final title = _titleController.text.trim();
    if (title.isEmpty) return;

    final ymd = DateFormat('yyyy-MM-dd').format(_date);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final ok = await ref
          .read(todayControllerProvider(ymd).notifier)
          .addTask(title: title, type: _type);
      if (!mounted) return;
      if (!ok) {
        setState(() {
          _saving = false;
          _error = 'Could not add the task.';
        });
        return;
      }
      Haptics.selection();
      Navigator.of(context).pop(
        TaskQuickAddResult(title: title, type: _type, ymd: ymd),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = friendlyError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canSubmit = !_saving && _titleController.text.trim().isNotEmpty;

    return Padding(
      // Keep the sheet above the keyboard.
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.s16,
            0,
            AppSpace.s16,
            AppSpace.s16,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Add a task', style: theme.textTheme.titleLarge),
              Gap.h12,
              TextField(
                key: const Key('taskQuickAdd.title'),
                controller: _titleController,
                autofocus: true,
                enabled: !_saving,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(hintText: 'Task title'),
                onSubmitted: (_) => _submit(),
              ),
              Gap.h12,
              SegmentedButton<TodayTaskType>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: TodayTaskType.mustWin,
                    label: Text('Must-Win'),
                  ),
                  ButtonSegment(
                    value: TodayTaskType.niceToDo,
                    label: Text('Nice-to-Do'),
                  ),
                ],
                selected: {_type},
                onSelectionChanged: _saving
                    ? null
                    : (s) => setState(() => _type = s.first),
              ),
              Gap.h12,
              Align(
                alignment: Alignment.centerLeft,
                child: ActionChip(
                  key: const Key('taskQuickAdd.date'),
                  avatar: const Icon(Icons.event),
                  label: Text(_dateLabel()),
                  onPressed: _saving ? null : _pickDate,
                ),
              ),
              if (_error != null) ...[
                Gap.h8,
                Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
              Gap.h16,
              FilledButton(
                key: const Key('taskQuickAdd.submit'),
                onPressed: canSubmit ? _submit : null,
                child: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Add task'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
