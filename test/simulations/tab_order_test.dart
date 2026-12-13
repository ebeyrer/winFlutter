// Tab-order study for the 5th tab "Crew" (CREW_V2_SPEC R6).
//
// A pure Dart scoring model. It does not need the Crew tab to exist.
//
// Orders:
//   A) Today · Tasks · Focus · Crew · Settings   (smallest change)
//   B) Today · Focus · Crew · Tasks · Settings   (Focus 2nd, Crew centered)
//   C) Today · Crew · Focus · Tasks · Settings   (Focus centered)
//   D) Focus · Today · Crew · Tasks · Settings   (Focus first)
//
// Journeys and daily tab taps (one active user, one day). Justification:
// - Today: the app opens on /today (router initialLocation), and Today
//   holds Must-Wins, the score and, since 0321709, the running focus
//   session and the 15/25/45/60 start lane. Returning to Today from another
//   tab: ~3/day. (Opening the app is ~6/day, but lands on Today for free
//   unless the first tab is not Today: see D.)
// - Focus: start a session with a block list and a crew picker, or end one
//   early (Today's dialog says "To end early, use the Focus tab"): ~2/day.
// - Crew: requests, alerts, exit requests, crew activity (R6 badge). About
//   half arrive as a push tap that deep-links past the tab bar: ~1/day.
// - Tasks: the all-tasks list; quick add also lives on Today: ~0.8/day.
// - Settings: ~0.1/day.
//
// Thumb model (stated): a phone held in one hand, the thumb pivot on the
// dominant-hand edge, 25 mm above the bottom; 6.2 pt per mm. Distance d from
// the pivot to the target centre:
//   35-60 mm: easy (cost 1.0);
//   < 35 mm: the thumb must fold (the bottom corner on the hand's side):
//            1 + (35 mm - d) / 35 mm;
//   > 60 mm: stretch (the far bottom corner, the top): 1 + (d - 60 mm)/100 pt.
// This matches the usual thumb-zone maps: bottom centre is easiest, the far
// bottom corner is harder, and the corner right under the thumb is awkward.
//
// One-hand mode (corner_nav_bubble_bar.dart): a 2 x 3 grid, filled row by
// row from the top-left (index 0 top-left, 1 top-right, 2 middle-left,
// 3 middle-right, 4 bottom-left, 5 empty), 128 x 184 pt, 8 pt from the
// corner of the dominant hand.

import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

const ptPerMm = 6.2;
const easyMin = 35 * ptPerMm;
const easyMax = 60 * ptPerMm;

double reachCost(double d) {
  if (d < easyMin) return 1 + (easyMin - d) / easyMin;
  if (d > easyMax) return 1 + (d - easyMax) / 100;
  return 1;
}

class Screen {
  const Screen(this.name, this.w, this.h, this.bottomInset);
  final String name;
  final double w;
  final double h;
  final double bottomInset;
}

const screens = [
  Screen('6.9"', 440, 956, 34),
  Screen('4.7"', 375, 667, 0),
];

const Map<String, double> tabTapsPerDay = {
  'Today': 3.0,
  'Focus': 2.0,
  'Crew': 1.0,
  'Tasks': 0.8,
  'Settings': 0.1,
};

/// App opens per day. Each one lands on the first tab (iOS convention).
const opensPerDay = 6.0;

const orders = <String, List<String>>{
  'A': ['Today', 'Tasks', 'Focus', 'Crew', 'Settings'],
  'B': ['Today', 'Focus', 'Crew', 'Tasks', 'Settings'],
  'C': ['Today', 'Crew', 'Focus', 'Tasks', 'Settings'],
  'D': ['Focus', 'Today', 'Crew', 'Tasks', 'Settings'],
};

const current = ['Today', 'Tasks', 'Focus', 'Settings'];

({double x, double y}) _pivot(Screen s, bool right) =>
    (x: right ? s.w : 0, y: s.h - 25 * ptPerMm);

double _weighted(List<String> order, double Function(int i) costAt) {
  var sum = 0.0;
  var total = 0.0;
  for (var i = 0; i < order.length; i++) {
    final f = tabTapsPerDay[order[i]]!;
    sum += f * costAt(i);
    total += f;
  }
  return sum / total;
}

/// Mean reach cost of the bottom tab bar (64 pt tall).
double barReach(List<String> order, Screen s, bool right) {
  final p = _pivot(s, right);
  final y = s.h - s.bottomInset - 32;
  return _weighted(order, (i) {
    final x = s.w * (i + 0.5) / order.length;
    return reachCost(sqrt(pow(x - p.x, 2) + pow(y - p.y, 2)));
  });
}

