import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/theme.dart';
import '../../domain/tasks/task.dart';
import '../../ui/spacing.dart';
import '../../utils/ymd_utils.dart';
import '../onboarding/year_grid.dart';
import '../rollups/progress_providers.dart';
import '../rollups/progress_stats.dart';
import '../score/day_score.dart';
import '../today/today_controller.dart';
import '../today/today_date_label.dart' show shiftCalendarDays;

List<DateTime> _dates(DateTime today) =>
    [for (var i = -6; i <= 0; i++) shiftCalendarDays(today, i)];

String resultText(ProgressStats stats, {List<String> titles = const []}) {
  final row = _dates(stats.today)
      .map(
        (date) => switch (stats.stateOf(date)) {
          DayState.won => '🟩',
          DayState.lost => '🟥',
          _ => '⬜',
        },
      )
      .join();
  return [
    'Win the Year · Day ${YearGrid.dayOfYear(stats.today)} · ${stats.currentStreak}-day streak',
    row,
    for (final title in titles) '• $title',
  ].join('\n');
}

Future<XFile> renderResultImage(RenderRepaintBoundary boundary) async {
  final snapshot =
      await boundary.toImage(pixelRatio: 1080 / boundary.size.width);
  try {
    final data = await snapshot.toByteData(format: ui.ImageByteFormat.png);
    return XFile.fromData(data!.buffer.asUint8List(), mimeType: 'image/png');
  } finally {
    snapshot.dispose();
  }
}

Future<void> showShareResult(BuildContext context, DateTime date) =>
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ShareSheet(ymd: formatYmd(date)),
    );

class _ShareSheet extends ConsumerStatefulWidget {
  const _ShareSheet({required this.ymd});
  final String ymd;
  @override
  ConsumerState<_ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends ConsumerState<_ShareSheet> {
  final _card = GlobalKey();
  bool _include = false;
  bool _busy = false;
  bool _failed = false;

  Future<void> _send({String? text}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final box = context.findRenderObject()! as RenderBox;
      final origin = box.localToGlobal(Offset.zero) & box.size;
      XFile? file;
      if (text == null) {
        final boundary =
            _card.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        file = await renderResultImage(boundary);
      }
      if (!mounted) return;
      await SharePlus.instance.share(
        file == null
            ? ShareParams(text: text, sharePositionOrigin: origin)
            : ShareParams(
                files: [file],
                fileNameOverrides: ['win-the-year.png'],
                sharePositionOrigin: origin,
              ),
      );
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final stats = ref.watch(progressStatsProvider(widget.ymd));
    final tasks = ref.watch(todayControllerProvider(widget.ymd)).tasks;
    final names = [
      for (final task in tasks)
        if (!task.isDeleted && task.type == TaskType.mustWin) task.title,
    ];
    final titles = _include ? names : const <String>[];
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpace.s16),
        child: stats.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, __) => TextButton(
            onPressed: () => ref.invalidate(progressDayResultsProvider),
            child: const Text('Retry loading results'),
          ),
          data: (s) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              RepaintBoundary(
                key: _card,
                child: ResultCard(stats: s, titles: titles),
              ),
              Gap.h12,
              if (names.isNotEmpty)
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Include today’s Must-Win titles'),
                  subtitle: Text(
                    _include
                        ? 'Visible in both text and image'
                        : 'Private by default',
                  ),
                  value: _include,
                  onChanged: _busy ? null : (v) => setState(() => _include = v),
                ),
              if (_failed)
                Semantics(
                  liveRegion: true,
                  child: const Text('Couldn’t share. Try again.'),
                ),
              Gap.h12,
              FilledButton.icon(
                onPressed: _busy ? null : () => _send(),
                icon: const Icon(Icons.image_outlined),
                label: const Text('Share image'),
              ),
              Gap.h8,
              OutlinedButton.icon(
                onPressed: _busy
                    ? null
                    : () => _send(text: resultText(s, titles: titles)),
                icon: const Icon(Icons.short_text),
                label: const Text('Share text'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ResultCard extends StatelessWidget {
  const ResultCard({super.key, required this.stats, this.titles = const []});
  final ProgressStats stats;
  final List<String> titles;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final t = AppTokens.of(context);
    final dates = _dates(stats.today);
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            cs.surfaceContainerHighest,
            Color.alphaBlend(t.win.withValues(alpha: 0.14), cs.surface),
          ],
        ),
      ),
      padding: const EdgeInsets.all(AppSpace.s24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'WIN THE YEAR',
            style: theme.textTheme.labelLarge
                ?.copyWith(letterSpacing: 2, fontWeight: FontWeight.w900),
          ),
          Gap.h24,
          Text(
            'Day ${YearGrid.dayOfYear(stats.today)}',
            style: theme.textTheme.displaySmall
                ?.copyWith(fontWeight: FontWeight.w900),
          ),
          Text(
            '${stats.currentStreak}-day streak',
            style: theme.textTheme.titleLarge,
          ),
          Gap.h24,
          Row(
            spacing: AppSpace.s4,
            children: [
              for (final date in dates)
                Expanded(child: _Square(date, stats.stateOf(date))),
            ],
          ),
          Gap.h8,
          Text(
            '${DateFormat.MMMd().format(dates.first)} – ${DateFormat.yMMMd().format(stats.today)}',
            style: theme.textTheme.bodyMedium,
          ),
          if (titles.isNotEmpty) Gap.h16,
          for (final title in titles) Text('• $title'),
        ],
      ),
    );
  }
}

class _Square extends StatelessWidget {
  const _Square(this.date, this.state);
  final DateTime date;
  final DayState state;
  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final cs = Theme.of(context).colorScheme;
    final (bg, fg, mark, label) = switch (state) {
      DayState.won => (t.win, t.onWin, 'W', 'win'),
      DayState.lost => (t.loss, t.onLoss, 'L', 'loss'),
      _ => (
          cs.surface,
          cs.onSurface,
          '–',
          state == DayState.open ? 'open' : 'no result'
        ),
    };
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: '${DateFormat.MMMMd().format(date)}, $label',
      child: AspectRatio(
        aspectRatio: 1,
        child: Container(
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(kRadiusSmall),
          ),
          padding: const EdgeInsets.all(AppSpace.s4),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              mark,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: fg,
                    fontWeight: FontWeight.w900,
                  ),
            ),
          ),
        ),
      ),
    );
  }
}
