import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/social/social_providers.dart';

class SettingsAvatar extends ConsumerWidget {
  const SettingsAvatar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(myProfileProvider).value;
    final initials = (profile?.label ?? '')
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .take(2)
        .map((word) => word.characters.first.toUpperCase())
        .join();
    return IconButton(
      tooltip: 'Settings',
      onPressed: () => context.push('/settings'),
      icon: CircleAvatar(
        radius: 18,
        child: initials.isEmpty
            ? const Icon(Icons.person_outline)
            : ExcludeSemantics(child: FittedBox(child: Text(initials))),
      ),
    );
  }
}
