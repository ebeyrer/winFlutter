import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../app/theme.dart';
import '../../../ui/spacing.dart';
import '../progress_stats.dart';

/// The win rate of each of the last weeks, as bars from 0 to 100%.
///
/// A week with no result shows a short dash, not a 0% bar. A bar at or
/// above 50% (more W than L) has the win color; a bar below has the muted
/// ink, so the chart does not rely on red and green alone.
class WinRateTrendChart extends StatelessWidget {
  const WinRateTrendChart({super.key, required this.weeks});

  /// The weeks, oldest first.
  final List<PeriodRecord> weeks;

  /// The words for screen readers.
  static String describe(List<PeriodRecord> weeks) {
    final withResults = [
      for (final w in weeks)
        if (w.hasResults) w,
    ];
    if (withResults.isEmpty) {
      return 'Win rate by week: no results in the last ${weeks.length} weeks.';
    }
    final first = withResults.first;
    final last = withResults.last;
    final f = DateFormat.MMMd();
    final buf = StringBuffer(
      'Win rate by week, last ${weeks.length} weeks. '
      'Week of ${f.format(first.start)}: ${first.winRate}%. '
      'This week: ',
    );
    final lastIsThisWeek = identical(last, weeks.last);
    buf.write(lastIsThisWeek ? '${last.winRate}%.' : 'no results yet.');
    final best = withResults.reduce(
      (a, b) => (b.winRate ?? 0) >= (a.winRate ?? 0) ? b : a,
    );
    buf.write(' Best: week of ${f.format(best.start)}, ${best.winRate}%.');
    return buf.toString();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = AppTokens.of(context);
    final labelStyle = theme.textTheme.labelSmall?.copyWith(color: t.muted);

    return Semantics(
      container: true,
      excludeSemantics: true,
      label: describe(weeks),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 140,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 36,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('100%', style: labelStyle),
                      Text('50%', style: labelStyle),
                      Text('0%', style: labelStyle),
                    ],
                  ),
                ),
                Gap.w8,
                Expanded(
                  child: CustomPaint(
                    painter: _TrendPainter(
                      weeks: weeks,
                      win: t.win,
                      below:
                          theme.colorScheme.onSurface.withValues(alpha: 0.38),
                      grid: t.hairline,
                      empty:
                          theme.colorScheme.onSurface.withValues(alpha: 0.18),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Gap.h4,
          Row(
            children: [
              const SizedBox(width: 36 + AppSpace.s8),
              for (var i = 0; i < weeks.length; i++)
                Expanded(
                  child: Text(
                    _xLabel(i),
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.visible,
                    softWrap: false,
                    style: labelStyle,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// A month name under the first week of each month, else nothing.
  String _xLabel(int i) {
    final w = weeks[i];
    if (i == weeks.length - 1) return 'Now';
    final month = shiftDate(w.start, 6).month;
    final prevMonth = i == 0 ? null : shiftDate(weeks[i - 1].start, 6).month;
    if (i != 0 && month == prevMonth) return '';
    if (i == weeks.length - 2) return '';
    return DateFormat.MMM().format(shiftDate(w.start, 6));
  }

  static DateTime shiftDate(DateTime d, int days) =>
      DateTime(d.year, d.month, d.day + days);
}

class _TrendPainter extends CustomPainter {
  _TrendPainter({
    required this.weeks,
    required this.win,
    required this.below,
    required this.grid,
    required this.empty,
  });

  final List<PeriodRecord> weeks;
  final Color win;
  final Color below;
  final Color grid;
  final Color empty;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    // Text rows are spaced from top to bottom: line up with their centers.
    const inset = 7.0;
    const top = inset;
    final bottom = size.height - inset;
    final h = bottom - top;
    for (final f in [0.0, 0.5, 1.0]) {
      final y = bottom - h * f;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
    if (weeks.isEmpty) return;
    final slot = size.width / weeks.length;
    final barW = slot * 0.62;
    final fill = Paint();
    for (var i = 0; i < weeks.length; i++) {
      final w = weeks[i];
      final x = slot * i + (slot - barW) / 2;
      final rate = w.winRate;
      if (rate == null) {
        fill.color = empty;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, bottom - 3, barW, 3),
            const Radius.circular(1.5),
          ),
          fill,
        );
        continue;
      }
      final barH = (h * rate / 100).clamp(3.0, h);
      fill.color = rate >= 50 ? win : below;
      final rect = RRect.fromRectAndCorners(
        Rect.fromLTWH(x, bottom - barH, barW, barH),
        topLeft: const Radius.circular(4),
        topRight: const Radius.circular(4),
      );
      canvas.drawRRect(rect, fill);
    }
  }

  @override
  bool shouldRepaint(_TrendPainter old) =>
      old.weeks != weeks ||
      old.win != win ||
      old.below != below ||
      old.grid != grid ||
      old.empty != empty;
}