/// Mean reach cost of the one-hand corner bubble.
double bubbleReach(List<String> order, Screen s, bool right) {
  final p = _pivot(s, right);
  final left = right ? s.w - 8 - 128 : 8.0;
  final top = s.h - s.bottomInset - 8 - 184;
  return _weighted(order, (i) {
    final row = i ~/ 2;
    final col = i % 2;
    final x = left + 12 + col * 56 + 24;
    final y = top + 12 + row * 56 + 24;
    return reachCost(sqrt(pow(x - p.x, 2) + pow(y - p.y, 2)));
  });
}

/// Tab taps per day. Every tab is one tap away in a flat bar; the only
/// difference is the launch tab. A Today check costs a tap when the first
/// tab is not Today.
double tapsPerDay(List<String> order) {
  var taps = 0.0;
  for (final t in order) {
    if (t == order.first) continue; // you land here
    taps += tabTapsPerDay[t]!;
  }
  if (order.first != 'Today') taps += opensPerDay; // each open: tap Today
  return taps;
}

/// 1.0 when Crew is in the centre, 0.8 next to it, 0.6 at an edge.
double badgeVisibility(List<String> order) =>
    const [0.6, 0.8, 1.0, 0.8, 0.6][order.indexOf('Crew')];

/// Existing tabs that change their slot (muscle memory of TestFlight users).
int movedTabs(List<String> order) => [
      for (var i = 0; i < current.length; i++)
        if (order.indexOf(current[i]) != i) current[i],
    ].length;

class Score {
  Score(this.name, this.order);
  final String name;
  final List<String> order;
  late final bar = [
    for (final s in screens)
      for (final r in [true, false]) barReach(order, s, r),
  ];
  late final bubble = [
    for (final s in screens)
      for (final r in [true, false]) bubbleReach(order, s, r),
  ];
  double get barMean => bar.reduce((a, b) => a + b) / bar.length;
  double get bubbleMean => bubble.reduce((a, b) => a + b) / bubble.length;
  late final taps = tapsPerDay(order);
  late final badge = badgeVisibility(order);
  late final moved = movedTabs(order);
  late final bool hig = order.first == 'Today' && order.last == 'Settings';

  /// Lower is better. Weights: reach 35 %, taps 25 %, relearning 15 %,
  /// badge 10 %, one-hand bubble 10 %, HIG fit 5 %.
  double get total =>
      0.35 * (barMean - 1) / 0.3 +
      0.25 * taps / 10 +
      0.15 * moved / 4 +
      0.10 * (1 - badge) / 0.4 +
      0.10 * (bubbleMean - 1) / 0.8 +
      0.05 * (hig ? 0 : 1);
}

String _f(double v) => v.toStringAsFixed(3);

void main() {
  final scores = [for (final e in orders.entries) Score(e.key, e.value)];

  test('TAB tab-order scores (printed as a Markdown table)', () {
    final b = StringBuffer()
      ..writeln('| Order | Tabs | Bar reach 6.9" R/L | Bar reach 4.7" R/L | '
          'Bubble 6.9" R/L | Bubble 4.7" R/L | Tab taps/day | Tabs moved | '
          'Crew badge | Total (lower is better) |')
      ..writeln('|---|---|---|---|---|---|---|---|---|---|');
    for (final s in scores) {
      b.writeln('| ${s.name} | ${s.order.join(' · ')} | '
          '${_f(s.bar[0])} / ${_f(s.bar[1])} | ${_f(s.bar[2])} / ${_f(s.bar[3])} | '
          '${_f(s.bubble[0])} / ${_f(s.bubble[1])} | '
          '${_f(s.bubble[2])} / ${_f(s.bubble[3])} | '
          '${s.taps.toStringAsFixed(1)} | ${s.moved} | ${s.badge} | '
          '${_f(s.total)} |');
    }
    // ignore: avoid_print
    print(b);
    final out = Platform.environment['UI_AUDIT_OUT'];
    if (out != null) {
      File('$out/tab_order/scores.md')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(b.toString());
    }
  });

  test('TAB the first tab must be the launch tab: D costs 7 more taps a day', () {
    final d = scores.firstWhere((s) => s.name == 'D');
    final a = scores.firstWhere((s) => s.name == 'A');
    // D: each open needs a tap to Today, and the 3 Today returns stay;
    // the 2 Focus taps are saved.
    expect(d.taps - a.taps, closeTo(opensPerDay + 3.0 - 2.0, 1e-9));
  });

  test('TAB ranking: A first, C second', () {
    final ranked = [...scores]..sort((x, y) => x.total.compareTo(y.total));
    // ignore: avoid_print
    print(ranked.map((s) => '${s.name}=${_f(s.total)}').join('  '));
    expect(ranked.first.name, 'A');
    expect(ranked[1].name, 'C');
  });
}
