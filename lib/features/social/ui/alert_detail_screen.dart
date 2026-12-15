import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/social/social_models.dart';
import '../../../data/social/social_providers.dart';
import '../../../ui/spacing.dart';
import 'user_profile_sheet.dart';

const String _notFoundText = 'This alert is no longer available.';
const String _loadErrorText =
    'Could not load this alert. Check your connection and try again.';

/// Returns the header sentence of [alert]. It has the same words as the push.
///
/// With [mine], the viewer is the owner: the sentence says "You" / "Your".
String alertHeaderText(QuitAlert alert, {bool mine = false}) {
  final name = mine ? 'You' : alert.owner.label;
  switch (alert.kind) {
    case AlertKind.earlyExit:
      final left = alert.minutesLeft;
      if (left == null) return '$name quit focus early.';
      return '$name quit focus $left min early.';
    case AlertKind.wentDark:
      return '$name never checked in from focus.';
    case AlertKind.lostDay:
      final total = alert.mustWinsTotal ?? 0;
      final done = alert.mustWinsDone ?? 0;
      final noun = total == 1 ? 'Must-Win' : 'Must-Wins';
      return '$name lost the day: $done of $total $noun done.';
    case AlertKind.interrupted:
      return mine
          ? 'Your session was interrupted (the app closed).'
          : "$name's session was interrupted (the app closed).";
  }
}

/// A short-lived URL for a clown photo, or null.
final clownPhotoUrlProvider =
    FutureProvider.autoDispose.family<String?, String>((ref, path) async {
  final repo = ref.watch(socialRepositoryProvider);
  if (repo == null) return null;
  return repo.clownPhotoUrl(path);
});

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
    Profile? sender;
    QuitAlert? reported;
    if (alertAsync.hasError || meAsync.hasError) {
      // F17: a failed load is not a missing alert.
      body = _Message(
        text: _loadErrorText,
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
        if (!isOwner) {
          sender = alert.owner;
          reported = alert;
        }
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Alert'),
        actions: [
          // App Review guideline 1.2: a user can report content where it
          // shows. The profile sheet has Report and Block.
          if (sender != null)
            IconButton(
              tooltip: 'Report or block',
              icon: const Icon(Icons.flag_outlined),
              onPressed: () => UserProfileSheet.show(
                context,
                sender!,
                alertId: reported?.id,
                photoPath: reported?.photoPath,
              ),
            ),
        ],
      ),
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
        Text(alertHeaderText(alert, mine: isOwner),
            style: theme.textTheme.titleLarge),
        if (task != null && task.isNotEmpty) ...[
          const SizedBox(height: AppSpace.s8),
          Text('Task: $task', style: theme.textTheme.bodyLarge),
        ],
        if (alert.photoPath != null) ...[
          const SizedBox(height: AppSpace.s16),
          _ClownPhoto(path: alert.photoPath!),
        ] else if (alert.photoExpiredAt(DateTime.now())) ...[
          const SizedBox(height: AppSpace.s16),
          const PhotoMissingRow(expired: true),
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

/// The clown photo of an early exit. If the photo cannot load, it
/// collapses to a small row, so that the alert stays readable (F18).
class _ClownPhoto extends ConsumerStatefulWidget {
  const _ClownPhoto({required this.path});

  final String path;

  @override
  ConsumerState<_ClownPhoto> createState() => _ClownPhotoState();
}

class _ClownPhotoState extends ConsumerState<_ClownPhoto> {
  bool _failed = false;

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(clownPhotoUrlProvider(widget.path));
    final url = async.value;
    final noUrl = !async.isLoading && (async.hasError || url == null);
    if (_failed || noUrl) return const PhotoMissingRow(expired: false);

    final theme = Theme.of(context);
    return Semantics(
      label: 'Clown photo',
      image: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: AspectRatio(
          aspectRatio: 3 / 4,
          child: ColoredBox(
            color: theme.colorScheme.surfaceContainerHighest,
            child: url == null
                ? const Center(child: CircularProgressIndicator())
                : Image.network(
                    url,
                    fit: BoxFit.cover,
                    errorBuilder: (context, error, stack) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted && !_failed) {
                          setState(() => _failed = true);
                        }
                      });
                      return const SizedBox.shrink();
                    },
                  ),
          ),
        ),
      ),
    );
  }
}

/// A small row in place of a clown photo that is gone or cannot load.
class PhotoMissingRow extends StatelessWidget {
  const PhotoMissingRow({super.key, required this.expired});

  final bool expired;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    return Row(
      key: const Key('photo_missing'),
      children: [
        Icon(Icons.hide_image_outlined, size: 18, color: color),
        const SizedBox(width: AppSpace.s8),
        // Flexible lets the label wrap at large text sizes instead of
        // overflowing the row.
        Flexible(
          child: Text(
            expired ? 'Photo expired' : 'Photo unavailable',
            style: theme.textTheme.bodyMedium?.copyWith(color: color),
          ),
        ),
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
            borderRadius: BorderRadius.circular(8),
            child: ReactionImage(reactionKey: reactionKey),
          ),
        ),
      ),
    );
  }
}
