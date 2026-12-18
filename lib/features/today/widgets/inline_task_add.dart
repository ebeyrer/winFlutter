import 'package:flutter/material.dart';

import '../../../ui/design_system.dart';
import '../../../ui/spacing.dart';

/// The last row of a task list: "+ Add a Must-Win".
///
/// A tap turns the row into a field in place, so a task goes into the list
/// the user is looking at, with no scroll to the Quick add card. Return adds
/// the task and keeps the field and the keyboard for the next one. The row
/// closes when the field loses focus while empty.
class InlineTaskAdd extends StatefulWidget {
  const InlineTaskAdd({
    super.key,
    required this.label,
    required this.onAdd,
    required this.onEditor,
  });

  /// For example "Add a Must-Win".
  final String label;
  final ValueChanged<String> onEditor;

  /// Adds a task with this title. Returns false when nothing was added; the
  /// text then goes back into the field.
  final Future<bool> Function(String title) onAdd;

  @override
  State<InlineTaskAdd> createState() => _InlineTaskAddState();
}

class _InlineTaskAddState extends State<InlineTaskAdd> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  bool _open = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus && _controller.text.trim().isEmpty && _open) {
        setState(() => _open = false);
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _openField() {
    setState(() => _open = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  Future<void> _submit() async {
    final title = _controller.text;
    if (title.trim().isEmpty) {
      _focus.unfocus();
      return;
    }
    // Clear at once and keep the focus: the next task can be typed while
    // this one saves.
    _controller.clear();
    _focus.requestFocus();
    var ok = false;
    try {
      ok = await widget.onAdd(title);
    } finally {
      if (!ok && mounted && _controller.text.isEmpty) {
        _controller.text = title;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (!_open) {
      return InkWell(
        onTap: _openField,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: DesignAccessibility.minTapTarget + AppSpace.s8,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpace.s8,
              vertical: AppSpace.s4,
            ),
            child: Row(
              children: [
                SizedBox.square(
                  dimension: DesignAccessibility.minTapTarget,
                  child: Icon(Icons.add, color: scheme.primary),
                ),
                Gap.w12,
                Expanded(
                  child: Text(
                    widget.label,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.s8,
        AppSpace.s4,
        AppSpace.s8,
        AppSpace.s4,
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Assistant and voice',
            onPressed: () => widget.onEditor(_controller.text),
            icon: const Icon(Icons.mic_none),
          ),
          Gap.w12,
          Expanded(
            child: TextField(
              controller: _controller,
              focusNode: _focus,
              textInputAction: TextInputAction.done,
              textCapitalization: TextCapitalization.sentences,
              onSubmitted: (_) => _submit(),
              // Keep the keyboard up after Return.
              onEditingComplete: () {},
              style: theme.textTheme.bodyLarge,
              decoration: InputDecoration(
                hintText: widget.label,
                isDense: true,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Add',
            onPressed: _submit,
            icon: Icon(Icons.arrow_upward, color: scheme.primary),
          ),
        ],
      ),
    );
  }
}
