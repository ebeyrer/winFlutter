import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/errors.dart';
import '../../data/social/social_providers.dart';

/// The label of the share setting, in Settings and in onboarding.
const String kShareDayResultsLabel = 'Tell friends when I miss a day';

/// My setting "Tell friends when I miss a day". Off by default (opt-in).
/// Null while it loads, or if no server is available.
final shareDayResultsProvider = FutureProvider.autoDispose<bool?>((ref) async {
  ref.watch(socialUserIdProvider);
  final repo = ref.watch(socialRepositoryProvider);
  if (repo == null) return null;
  return repo.shareDayResults();
});

/// The switch for the lost-day alert and the shared day results.
///
/// Settings and the onboarding friends step both use it. Both read and write
/// the same server setting, so they always agree.
class ShareResultsTile extends ConsumerStatefulWidget {
  const ShareResultsTile({
    super.key,
    this.subtitle = 'Friends get an alert and see your streak. '
        'Off by default: your days stay private.',
  });

  final String subtitle;

  @override
  ConsumerState<ShareResultsTile> createState() => _ShareResultsTileState();
}

class _ShareResultsTileState extends ConsumerState<ShareResultsTile> {
  /// The value that the user set, until the server answers.
  bool? _pending;

  Future<void> _set(bool value) async {
    final repo = ref.read(socialRepositoryProvider);
    if (repo == null) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _pending = value);
    try {
      await repo.setShareDayResults(value);
      ref.invalidate(shareDayResultsProvider);
      await ref.read(shareDayResultsProvider.future);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
    if (mounted) setState(() => _pending = null);
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(shareDayResultsProvider);
    final value = _pending ?? async.valueOrNull;
    if (async.valueOrNull == null && !async.isLoading && _pending == null) {
      // No server (demo mode or offline at load): hide the row.
      return const SizedBox.shrink();
    }
    return SwitchListTile.adaptive(
      contentPadding: EdgeInsets.zero,
      title: const Text(kShareDayResultsLabel),
      subtitle: Text(widget.subtitle),
      value: value ?? false,
      onChanged: value == null || _pending != null ? null : _set,
    );
  }
}
