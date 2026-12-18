import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../spacing.dart';
import 'empty_state_card.dart' show EntranceMotion;

/// One line of a [FirstRunEmptyState]: an icon and a short fact.
@immutable
class FirstRunPoint {
  const FirstRunPoint(this.icon, this.text);

  final IconData icon;
  final String text;
}

/// The empty state of a screen the user has never used.
///
/// A plain [EmptyState] says "nothing here". This one says what the screen
/// is for: a picture of the filled screen, a title, two or three short
/// facts, and one full-width action. Use it only when the user has no
/// items at all; a search or filter with no results keeps [EmptyState].
class FirstRunEmptyState extends StatelessWidget {
  const FirstRunEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    required this.points,
    required this.ctaLabel,
    required this.onCtaPressed,
  });

  /// The icon of the item kind, shown in the first row of the picture.
  final IconData icon;
  final String title;
  final String description;
  final List<FirstRunPoint> points;
  final String ctaLabel;
  final VoidCallback onCtaPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return EntranceMotion(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpace.s8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _GhostList(icon: icon),
            Gap.h24,
            Semantics(
              header: true,
              child: Text(
                title,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            Gap.h8,
            Text(
              description,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            Gap.h16,
            for (final p in points)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpace.s12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ExcludeSemantics(
                      child: Icon(p.icon, size: 20, color: scheme.primary),
                    ),
                    Gap.w12,
                    Expanded(
                      child: Text(p.text, style: theme.textTheme.bodyMedium),
                    ),
                  ],
                ),
              ),
            Gap.h12,
            FilledButton.icon(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: onCtaPressed,
              icon: const Icon(Icons.add, size: 20),
              label: Text(ctaLabel),
            ),
          ],
        ),
      ),
    );
  }
}

/// A faint picture of a filled list: one accent row and two ghost rows.
class _GhostList extends StatelessWidget {
  const _GhostList({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: t.card,
          borderRadius: BorderRadius.circular(kRadiusMedium),
          border: Border.all(color: t.hairline),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.s16,
            vertical: AppSpace.s12,
          ),
          child: Column(
            children: [
              _GhostRow(
                leading: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: t.accentSoft,
                    borderRadius: BorderRadius.circular(kRadiusSmall),
                  ),
                  child: Icon(icon, size: 16, color: scheme.primary),
                ),
                barColor: scheme.primary.withValues(alpha: 0.35),
                widthFactor: 0.7,
              ),
              Divider(height: AppSpace.s16, color: t.hairline),
              _GhostRow(
                leading: _Dot(color: t.raised),
                barColor: t.raised,
                widthFactor: 0.5,
              ),
              Divider(height: AppSpace.s16, color: t.hairline),
              _GhostRow(
                leading: _Dot(color: t.raised),
                barColor: t.raised,
                widthFactor: 0.6,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GhostRow extends StatelessWidget {
  const _GhostRow({
    required this.leading,
    required this.barColor,
    required this.widthFactor,
  });

  final Widget leading;
  final Color barColor;
  final double widthFactor;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 28,
      child: Row(
        children: [
          leading,
          Gap.w12,
          Expanded(
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: widthFactor,
              child: Container(
                height: 10,
                decoration: BoxDecoration(
                  color: barColor,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(kRadiusSmall),
        ),
      );
}
