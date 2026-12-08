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

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final day = dayOfYear(today);
    final total = daysInYear(today.year);
    return Semantics(
      label: 'Day $day of $total',
      excludeSemantics: true,
      child: AspectRatio(
        aspectRatio: 53 / 7,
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
    const columns = 53;
    const rows = 7;
    final pitch = size.width / columns;
    final gap = pitch * 0.22;
    final cell = pitch - gap;
    final radius = Radius.circular(cell * 0.2);
    // Monday = row 0.
    final firstRow = DateTime.utc(year, 1, 1).weekday - 1;
    final paint = Paint();

    for (var d = 1; d <= total; d++) {
      final index = firstRow + d - 1;
      final col = index ~/ rows;
      final row = index % rows;
      paint.color = d < today ? past : (d == today ? current : future);
      final rect = Rect.fromLTWH(col * pitch, row * pitch, cell, cell);
      canvas.drawRRect(RRect.fromRectAndRadius(rect, radius), paint);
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
