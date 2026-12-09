import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/auth.dart';
import '../../platform/deep_link/deep_link_handler.dart';
import '../../platform/notifications/notification_service.dart';
import '../onboarding/year_grid.dart';

/// True when the app opener can show at a cold start.
///
/// Widget tests pump the whole app many times. The opener would cover each
/// screen for two seconds, so it is off in tests. A test for the opener
/// overrides this provider.
final appOpenerEnabledProvider = Provider<bool>((ref) {
  if (kIsWeb) return true;
  return !Platform.environment.containsKey('FLUTTER_TEST');
});

/// Shows the year grid, then zooms into today and opens the app.
///
/// The opener covers [child] one time, at a cold start. The app builds and
/// routes below it, so the first screen is ready when the opener goes.
/// A tap skips the animation.
class AppOpener extends ConsumerStatefulWidget {
  const AppOpener({super.key, required this.child, this.now});

  final Widget child;

  /// For tests. Defaults to the current time.
  final DateTime? now;

  static const Duration duration = Duration(milliseconds: 2100);
  static const Duration reducedMotionDuration = Duration(milliseconds: 900);

  @override
  ConsumerState<AppOpener> createState() => _AppOpenerState();
}

class _AppOpenerState extends ConsumerState<AppOpener>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final DateTime _today;
  bool _done = false;
  bool _reducedMotion = false;
  bool _started = false;

  // Timeline, as fractions of the full duration.
  static const _fadeIn = Interval(0.0, 0.12, curve: Curves.easeOut);
  static const _sweep = Interval(0.04, 0.36, curve: Curves.easeOutCubic);
  static const _pulse = Interval(0.36, 0.52, curve: Curves.easeOut);
  static const _zoom = Interval(0.50, 0.86, curve: Curves.easeInOutCubic);
  static const _fadeOut = Interval(0.86, 1.0, curve: Curves.easeOut);
  static const double _skipTo = 0.86;

  @override
  void initState() {
    super.initState();
    _today = widget.now ?? DateTime.now();
    _controller = AnimationController(vsync: this, duration: AppOpener.duration)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() => _done = true);
        }
      });

    final auth = ref.read(authStateProvider).valueOrNull;
    final signedOut = auth != null && !auth.isSignedIn;
    // A tap on a notification or a shield link goes to a screen. Do not
    // keep the user waiting for it.
    final hasPendingRoute = (ref.read(pendingDeepLinkRouteProvider) ?? '')
            .trim()
            .isNotEmpty ||
        (ref.read(pendingNotificationRouteProvider) ?? '').trim().isNotEmpty;
    // The welcome screen already shows the year grid.
    if (!ref.read(appOpenerEnabledProvider) || signedOut || hasPendingRoute) {
      _done = true;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_done || _started) return;
    _started = true;
    _reducedMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (_reducedMotion) {
      _controller.duration = AppOpener.reducedMotionDuration;
    }
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _skip() {
    if (_controller.value < _skipTo) {
      _controller.value = _skipTo;
      _controller.forward();
    }
  }

  @override
  Widget build(BuildContext context) {
    // Keep the same Stack after the opener ends, and remove only the
    // overlay. If build returned widget.child alone, the parent type would
    // change, and Flutter would build the whole app subtree again.
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final background = theme.scaffoldBackgroundColor;
    final day = YearGrid.dayOfYear(_today);
    final total = YearGrid.daysInYear(_today.year);

    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (!_done)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _skip,
            child: Semantics(
              label: 'Day $day of $total',
              button: true,
              onTapHint: 'Open the app',
              excludeSemantics: true,
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, _) {
                  final t = _controller.value;
                  final reduced = _reducedMotion;
                  final fadeIn = reduced ? 1.0 : _fadeIn.transform(t);
                  final sweep = reduced ? 1.0 : _sweep.transform(t);
                  final pulse = reduced ? 0.0 : _pulse.transform(t);
                  final zoom = reduced ? 0.0 : _zoom.transform(t);
                  final fadeOut = reduced
                      ? const Interval(0.6, 1.0, curve: Curves.easeOut)
                          .transform(t)
                      : _fadeOut.transform(t);
                  final textOpacity = fadeIn * (1 - (zoom * 4).clamp(0.0, 1.0));

                  return Opacity(
                    opacity: 1 - fadeOut,
                    child: ColoredBox(
                      color: background,
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final screen = constraints.biggest;
                          final gridWidth =
                              math.min(screen.width - 48, 420.0).toDouble();
                          final gridSize = Size(
                            gridWidth,
                            gridWidth / YearGrid.aspectRatio,
                          );
                          final gridOrigin = Offset(
                            (screen.width - gridSize.width) / 2,
                            (screen.height - gridSize.height) / 2,
                          );
                          final labelStyle =
                              theme.textTheme.labelLarge?.copyWith(
                            color: scheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          );

                          return Stack(
                            children: [
                              Positioned.fill(
                                child: CustomPaint(
                                  painter: _OpenerPainter(
                                    year: _today.year,
                                    today: day,
                                    total: total,
                                    gridOrigin: gridOrigin,
                                    gridSize: gridSize,
                                    fadeIn: fadeIn,
                                    sweep: sweep,
                                    pulse: pulse,
                                    zoom: zoom,
                                    past: scheme.onSurface
                                        .withValues(alpha: 0.28),
                                    future: scheme.onSurface
                                        .withValues(alpha: 0.08),
                                    current: scheme.primary,
                                    background: background,
                                  ),
                                ),
                              ),
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: screen.height - gridOrigin.dy + 16,
                                child: Opacity(
                                  opacity: textOpacity,
                                  child: Text(
                                    '${_today.year}',
                                    textAlign: TextAlign.center,
                                    style:
                                        theme.textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 2,
                                    ),
                                  ),
                                ),
                              ),
                              Positioned(
                                left: 0,
                                right: 0,
                                top: gridOrigin.dy + gridSize.height + 16,
                                child: Opacity(
                                  opacity: textOpacity,
                                  child: Text(
                                    'Day $day of $total',
                                    textAlign: TextAlign.center,
                                    style: labelStyle,
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
      ],
    );
  }
}

class _OpenerPainter extends CustomPainter {
  _OpenerPainter({
    required this.year,
    required this.today,
    required this.total,
    required this.gridOrigin,
    required this.gridSize,
    required this.fadeIn,
    required this.sweep,
    required this.pulse,
    required this.zoom,
    required this.past,
    required this.future,
    required this.current,
    required this.background,
  });

  final int year;
  final int today;
  final int total;
  final Offset gridOrigin;
  final Size gridSize;
  final double fadeIn;
  final double sweep;
  final double pulse;
  final double zoom;
  final Color past;
  final Color future;
  final Color current;
  final Color background;

  @override
  void paint(Canvas canvas, Size size) {
    final todayRect = YearGrid.cellRect(year: year, day: today, size: gridSize)
        .shift(gridOrigin);
    final cell = todayRect.width;

    // Zoom: scale on a log curve so the speed looks even, and move today's
    // cell to the center of the screen. At the end, the cell covers the
    // screen with the background color.
    final diagonal = size.longestSide * 1.5;
    final maxScale = math.max(1.0, diagonal / cell);
    final scale = math.exp(math.log(maxScale) * zoom);
    final focus =
        Offset.lerp(todayRect.center, size.center(Offset.zero), zoom)!;

    canvas.save();
    canvas.translate(focus.dx, focus.dy);
    canvas.scale(scale);
    canvas.translate(-todayRect.center.dx, -todayRect.center.dy);

    // The other days fade out early in the zoom.
    final othersOpacity = fadeIn * (1 - (zoom * 2.2).clamp(0.0, 1.0));
    // The sweep fills the past days, from January 1 to yesterday.
    final filledThrough = (sweep * (today - 1)).floor();
    final paint = Paint();

    if (othersOpacity > 0) {
      for (var d = 1; d <= total; d++) {
        if (d == today) continue;
        final base = d <= filledThrough ? past : future;
        paint.color = base.withValues(alpha: base.a * othersOpacity);
        final rect = YearGrid.cellRect(year: year, day: d, size: gridSize)
            .shift(gridOrigin);
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, YearGrid.cellRadius(rect.width)),
          paint,
        );
      }
    }

    // Today shows when the sweep gets to it, with one soft pulse.
    final todayIn = sweep >= 1 ? 1.0 : 0.0;
    if (pulse > 0 && pulse < 1) {
      final ring = todayRect.inflate(cell * 1.4 * pulse);
      paint.color = current.withValues(alpha: 0.35 * (1 - pulse) * todayIn);
      canvas.drawRRect(
        RRect.fromRectAndRadius(ring, YearGrid.cellRadius(ring.width)),
        paint,
      );
    }
    final toBackground =
        const Interval(0.55, 1.0, curve: Curves.easeIn).transform(zoom);
    final todayColor = Color.lerp(
      current.withValues(alpha: current.a * fadeIn * todayIn),
      background,
      toBackground,
    )!;
    paint.color = todayColor;
    canvas.drawRRect(
      RRect.fromRectAndRadius(todayRect, YearGrid.cellRadius(cell)),
      paint,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OpenerPainter old) =>
      old.fadeIn != fadeIn ||
      old.sweep != sweep ||
      old.pulse != pulse ||
      old.zoom != zoom ||
      old.gridOrigin != gridOrigin ||
      old.gridSize != gridSize ||
      old.today != today ||
      old.current != current ||
      old.background != background;
}
