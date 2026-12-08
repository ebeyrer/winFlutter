import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/errors.dart';
import '../../data/social/social_providers.dart';

/// My setting "Tell friends when I lose a day". Null while it loads, or if
/// no server is available.
final shareDayResultsProvider = FutureProvider.autoDispose<bool?>((ref) async {
  ref.watch(socialUserIdProvider);
  final repo = ref.watch(socialRepositoryProvider);
  if (repo == null) return null;
  return repo.shareDayResults();
});

/// The Settings switch for the lost-day alert and the shared day results.
class ShareResultsTile extends ConsumerStatefulWidget {
  const ShareResultsTile({super.key});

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
      title: const Text('Tell friends when I lose a day'),
      subtitle: const Text(
        'Friends get an alert and see your streak. '
        'Turn this off to keep your days private.',
      ),
      value: value ?? true,
      onChanged: value == null || _pending != null ? null : _set,
    );
  }
}
