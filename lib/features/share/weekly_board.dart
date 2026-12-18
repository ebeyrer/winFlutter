import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/social/social_models.dart';
import '../../data/social/social_providers.dart';
import '../../ui/components/section_header.dart';
import '../../ui/spacing.dart';
import '../score/score_providers.dart';
import '../social/ui/crew_screen.dart';
import '../social/ui/crew_avatar.dart';
import '../rollups/progress_providers.dart';
import '../../utils/ymd_utils.dart';
import '../today/today_date_label.dart';

Map<String, int> weeklyWins(DateTime now, Iterable<DayResult> results) {
  final monday = shiftCalendarDays(now, 1 - now.weekday);
  final today = shiftCalendarDays(now, 0);
  final days = <String, Set<DateTime>>{};
  for (final r in results) {
    final day = shiftCalendarDays(r.date, 0);
    if (day.isBefore(monday) || day.isAfter(today)) continue;
    final wins = days.putIfAbsent(r.userId, () => {});
    if (r.won) wins.add(day);
  }
  return days.map((id, dates) => MapEntry(id, dates.length));
}

class WeeklyBoard extends ConsumerWidget {
  const WeeklyBoard({super.key, required this.myId, required this.now});
  final String myId;
  final DateTime now;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final friends = ref.watch(acceptedFriendsProvider).value;
    if (friends == null || friends.isEmpty) return const SizedBox.shrink();
    final shared = ref.watch(friendDayResultsProvider).value;
    final mine = ref.watch(myDayResultsProvider).value;
    if (shared == null || mine == null) return const SizedBox.shrink();
    final counts = weeklyWins(now, [...mine, ...shared]);
    final names = {
      myId: 'You',
      for (final f in friends)
        if (counts.containsKey(f.userId)) f.userId: f.label,
    };
    final ids = names.keys.toList()
      ..sort((a, b) {
        final diff = (counts[b] ?? 0).compareTo(counts[a] ?? 0);
        return diff != 0 ? diff : names[a]!.compareTo(names[b]!);
      });
    final streaks = ref.watch(crewStreaksProvider).value;
    final own = ref.watch(progressStatsProvider(formatYmd(now))).value;
    final people = {
      for (final f in friends) f.userId: f,
      myId: ref.watch(myProfileProvider).value,
    };
    void details(String id) {
      final friend = streaks?.where((s) => s.friend.userId == id).firstOrNull;
      final current = id == myId ? own?.currentStreak : friend?.current;
      final best = id == myId ? own?.bestStreak : friend?.best;
      showModalBottomSheet<void>(
        context: context,
        builder: (_) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: ListTile(
              title: Text(names[id]!),
              subtitle: Text(
                'Current streak  ${current ?? "—"} days\nBest streak  ${best ?? "—"} days',
              ),
            ),
          ),
        ),
      );
    }

    final scores = [for (final id in ids) counts[id] ?? 0];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(title: 'Weekly wins'),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(AppSpace.s16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Settled days since Monday',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (ids.length == 1) ...[
                  Gap.h8,
                  const Text(
                    'Friends appear when they share a result this week.',
                  ),
                ],
                for (final (i, id) in ids.indexed) ...[
                  Gap.h12,
                  Semantics(
                    container: true,
                    button: true,
                    onTap: () => details(id),
                    excludeSemantics: true,
                    label:
                        'Rank ${scores.indexOf(scores[i]) + 1}, ${names[id]}, ${scores[i]} ${scores[i] == 1 ? "win" : "wins"}',
                    child: InkWell(
                      onTap: () => details(id),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: Row(
                          children: [
                            Text(
                              '#${scores.indexOf(scores[i]) + 1}',
                              style: Theme.of(context).textTheme.labelLarge,
                            ),
                            Gap.w12,
                            if (people[id] case final person?) ...[
                              CrewAvatar(profile: person),
                              Gap.w12,
                            ],
                            Expanded(
                              child: Text(
                                names[id]!,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ),
                            Gap.w8,
                            Text(
                              '${scores[i]} W',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(
                                    color:
                                        Theme.of(context).colorScheme.primary,
                                    fontWeight: FontWeight.w800,
                                  ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
