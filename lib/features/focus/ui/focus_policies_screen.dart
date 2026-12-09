import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../ui/app_scaffold.dart';
import '../focus_policy_controller.dart';
import 'focus_block_copy.dart';
import 'focus_policy_editor_screen.dart';
import '../../../app/errors.dart';
import '../../../ui/components/error_state.dart';
import '../../../ui/spacing.dart';

class FocusPoliciesScreen extends ConsumerWidget {
  const FocusPoliciesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final policies = ref.watch(focusPolicyListProvider);

    return AppScaffold(
      title: 'Focus policies',
      actions: [
        IconButton(
          tooltip: 'Create',
          onPressed: () =>
              createAndOpenFocusPolicy(context, ref, fromDashboard: false),
          icon: const Icon(Icons.add),
        ),
      ],
      children: [
        policies.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ErrorState(
            title: 'Couldn’t load policies',
            message: friendlyError(e),
            onRetry: () => ref.invalidate(focusPolicyListProvider),
          ),
          data: (items) {
            if (items.isEmpty) {
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpace.s16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(FocusBlockCopy.policyExplainer),
                      const SizedBox(height: AppSpace.s12),
                      FilledButton.icon(
                        onPressed: () => createAndOpenFocusPolicy(
                          context,
                          ref,
                          fromDashboard: false,
                        ),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Create policy'),
                      ),
                    ],
                  ),
                ),
              );
            }
            return Column(
              children: [
                for (final p in items) ...[
                  Card(
                    child: ListTile(
                      title: Text(p.name),
                      subtitle: Text(FocusBlockCopy.policySubtitle(p)),
                      trailing: IconButton(
                        tooltip: 'Delete',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          final controller =
                              ref.read(focusPolicyListProvider.notifier);
                          final ok = await showDialog<bool>(
                                context: context,
                                builder: (ctx) => AlertDialog(
                                  title: const Text('Delete policy?'),
                                  content: Text('“${p.name}” will be removed.'),
                                  actions: [
                                    TextButton(
                                      onPressed: () =>
                                          Navigator.pop(ctx, false),
                                      child: const Text('Cancel'),
                                    ),
                                    FilledButton(
                                      onPressed: () => Navigator.pop(ctx, true),
                                      child: const Text('Delete'),
                                    ),
                                  ],
                                ),
                              ) ??
                              false;
                          if (!ok) return;
                          await controller.delete(p.id);
                        },
                      ),
                      onTap: () => context.go('/focus/policies/edit/${p.id}'),
                    ),
                  ),
                  const SizedBox(height: AppSpace.s12),
                ],
              ],
            );
          },
        ),
      ],
    );
  }
}
