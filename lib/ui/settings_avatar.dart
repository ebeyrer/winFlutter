import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/social/social_providers.dart';

class SettingsAvatar extends ConsumerWidget {
  const SettingsAvatar({super.key, this.onMore});

  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(myProfileProvider).value;
    final initials = (profile?.label ?? '')
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .take(2)
        .map((word) => word.characters.first.toUpperCase())
        .join();
    final avatar = CircleAvatar(
      radius: 18,
      child: initials.isEmpty
          ? const Icon(Icons.person_outline)
          : ExcludeSemantics(child: FittedBox(child: Text(initials))),
    );
    if (onMore != null) {
      return PopupMenuButton<String>(
        tooltip: 'Settings and more',
        icon: avatar,
        onSelected: (item) {
          if (item == 'more') {
            onMore!();
          } else {
            context.push('/settings');
          }
        },
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'settings', child: Text('Settings')),
          PopupMenuItem(value: 'more', child: Text('More')),
        ],
      );
    }
    return IconButton(
      tooltip: 'Settings',
      onPressed: () => context.push('/settings'),
      icon: avatar,
    );
  }
}
