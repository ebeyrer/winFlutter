import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/social/social_models.dart';
import '../../data/social/social_providers.dart';
import '../../data/social/social_repository.dart';
import '../../platform/notifications/notification_service.dart';
import '../focus/remote_focus_session_provider.dart'
    show companionPlatformProvider;
import 'social_badge.dart';

/// One Mac notification for a crew event.
class CrewEventNotice {
  const CrewEventNotice({
    required this.key,
    required this.title,
    required this.body,
    required this.route,
  });

  /// A stable key of the event. The same key never shows twice.
  final String key;
  final String title;
  final String body;
  final String route;
}

/// Shows one notification now. Tests override it.
final crewEventNotifierProvider =
    Provider<Future<void> Function(CrewEventNotice)>((ref) {
  final notifications = ref.watch(notificationServiceProvider);
  return (n) => notifications.scheduleFocusSessionComplete(
        notificationId: notificationIdForFocusSession('crew-event:${n.key}'),
        endsAt: DateTime.now().add(const Duration(seconds: 1)),
        title: n.title,
        body: n.body,
        route: n.route,
      );
});

/// Crew pushes (APNs) reach only the iPhone. On the Mac, this shows the
/// same crew events as notifications while the app runs: a friend quit or
/// went dark, a friend asks to leave a session, a friend started a session
/// with you on the crew, and a new friend request.
///
/// It follows the Crew tab badge, which polls every 60 s. The first counts
/// after start (or a user change) are the baseline: old events never show.
final macCrewAlertsProvider = Provider<MacCrewAlerts?>((ref) {
  if (!ref.watch(companionPlatformProvider)) return null;
  final repo = ref.watch(socialRepositoryProvider);
  if (repo == null) return null;

  final alerts = MacCrewAlerts(
    repository: repo,
    myUserId: ref.watch(socialUserIdProvider),
    notify: ref.watch(crewEventNotifierProvider),
  );
  ref.listen<AsyncValue<SocialBadgeCounts>>(
    socialBadgeCountsProvider,
    (_, next) {
      final counts = next.valueOrNull;
      if (counts != null) unawaited(alerts.onCounts(counts));
    },
    fireImmediately: true,
  );
  return alerts;
});

class MacCrewAlerts {
  MacCrewAlerts({
    required SocialRepository repository,
    required String? myUserId,
    required Future<void> Function(CrewEventNotice) notify,
  })  : _repo = repository,
        _me = myUserId,
        _notify = notify;

  final SocialRepository _repo;
  final String? _me;
  final Future<void> Function(CrewEventNotice) _notify;

  SocialBadgeCounts? _last;
  final Set<String> _shown = {};
  Set<String>? _activitySeen;
  DateTime? _alertsSince;
  bool _busy = false;

  /// Compares [counts] with the last counts and shows the new events.
  /// It never throws.
  Future<void> onCounts(SocialBadgeCounts counts) async {
    if (_busy) return;
    _busy = true;
    try {
      final last = _last;
      _last = counts;
      if (last == null) {
        // The baseline. Remember what exists now, so it never shows.
        _alertsSince = DateTime.now();
        _activitySeen = await _activityIds();
        return;
      }

      if (counts.unseenAlerts > last.unseenAlerts) await _newAlerts();
      if (counts.openExitRequests > last.openExitRequests) {
        await _show(
          CrewEventNotice(
            key: 'exit:${DateTime.now().millisecondsSinceEpoch}',
            title: 'Your crew needs you',
            body: counts.openExitRequests == 1
                ? 'A friend wants to leave focus. Stay or let go?'
                : '${counts.openExitRequests} friends want to leave focus. '
                    'Stay or let go?',
            route: '/crew',
          ),
        );
      }
      if (counts.incomingRequests > last.incomingRequests) {
        await _show(
          CrewEventNotice(
            key: 'friend:${DateTime.now().millisecondsSinceEpoch}',
            title: 'New friend request',
            body: 'Someone wants to be your accountability friend.',
            route: '/social/friends',
          ),
        );
      }
      await _newActivity();
    } catch (e) {
      debugPrint('[macCrewAlerts] $e');
    } finally {
      _busy = false;
    }
  }

  Future<void> _newAlerts() async {
    final since = _alertsSince;
    final list = await _repo.alerts();
    for (final a in list) {
      if (a.owner.userId == _me) continue;
      if (since != null && !a.createdAt.isAfter(since)) continue;
      final body = crewAlertNoticeBody(a);
      if (body == null) continue;
      await _show(
        CrewEventNotice(
          key: 'alert:${a.id}',
          title: 'Crew alert',
          body: body,
          route: '/social/alerts/${a.id}',
        ),
      );
    }
    _alertsSince = DateTime.now();
  }

  Future<void> _newActivity() async {
    final seen = _activitySeen;
    final now = await _activityList();
    if (now == null) return;
    _activitySeen = {for (final a in now) a.sessionId};
    if (seen == null) return;
    for (final a in now) {
      if (seen.contains(a.sessionId)) continue;
      final minutes = a.plannedEndAt.difference(a.startedAt).inMinutes;
      await _show(
        CrewEventNotice(
          key: 'started:${a.sessionId}',
          title: 'Crew focus',
          body: '${a.owner.label} started $minutes min of focus. '
              'You are on the crew.',
          route: '/crew',
        ),
      );
    }
  }

  Future<Set<String>?> _activityIds() async {
    final list = await _activityList();
    return list == null ? null : {for (final a in list) a.sessionId};
  }

  Future<List<CrewActivity>?> _activityList() async {
    try {
      return await _repo.crewActivity();
    } catch (_) {
      return null;
    }
  }

  Future<void> _show(CrewEventNotice n) async {
    if (!_shown.add(n.key)) return;
    try {
      await _notify(n);
    } catch (_) {
      // The notification is optional.
    }
  }
}

/// The text of a crew alert, the same as the iPhone push. Null for an alert
/// that has no push (interrupted).
String? crewAlertNoticeBody(QuitAlert a) {
  final name = a.owner.label;
  final task = (a.taskTitle ?? '').trim();
  final taskSuffix = task.isEmpty ? '' : ' Task: $task.';
  switch (a.kind) {
    case AlertKind.earlyExit:
      return '$name quit focus ${a.minutesLeft ?? 0} min early.$taskSuffix';
    case AlertKind.wentDark:
      return '$name never checked in from focus.$taskSuffix';
    case AlertKind.lostDay:
      final total = a.mustWinsTotal ?? 0;
      final noun = total == 1 ? 'Must-Win' : 'Must-Wins';
      return '$name lost the day: ${a.mustWinsDone ?? 0} of $total $noun done.';
    case AlertKind.interrupted:
      return null;
  }
}
