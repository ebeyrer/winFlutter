import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'ymd_utils.dart';

/// Desktop widgets may stay mounted through midnight or a time zone change.
final calendarDayProvider = Provider.autoDispose<String>((ref) {
  final now = DateTime.now();
  final midnight = DateTime(now.year, now.month, now.day + 1);
  final timer = Timer(midnight.difference(now), ref.invalidateSelf);
  final lifecycle = AppLifecycleListener(onResume: ref.invalidateSelf);
  ref.onDispose(timer.cancel);
  ref.onDispose(lifecycle.dispose);
  return formatYmd(now);
});
