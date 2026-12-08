import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/app/theme.dart';

double _luminance(Color c) => c.computeLuminance();

double _contrast(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  for (final mode in AppThemeMode.values) {
    for (final brightness in Brightness.values) {
      test('${mode.name} ${brightness.name}: the accent is the primary color',
          () {
        final theme = themeFor(mode, brightness);
        expect(theme.colorScheme.primary, accentFor(mode, brightness));
        expect(theme.extension<AppTokens>(), isNotNull);
      });

      test('${mode.name} ${brightness.name}: text contrast meets WCAG AA', () {
        final theme = themeFor(mode, brightness);
        final s = theme.colorScheme;
        final t = theme.extension<AppTokens>()!;
        expect(_contrast(s.onPrimary, s.primary), greaterThanOrEqualTo(4.5));
        expect(_contrast(s.onSurface, s.surface), greaterThanOrEqualTo(4.5));
        expect(_contrast(t.muted, t.paper), greaterThanOrEqualTo(4.5));
        expect(_contrast(t.muted, t.card), greaterThanOrEqualTo(4.5));
        expect(
          _contrast(s.onPrimaryContainer, s.primaryContainer),
          greaterThanOrEqualTo(4.5),
        );
        // W and L tiles use bold large text, so 3:1 is the AA limit.
        expect(_contrast(t.onWin, t.win), greaterThanOrEqualTo(3));
        expect(_contrast(t.onLoss, t.loss), greaterThanOrEqualTo(3));
      });
    }
  }

  test('seedFor gives the light accent for the palette picker', () {
    expect(
      seedFor(AppThemeMode.forest),
      accentFor(AppThemeMode.forest, Brightness.light),
    );
  });
}
