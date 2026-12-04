import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/social/social_models.dart';
import '../../../data/social/social_providers.dart';
import '../../../ui/spacing.dart';
import 'user_profile_sheet.dart';

const String _notFoundText = 'This alert is no longer available.';

/// Returns the header sentence of [alert]. It has the same words as the push.
String alertHeaderText(QuitAlert alert) {
  final name = alert.owner.label;
  switch (alert.kind) {
    case AlertKind.earlyExit:
      final left = alert.minutesLeft;
      if (left == null) return '$name quit focus early.';
      return '$name quit focus $left min early.';
    case AlertKind.wentDark:
      return '$name went dark ${alert.minutesIn} min into focus.';
  }
}

/// The detail of one alert.
///
/// The owner sees the reactions. A crew member sees the grid of images.
class AlertDetailScreen extends ConsumerWidget {
  const AlertDetailScreen({super.key, required this.alertId});

  final String alertId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final alertAsync = ref.watch(alertProvider(alertId));
    final meAsync = ref.watch(myProfileProvider);

    Widget body;
    if (alertAsync.hasError || meAsync.hasError) {
      body = _Message(
        text: _notFoundText,
        onRetry: () {
          ref.invalidate(alertProvider(alertId));
          ref.invalidate(myProfileProvider);
        },
      );
    } else if (alertAsync.isLoading || meAsync.isLoading) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      final alert = alertAsync.value;
      if (alert == null) {
        body = const _Message(text: _notFoundText);
      } else {
        final isOwner = meAsync.value?.userId == alert.owner.userId;
        body = _AlertBody(alert: alert, isOwner: isOwner);
      }
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Alert')),
      body: SafeArea(child: body),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text, this.onRetry});

  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.s16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(text, textAlign: TextAlign.center),
            if (onRetry != null) ...[
              const SizedBox(height: AppSpace.s12),
              OutlinedButton(onPressed: onRetry, child: const Text('Retry')),
            ],
          ],
        ),
      ),
    );
  }
}

class _AlertBody extends StatelessWidget {
  const _AlertBody({required this.alert, required this.isOwner});

  final QuitAlert alert;
  final bool isOwner;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final task = alert.taskTitle;
    return ListView(
      padding: const EdgeInsets.all(AppSpace.s16),
      children: [
        Text(alertHeaderText(alert), style: theme.textTheme.titleLarge),
        if (task != null && task.isNotEmpty) ...[
          const SizedBox(height: AppSpace.s8),
          Text('Task: $task', style: theme.textTheme.bodyLarge),
        ],
        const SizedBox(height: AppSpace.s16),
        if (isOwner)
          _ReactionList(alertId: alert.id)
        else
          _ReactionGrid(alertId: alert.id),
      ],
    );
  }
}

class _ReactionList extends ConsumerWidget {
  const _ReactionList({required this.alertId});

  final String alertId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(reactionsProvider(alertId));
    if (async.hasError) {
      return _Message(
        text: 'Could not load the reactions.',
        onRetry: () => ref.invalidate(reactionsProvider(alertId)),
      );
    }
    final list = async.value;
    if (list == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (list.isEmpty) {
      return const Text('No reactions yet.');
    }
    return Column(
      children: [
        for (final r in list)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: ReactionImage(reactionKey: r.key, size: 40),
            title: Text('${r.reactor.label} · ${r.key.label}'),
          ),
      ],
    );
  }
}

class _ReactionGrid extends ConsumerStatefulWidget {
  const _ReactionGrid({required this.alertId});

  final String alertId;

  @override
  ConsumerState<_ReactionGrid> createState() => _ReactionGridState();
}

class _ReactionGridState extends ConsumerState<_ReactionGrid> {
  /// The tile that the member tapped, until the server answer arrives.
  ReactionKey? _pending;

  ReactionKey? _current(List<Reaction> list, String? myId) {
    for (final r in list) {
      if (r.reactor.userId == myId) return r.key;
    }
    // RLS returns only my own reaction to a crew member.
    return list.isEmpty ? null : list.first.key;
  }

  Future<void> _react(ReactionKey key) async {
    final repo = ref.read(socialRepositoryProvider);
    if (repo == null) return;
    final container = ProviderScope.containerOf(context);
    final messenger = ScaffoldMessenger.of(context);
    final provider = reactionsProvider(widget.alertId);
    setState(() => _pending = key);
    try {
      await repo.react(widget.alertId, key);
      container.invalidate(provider);
      await container.read(provider.future);
    } catch (e) {
      if (!mounted) return;
      setState(() => _pending = null);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(socialErrorMessage(e))));
      return;
    }
    if (!mounted) return;
    setState(() => _pending = null);
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(reactionsProvider(widget.alertId));
    final myId = ref.watch(myProfileProvider).value?.userId;
    final list = async.value ?? const <Reaction>[];
    final selected = _pending ?? _current(list, myId);

    return GridView.count(
      crossAxisCount: 4,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: AppSpace.s8,
      crossAxisSpacing: AppSpace.s8,
      children: [
        for (final key in ReactionKey.values)
          ReactionTile(
            key: ValueKey('reaction-${key.wire}'),
            reactionKey: key,
            selected: key == selected,
            onTap: () => _react(key),
          ),
      ],
    );
  }
}

/// The image of one reaction. It shows the label if the asset is missing.
class ReactionImage extends StatelessWidget {
  const ReactionImage({super.key, required this.reactionKey, this.size});

  final ReactionKey reactionKey;
  final double? size;

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      reactionKey.assetPath,
      width: size,
      height: size,
      fit: BoxFit.cover,
      errorBuilder: (context, error, stack) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: Text(
          reactionKey.label,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.labelSmall,
        ),
      ),
    );
  }
}

/// One tile of the reaction grid.
class ReactionTile extends StatelessWidget {
  const ReactionTile({
    super.key,
    required this.reactionKey,
    required this.selected,
    required this.onTap,
  });

  final ReactionKey reactionKey;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return Semantics(
      label: reactionKey.label,
      button: true,
      selected: selected,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? color : Colors.transparent,
              width: 3,
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(9),
            child: ReactionImage(reactionKey: reactionKey),
          ),
        ),
      ),
    );
  }
}
