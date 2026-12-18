import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../data/social/social_models.dart';
import '../../../data/social/social_providers.dart';
import 'alert_detail_screen.dart';
import 'crew_consent_widgets.dart';
import '../../../ui/spacing.dart';
import '../../../ui/components/root_close_button.dart';

/// The list of alerts, in two tabs: mine and from my friends.
class AlertsScreen extends ConsumerWidget {
  const AlertsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final alertsAsync = ref.watch(alertsProvider);
    final meAsync = ref.watch(myProfileProvider);

    Widget body;
    // F19: open on the tab that has alerts. A crew member with no own
    // alerts sees the friends' alerts first.
    var initialTab = 0;
    if (alertsAsync.hasError || meAsync.hasError) {
      body = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Could not load the alerts.'),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () {
                ref.invalidate(alertsProvider);
                ref.invalidate(myProfileProvider);
              },
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    } else if (alertsAsync.isLoading || meAsync.isLoading) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      final myId = meAsync.value?.userId;
      final all = [...?alertsAsync.value]
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      final mine = [
        for (final a in all)
          if (a.owner.userId == myId) a
      ];
      final others = [
        for (final a in all)
          if (a.owner.userId != myId) a
      ];
      if (mine.isEmpty && others.isNotEmpty) initialTab = 1;
      body = TabBarView(
        children: [
          _AlertList(alerts: mine),
          _AlertList(alerts: others),
        ],
      );
    }

    return DefaultTabController(
      // A new key makes a new controller once the data says which tab.
      key: ValueKey('alerts-tab-$initialTab'),
      initialIndex: initialTab,
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          leading: rootCloseButton(context),
          title: const Text('Alerts'),
          actions: [
            IconButton(
              tooltip: 'Crew notifications',
              icon: const Icon(Icons.notifications_outlined),
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                builder: (_) => const SafeArea(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.all(AppSpace.s16),
                    child: FriendStrugglesTile(),
                  ),
                ),
              ),
            ),
          ],
          bottom: const TabBar(
            tabs: [Tab(text: 'Mine'), Tab(text: 'Friends')],
          ),
        ),
        body: SafeArea(child: body),
      ),
    );
  }
}

class _AlertList extends ConsumerWidget {
  const _AlertList({required this.alerts});

  final List<QuitAlert> alerts;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(alertsProvider);
        await ref.read(alertsProvider.future);
      },
      child: alerts.isEmpty
          ? ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: const [
                SizedBox(height: AppSpace.s24),
                Center(child: Text('No alerts yet.')),
              ],
            )
          : ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              itemCount: alerts.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (context, i) {
                final a = alerts[i];
                final me = ref.watch(socialUserIdProvider);
                return ListTile(
                  title: Text(alertHeaderText(a, mine: a.owner.userId == me)),
                  subtitle: Text(_shortDate(a.createdAt)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push('/social/alerts/${a.id}'),
                );
              },
            ),
    );
  }
}

String _shortDate(DateTime when) {
  final local = when.toLocal();
  final diff = DateTime.now().difference(local);
  if (diff.inMinutes < 1) return 'Just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
  if (diff.inHours < 24) return '${diff.inHours} h ago';
  if (diff.inDays < 7) return '${diff.inDays} d ago';
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  return '${local.year}-$m-$d';
}
