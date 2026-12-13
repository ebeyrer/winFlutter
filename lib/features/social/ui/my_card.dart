import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../data/social/social_models.dart';
import '../../../data/social/social_providers.dart';
import '../../../ui/spacing.dart';
import 'crew_avatar.dart';
import 'friends_screen.dart'
    show inviteLinkFor, inviteShareText, shareTextProvider;

/// Copies text to the clipboard. Tests override it.
final copyTextProvider = Provider<Future<void> Function(String text)>(
  (ref) => (text) => Clipboard.setData(ClipboardData(text: text)),
);

/// My name, @username, copy, share and a QR code of my invite link (R4).
///
/// With no username it shows a "Choose your username" call to action.
class MyCard extends ConsumerWidget {
  const MyCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(myProfileProvider);
    final me = profile.valueOrNull;
    if (profile.isLoading && me == null) {
      return const Card(
        child: SizedBox(
          height: 120,
          child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
        ),
      );
    }
    if (me == null) return const _ChooseUsernameCard();
    return _MyCardBody(me: me);
  }
}

class _ChooseUsernameCard extends StatelessWidget {
  const _ChooseUsernameCard();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      key: const Key('my_card_choose_username'),
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Choose your username',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            Gap.h4,
            Text(
              'Friends find and add you by your @username.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            Gap.h12,
            FilledButton(
              onPressed: () => context.push(
                Uri(
                  path: '/social/username',
                  queryParameters: {'next': '/crew'},
                ).toString(),
              ),
              child: const Text('Choose your username'),
            ),
          ],
        ),
      ),
    );
  }
}

class _MyCardBody extends ConsumerWidget {
  const _MyCardBody({required this.me});

  final Profile me;

  void _toast(BuildContext context, String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _copy(BuildContext context, WidgetRef ref) async {
    try {
      await ref.read(copyTextProvider)('@${me.username}');
      if (context.mounted) _toast(context, 'Copied @${me.username}');
    } catch (_) {
      if (context.mounted) _toast(context, 'Could not copy.');
    }
  }

  Future<void> _share(BuildContext context, WidgetRef ref) async {
    try {
      await ref.read(shareTextProvider)(inviteShareText(me.username));
    } catch (_) {
      if (context.mounted) _toast(context, 'Could not open the share sheet.');
    }
  }

  void _showBigQr(BuildContext context, String link) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('@${me.username}', textAlign: TextAlign.center),
        content: SizedBox(
          width: 240,
          height: 240,
          child: _Qr(data: link, size: 240),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final link = inviteLinkFor(me.username).toString();
    final name = (me.displayName ?? '').trim();
    final copy = OutlinedButton.icon(
      key: const Key('my_card_copy'),
      onPressed: () => _copy(context, ref),
      icon: const Icon(Icons.copy, size: 18),
      label: const Text('Copy'),
    );
    final share = FilledButton.icon(
      key: const Key('my_card_share'),
      onPressed: () => _share(context, ref),
      icon: const Icon(Icons.ios_share, size: 18),
      label: const Text('Share'),
    );

    return Card(
      key: const Key('my_card'),
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          CrewAvatar(profile: me, radius: 16),
                          Gap.w8,
                          Flexible(
                            child: Text(
                              'My card',
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Gap.h12,
                      if (name.isNotEmpty)
                        Text(
                          name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      Text(
                        '@${me.username}',
                        key: const Key('my_card_username'),
                        style: (name.isEmpty
                                ? theme.textTheme.titleLarge
                                : theme.textTheme.titleMedium)
                            ?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Gap.h4,
                      Text(
                        'Friends scan this or search your username.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Gap.w12,
                Semantics(
                  label: 'QR code of your invite link',
                  button: true,
                  child: InkWell(
                    key: const Key('my_card_qr'),
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => _showBigQr(context, link),
                    child: _Qr(data: link, size: 104),
                  ),
                ),
              ],
            ),
            Gap.h12,
            // With a large text size, the buttons stack so the labels fit.
            if (MediaQuery.textScalerOf(context).scale(1) > 1.3) ...[
              copy,
              Gap.h8,
              share,
            ] else
              Row(
                children: [
                  Expanded(child: copy),
                  Gap.w8,
                  Expanded(child: share),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// A QR code on white, so that it scans in dark mode too.
class _Qr extends StatelessWidget {
  const _Qr({required this.data, required this.size});

  final String data;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
      ),
      child: QrImageView(
        data: data,
        padding: EdgeInsets.zero,
        backgroundColor: Colors.white,
      ),
    );
  }
}

/// The Settings row for my card: name and @username. A tap opens the
/// Crew tab. With no username it opens the username screen.
class MyCardSettingsTile extends ConsumerWidget {
  const MyCardSettingsTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasRepo = ref.watch(socialRepositoryProvider) != null;
    final me = ref.watch(myProfileProvider).valueOrNull;
    if (me == null) {
      return ListTile(
        key: const Key('settings_my_card'),
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.alternate_email),
        title: Text(hasRepo ? 'Choose your username' : 'Crew'),
        subtitle: Text(
          hasRepo
              ? 'Friends find you by it'
              : 'Friends, alerts and crew streaks',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => hasRepo
            ? context.push(
                Uri(
                  path: '/social/username',
                  queryParameters: {'next': '/crew'},
                ).toString(),
              )
            : context.go('/crew'),
      );
    }
    return ListTile(
      key: const Key('settings_my_card'),
      contentPadding: EdgeInsets.zero,
      leading: CrewAvatar(profile: me, radius: 18),
      title: Text(me.label),
      subtitle: Text('@${me.username} · My card'),
      trailing: const Icon(Icons.qr_code_2),
      onTap: () => context.go('/crew'),
    );
  }
}
