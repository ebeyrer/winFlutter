import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../ui/spacing.dart';

/// A small picture of a won day: three Must-Wins, all done, and the W.
///
/// The first onboarding step shows it, so a new user sees the rule of the
/// app before reading it. The picture is one image for a screen reader.
class WinDayPreview extends StatelessWidget {
  const WinDayPreview({super.key});

  static const examples = [
    'Send the proposal to Dana',
    'Run 3 miles',
    'Call the landlord',
  ];

  static const semanticsLabel =
      'Example day: three Must-Wins, all done. The day is a W.';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = AppTokens.of(context);
    return Semantics(
      label: semanticsLabel,
      image: true,
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: t.card,
          borderRadius: BorderRadius.circular(kRadiusMedium),
          border: Border.all(color: t.hairline),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpace.s16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'MUST-WINS',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: t.muted,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                      ),
                    ),
                    Gap.h8,
                    for (final (i, title) in examples.indexed) ...[
                      if (i > 0) Gap.h8,
                      _DoneRow(title: title),
                    ],
                  ],
                ),
              ),
              Gap.w16,
              const WinBadge(),
            ],
          ),
        ),
      ),
    );
  }
}

class _DoneRow extends StatelessWidget {
  const _DoneRow({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = AppTokens.of(context);
    return Row(
      children: [
        Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            color: t.win,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Icon(Icons.check_rounded, size: 16, color: t.onWin),
        ),
        Gap.w8,
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(color: t.ink),
          ),
        ),
      ],
    );
  }
}

/// The W of a won day: a square in the win color.
class WinBadge extends StatelessWidget {
  const WinBadge({super.key, this.size = 64});

  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = AppTokens.of(context);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: t.win,
        borderRadius: BorderRadius.circular(kRadiusMedium),
      ),
      child: Text(
        'W',
        textScaler: TextScaler.noScaling,
        style: theme.textTheme.headlineLarge?.copyWith(
          color: t.onWin,
          fontWeight: FontWeight.w900,
          fontSize: size * 0.5,
          height: 1,
        ),
      ),
    );
  }
}
