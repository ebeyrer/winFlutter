import 'package:flutter/material.dart';

/// Shows the current year as one cell for each day.
///
/// Columns are weeks and rows are weekdays, Monday at the top. Days before
/// today are filled, today has the accent color, and later days are empty.
/// The grid shows only the real calendar: it never shows invented results.
class YearGrid extends StatelessWidget {
  const YearGrid({super.key, required this.today});

  final DateTime today;

  static int dayOfYear(DateTime date) {
    final start = DateTime.utc(date.year, 1, 1);
    final day = DateTime.utc(date.year, date.month, date.day);
    return day.difference(start).inDays + 1;
  }

  static int daysInYear(int year) =>
      DateTime.utc(year + 1, 1, 1).difference(DateTime.utc(year, 1, 1)).inDays;

  /// The number of week columns. The grid has 7 rows, one for each weekday.
  static const int columns = 53;

  /// The width divided by the height of the grid.
  static const double aspectRatio = columns / 7;

  /// The rectangle of day [day] (1-based) in a grid of [size].
  ///
  /// The app opener uses this to zoom into today, so the two grids match.
  static Rect cellRect({
    required int year,
    required int day,
    required Size size,
  }) {
    final pitch = size.width / columns;
    final cell = pitch * (1 - _gapFraction);
    // Monday = row 0.
    final firstRow = DateTime.utc(year, 1, 1).weekday - 1;
    final index = firstRow + day - 1;
    return Rect.fromLTWH(
      (index ~/ 7) * pitch,
      (index % 7) * pitch,
      cell,
      cell,
    );
  }

  static const double _gapFraction = 0.22;

  /// The corner radius of a cell with side [cell].
  static Radius cellRadius(double cell) => Radius.circular(cell * 0.2);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final day = dayOfYear(today);
    final total = daysInYear(today.year);
    return Semantics(
      label: 'Day $day of $total',
      excludeSemantics: true,
      child: AspectRatio(
        aspectRatio: aspectRatio,
        child: CustomPaint(
          painter: _YearGridPainter(
            year: today.year,
            today: day,
            total: total,
            past: scheme.onSurface.withValues(alpha: 0.28),
            future: scheme.onSurface.withValues(alpha: 0.08),
            current: scheme.primary,
          ),
        ),
      ),
    );
  }
}

class _YearGridPainter extends CustomPainter {
  _YearGridPainter({
    required this.year,
    required this.today,
    required this.total,
    required this.past,
    required this.future,
    required this.current,
  });

  final int year;
  final int today;
  final int total;
  final Color past;
  final Color future;
  final Color current;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    for (var d = 1; d <= total; d++) {
      paint.color = d < today ? past : (d == today ? current : future);
      final rect = YearGrid.cellRect(year: year, day: d, size: size);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, YearGrid.cellRadius(rect.width)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_YearGridPainter old) =>
      old.today != today ||
      old.year != year ||
      old.past != past ||
      old.future != future ||
      old.current != current;
}
