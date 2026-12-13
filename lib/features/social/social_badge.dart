import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/social/social_models.dart';
import '../../data/social/social_providers.dart';

/// How often the Crew tab badge polls while the app is in the foreground.
/// Null turns the timer off (tests).
final socialBadgePollIntervalProvider =
    Provider<Duration?>((ref) => const Duration(seconds: 60));

/// The counts behind the Crew tab badge (R6).
///
/// It loads on start, on each app resume and every 60 s while the app is in
/// the foreground. A failed load keeps the last value. It never throws.
final socialBadgeCountsProvider =
    AsyncNotifierProvider<SocialBadgeCountsNotifier, SocialBadgeCounts>(
  SocialBadgeCountsNotifier.new,
);

class SocialBadgeCountsNotifier extends AsyncNotifier<SocialBadgeCounts> {
  Timer? _timer;
  AppLifecycleListener? _lifecycle;

  @override
  Future<SocialBadgeCounts> build() async {
    final repo = ref.watch(socialRepositoryProvider);
    final interval = ref.watch(socialBadgePollIntervalProvider);
    _stop();
    ref.onDispose(_stop);
    if (repo == null) return SocialBadgeCounts.zero;

    if (interval != null) {
      _startTimer(interval);
      _lifecycle = AppLifecycleListener(
        onResume: () {
          unawaited(refresh());
          _startTimer(interval);
        },
        onPause: () => _timer?.cancel(),
      );
    }
    try {
      return await repo.badgeCounts();
    } catch (_) {
      return SocialBadgeCounts.zero;
    }
  }

  void _startTimer(Duration interval) {
    _timer?.cancel();
    _timer = Timer.periodic(interval, (_) => unawaited(refresh()));
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _lifecycle?.dispose();
    _lifecycle = null;
  }

  /// Loads the counts again. On a failure it keeps the last value.
  Future<void> refresh() async {
    final repo = ref.read(socialRepositoryProvider);
    if (repo == null) return;
    try {
      final counts = await repo.badgeCounts();
      state = AsyncData(counts);
    } catch (_) {
      // Keep the last value.
    }
  }

  /// Marks the alerts as seen (the Crew tab opened), then reloads.
  Future<void> markAlertsSeen() async {
    final repo = ref.read(socialRepositoryProvider);
    if (repo == null) return;
    try {
      await repo.markAlertsSeen();
    } catch (_) {
      return;
    }
    await refresh();
  }
}
