import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ui/components/single_select_chip.dart';
import '../../ui/spacing.dart';
import '../../utils/ymd_utils.dart';
import '../today/controllers/today_habits_controller.dart';
import 'onboarding_step_layout.dart';

/// The onboarding step that adds the first daily habit.
///
/// A tap on a suggestion fills the field, so the habit takes two taps.
class OnboardingHabitStep extends ConsumerStatefulWidget {
  const OnboardingHabitStep({super.key, required this.onNext});

  final VoidCallback onNext;

  static const suggestions = [
    'Drink water',
    'Move 20 minutes',
    'Read 10 pages',
    'No phone in bed',
  ];

  @override
  ConsumerState<OnboardingHabitStep> createState() =>
      _OnboardingHabitStepState();
}

class _OnboardingHabitStepState extends ConsumerState<OnboardingHabitStep> {
  final _controller = TextEditingController();
  var _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String get _name => _controller.text.trim();

  void _pick(String suggestion) {
    _controller
      ..text = suggestion
      ..selection = TextSelection.collapsed(offset: suggestion.length);
  }

  Future<void> _save() async {
    final name = _name;
    if (name.isEmpty || _busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    final ymd = formatYmd(DateTime.now());
    final added = await ref
        .read(todayHabitsControllerProvider(ymd).notifier)
        .addHabit(name: name);
    if (!mounted) return;
    setState(() => _busy = false);
    if (added) {
      // Clear the field, so a step back and forward adds nothing twice.
      _controller.clear();
      widget.onNext();
    } else {
      setState(() => _error = 'The habit was not saved. Try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return OnboardingStepLayout(
      title: 'Add one daily habit',
      subtitle: 'Habits repeat every day and add to your score. '
          'Start with one that is easy to keep.',
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          Wrap(
            spacing: AppSpace.s8,
            runSpacing: AppSpace.s8,
            children: [
              for (final s in OnboardingHabitStep.suggestions)
                SingleSelectChip(
                  label: s,
                  selected: _name == s,
                  onSelected: () {
                    if (!_busy) _pick(s);
                  },
                ),
            ],
          ),
          Gap.h16,
          TextField(
            key: const Key('onboarding_habit_field'),
            controller: _controller,
            enabled: !_busy,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.done,
            maxLength: 80,
            buildCounter: (
              _, {
              required currentLength,
              required isFocused,
              maxLength,
            }) =>
                null,
            decoration: const InputDecoration(
              labelText: 'Habit',
              hintText: 'Or write your own',
            ),
            onSubmitted: (_) => _save(),
          ),
          if (_error != null) ...[
            Gap.h12,
            Text(
              _error!,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
        ],
      ),
      primary: FilledButton(
        style: OnboardingStepLayout.primaryStyle(),
        onPressed: _name.isEmpty || _busy ? null : _save,
        child: _busy
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Text('Add habit'),
      ),
      secondary: TextButton(
        style: OnboardingStepLayout.secondaryStyle(),
        onPressed: _busy ? null : widget.onNext,
        child: const Text('Not now'),
      ),
    );
  }
}
