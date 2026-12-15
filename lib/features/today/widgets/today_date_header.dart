import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../today_date_label.dart';

/// The date label in the middle of the Today date row.
///
/// Two lines: the main label ("Today", "Thu, Jan 29") and a small second
/// line ("Thursday, January 29", "3 days ago"). A tap opens the date picker.
///
/// When the day changes, the new label slides in from the side of the
/// movement: from the right for a later day, from the left for an earlier
/// one. With "reduce motion" on, the label changes at once.
class TodayDateHeaderLabel extends StatefulWidget {
  const TodayDateHeaderLabel({
    super.key,
    required this.date,
    required this.now,
    required this.onTap,
  });

  final DateTime date;
  final DateTime now;
  final VoidCallback onTap;

  @override
  State<TodayDateHeaderLabel> createState() => _TodayDateHeaderLabelState();
}

class _TodayDateHeaderLabelState extends State<TodayDateHeaderLabel> {
  /// 1 when the last change moved to a later day, -1 for an earlier day.
  int _direction = 1;

  @override
  void didUpdateWidget(TodayDateHeaderLabel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.date != oldWidget.date) {
      _direction = widget.date.isAfter(oldWidget.date) ? 1 : -1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = AppTokens.of(context);
    final label = todayHeaderLabel(widget.date, widget.now);
    final subtitle = todayHeaderSubtitle(widget.date, widget.now);
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    final content = Column(
      key: ValueKey(widget.date),
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            // Shows that the label opens a picker.
            Icon(
              Icons.arrow_drop_down,
              size: 20,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ],
        ),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(color: t.muted),
        ),
      ],
    );

    return Semantics(
      // Its own node. Without it, the button merges into the section node
      // and takes in the streak card and the week strip below it.
      container: true,
      button: true,
      label: 'Change date',
      value: label,
      excludeSemantics: true,
      onTap: widget.onTap,
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(kRadiusSmall),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Center(
            child: ClipRect(
              child: AnimatedSwitcher(
                duration: reduceMotion ? Duration.zero : kMotionShort,
                switchInCurve: kMotionCurve,
                switchOutCurve: kMotionCurve,
                transitionBuilder: (child, animation) {
                  final incoming = child.key == ValueKey(widget.date);
                  final dx = 0.25 * _direction * (incoming ? 1 : -1);
                  return FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: Offset(dx, 0),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  );
                },
                child: content,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
