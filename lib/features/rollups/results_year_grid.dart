import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../ui/spacing.dart';
import '../onboarding/year_grid.dart';
import '../score/day_score.dart';
import 'progress_stats.dart';

/// Shows the year of [stats.today] as one cell for each day.
///
/// Columns are weeks and rows are weekdays, Monday at the top.
/// A W has the win color. An L has the loss color.
/// Today has an outline. A past day with no result is faint.
/// A later day is empty.
class ResultsYearGrid extends StatelessWidget {
  const ResultsYearGrid({super.key, required this.stats});

  final ProgressStats stats;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = AppTokens.of(context);
    final year = stats.today.year;
    final day = YearGrid.dayOfYear(stats.today);
    final total = YearGrid.daysInYear(year);
    final label = 'Year $year. ${stats.yearWins} W, ${stats.yearLosses} L. '
        'Day $day of $total.';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          label: label,
          excludeSemantics: true,
          child: AspectRatio(
            aspectRatio: 53 / 7,
            child: CustomPaint(
              painter: _ResultsGridPainter(
                stats: stats,
                win: t.win,
                loss: t.loss,
                noResult: scheme.onSurface.withValues(alpha: 0.10),
                future: scheme.onSurface.withValues(alpha: 0.04),
                todayOutline: scheme.onSurface,
              ),
            ),
          ),
        ),
        Gap.h12,
        ExcludeSemantics(
          child: Wrap(
            spacing: AppSpace.s16,
            runSpacing: AppSpace.s8,
            children: [
              _LegendItem(color: t.win, label: 'W'),
              _LegendItem(color: t.loss, label: 'L'),
              _LegendItem(
                color: scheme.onSurface.withValues(alpha: 0.10),
                label: 'No result',
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _LegendItem extends StatelessWidget {
  const _LegendItem({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        Gap.w4,
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _ResultsGridPainter extends CustomPainter {
  _ResultsGridPainter({
    required this.stats,
    required this.win,
    required this.loss,
    required this.noResult,
    required this.future,
    required this.todayOutline,
  });

  final ProgressStats stats;
  final Color win;
  final Color loss;
  final Color noResult;
  final Color future;
  final Color todayOutline;

  @override
  void paint(Canvas canvas, Size size) {
    const columns = 53;
    const rows = 7;
    final year = stats.today.year;
    final pitch = size.width / columns;
    final gap = pitch * 0.22;
    final cell = pitch - gap;
    final radius = Radius.circular(cell * 0.2);
    // Monday = row 0.
    final firstRow = DateTime(year, 1, 1).weekday - 1;
    final today = YearGrid.dayOfYear(stats.today);
    final total = YearGrid.daysInYear(year);
    final fill = Paint();
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = (cell * 0.18).clamp(1.0, 2.0)
      ..color = todayOutline;

    for (var d = 1; d <= total; d++) {
      final index = firstRow + d - 1;
      final col = index ~/ rows;
      final row = index % rows;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(col * pitch, row * pitch, cell, cell),
        radius,
      );
      if (d > today) {
        fill.color = future;
        canvas.drawRRect(rect, fill);
        continue;
      }
      final state = stats.stateOf(DateTime(year, 1, d));
      fill.color = switch (state) {
        DayState.won => win,
        DayState.lost => loss,
        DayState.noPlan || DayState.open => noResult,
      };
      canvas.drawRRect(rect, fill);
      if (d == today) {
        canvas.drawRRect(rect.deflate(outline.strokeWidth / 2), outline);
      }
    }
  }

  @override
  bool shouldRepaint(_ResultsGridPainter old) =>
      old.stats != stats ||
      old.win != win ||
      old.loss != loss ||
      old.noResult != noResult ||
      old.future != future ||
      old.todayOutline != todayOutline;
}
