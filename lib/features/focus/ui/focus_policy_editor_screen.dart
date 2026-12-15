import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../domain/focus/app_identifier.dart';
import '../../../domain/focus/focus_friction.dart';
import '../../../domain/focus/focus_policy.dart';
import '../../../ui/app_scaffold.dart';
import '../../../ui/components/reachability_fab_cluster.dart';
import '../../../utils/iterable_extensions.dart';
import '../focus_policy_controller.dart';
import '../focus_providers.dart';
import 'allowed_apps_picker.dart';
import '../../../app/errors.dart';
import '../../../ui/spacing.dart';

/// Creates a default policy and opens it in the editor.
///
/// If [fromDashboard] is true, the editor opens directly on top of the focus
/// dashboard, and save returns to the dashboard. The user does not see the
/// policy list.
Future<void> createAndOpenFocusPolicy(
  BuildContext context,
  WidgetRef ref, {
  required bool fromDashboard,
}) async {
  final created =
      await ref.read(focusPolicyListProvider.notifier).createDefault();
  if (!context.mounted) return;
  context.go(
    fromDashboard
        ? '/focus/policy/${created.id}'
        : '/focus/policies/edit/${created.id}?closeOnSave=1',
  );
}

class FocusPolicyEditorScreen extends ConsumerStatefulWidget {
  const FocusPolicyEditorScreen({
    super.key,
    required this.policyId,
    this.closeOnSave = false,
    this.returnTo = '/focus/policies',
  });

  final String policyId;
  final bool closeOnSave;

  /// The route to open after the first save when [closeOnSave] is true.
  final String returnTo;

  @override
  ConsumerState<FocusPolicyEditorScreen> createState() =>
      _FocusPolicyEditorScreenState();
}

class _FocusPolicyEditorScreenState
    extends ConsumerState<FocusPolicyEditorScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  FocusPolicy? _policy;

  Future<void> _savePolicy({
    required FocusPolicy policy,
  }) async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final updated = policy.copyWith(
      name: _name.text.trim(),
      updatedAt: DateTime.now(),
    );
    final controller = ref.read(focusPolicyListProvider.notifier);
    await controller.upsert(updated);
    if (!mounted) return;

    final result = ref.read(focusPolicyListProvider);
    if (result.hasError) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(result.error!))),
      );
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Policy saved')),
    );

    if (widget.closeOnSave) {
      if (!context.mounted) return;
      context.go(widget.returnTo);
    }
  }

  @override
  void initState() {
    super.initState();
    _name = TextEditingController();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isIOS = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    final isAndroid =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final engine = ref.read(restrictionEngineProvider);
    final policies = ref.watch(focusPolicyListProvider).value ?? const [];
    _policy ??= policies.where((p) => p.id == widget.policyId).firstOrNull;
    final policy = _policy;

    if (policy == null) {
      return const AppScaffold(
        title: 'Edit Policy',
        children: [
          Card(
            child: Padding(
              padding: EdgeInsets.all(12),
              child: Text('Policy not found.'),
            ),
          ),
        ],
      );
    }

    _name.text = _name.text.isEmpty ? policy.name : _name.text;

    return AppScaffold(
      title: widget.closeOnSave ? 'New Policy' : 'Edit Policy',
      actions: [
        IconButton(
          tooltip: 'Save',
          onPressed: () => _savePolicy(policy: policy),
          icon: const Icon(Icons.save),
        ),
      ],
      floatingActionButton: ReachabilityFabCluster(
        actions: [
          if (isIOS)
            ReachabilityFabAction(
              icon: Icons.apps,
              tooltip: 'Choose apps (iOS)',
              onPressed: () async {
                try {
                  await engine.configureApps();
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Updated iOS blocked apps selection'),
                    ),
                  );
                } catch (_) {
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Couldn’t open the app picker. Try again.'),
                    ),
                  );
                }
              },
              semanticLabel: 'Choose apps to block on iOS',
            ),
          ReachabilityFabAction(
            icon: Icons.save,
            tooltip: 'Save',
            label: 'Save',
            isPrimary: true,
            onPressed: () => _savePolicy(policy: policy),
          ),
        ],
      ),
      children: [
        Form(
          key: _formKey,
          child: Column(
            children: [
              TextFormField(
                controller: _name,
                decoration: const InputDecoration(labelText: 'Name'),
                validator: (v) {
                  final t = v?.trim() ?? '';
                  if (t.isEmpty) return 'Name is required';
                  return null;
                },
              ),
              if (isIOS) ...[
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'iOS app blocking',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'On iOS, app blocking requires Apple\'s Screen Time picker to select apps to block.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: AppSpace.s12),
                        FilledButton.icon(
                          onPressed: () async {
                            try {
                              await engine.configureApps();
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Updated iOS blocked apps selection',
                                  ),
                                ),
                              );
                            } catch (_) {
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Couldn’t open the app picker. Try again.',
                                  ),
                                ),
                              );
                            }
                          },
                          icon: const Icon(Icons.apps),
                          label: const Text('Choose apps to block (iOS)'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              if (isAndroid) ...[
                const SizedBox(height: 12),
                _AllowedAppsCard(
                  apps: policy.allowedApps,
                  onChanged: (apps) => setState(
                    () => _policy = policy.copyWith(allowedApps: apps),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              _FrictionEditor(
                friction: policy.friction,
                onChanged: (f) =>
                    setState(() => _policy = policy.copyWith(friction: f)),
              ),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    isIOS
                        ? 'iOS note: Focus blocks the apps that you choose above. This choice applies to all your policies.'
                        : 'Android note: blocking uses an Accessibility Service, so it may not work on all phones.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Android: shows the allowed apps of the policy and opens the picker.
class _AllowedAppsCard extends StatelessWidget {
  const _AllowedAppsCard({required this.apps, required this.onChanged});

  final List<AppIdentifier> apps;
  final ValueChanged<List<AppIdentifier>> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final android =
        apps.where((a) => a.platform == AppPlatform.android).toList();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Allowed apps', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              'During a session, all apps are blocked except the apps below. '
              'Your home screen, phone app and keyboard always stay open.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: AppSpace.s12),
            if (android.isEmpty)
              Text(
                'No allowed apps yet.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else
              Wrap(
                spacing: AppSpace.s8,
                runSpacing: AppSpace.s8,
                children: [
                  for (final a in android)
                    InputChip(
                      label: Text(a.displayName ?? a.id),
                      onDeleted: () => onChanged(
                        [
                          for (final x in apps)
                            if (!(x.platform == a.platform && x.id == a.id)) x,
                        ],
                      ),
                      deleteButtonTooltipMessage: 'Remove',
                    ),
                ],
              ),
            const SizedBox(height: AppSpace.s12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () async {
                  final picked =
                      await showAllowedAppsPicker(context, initial: apps);
                  if (picked == null) return;
                  // Keep the entries of other platforms as they are.
                  onChanged([
                    for (final x in apps)
                      if (x.platform != AppPlatform.android) x,
                    ...picked,
                  ]);
                },
                icon: const Icon(Icons.apps),
                label: Text(
                  android.isEmpty
                      ? 'Choose allowed apps'
                      : 'Change allowed apps',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FrictionEditor extends StatefulWidget {
  const _FrictionEditor({required this.friction, required this.onChanged});

  final FocusFrictionSettings friction;
  final ValueChanged<FocusFrictionSettings> onChanged;

  @override
  State<_FrictionEditor> createState() => _FrictionEditorState();
}

class _FrictionEditorState extends State<_FrictionEditor> {
  late FocusFrictionSettings _f;

  @override
  void initState() {
    super.initState();
    _f = widget.friction;
  }

  @override
  void didUpdateWidget(covariant _FrictionEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.friction != widget.friction) {
      _f = widget.friction;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Friction', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            _NumberRow(
              label: 'Hold-to-unlock (sec)',
              value: _f.holdToUnlockSeconds,
              min: 1,
              max: 15,
              onChanged: (v) {
                setState(() => _f = _f.copyWith(holdToUnlockSeconds: v));
                widget.onChanged(_f);
              },
            ),
            _NumberRow(
              label: 'Unlock delay (sec)',
              value: _f.unlockDelaySeconds,
              min: 0,
              max: 120,
              onChanged: (v) {
                setState(() => _f = _f.copyWith(unlockDelaySeconds: v));
                widget.onChanged(_f);
              },
            ),
            _NumberRow(
              label: 'Emergency unlock (min)',
              value: _f.emergencyUnlockMinutes,
              min: 1,
              max: 30,
              onChanged: (v) {
                setState(() => _f = _f.copyWith(emergencyUnlockMinutes: v));
                widget.onChanged(_f);
              },
            ),
            _NumberRow(
              label: 'Max emergency unlocks/session',
              value: _f.maxEmergencyUnlocksPerSession,
              min: 0,
              max: 10,
              onChanged: (v) {
                setState(
                  () => _f = _f.copyWith(maxEmergencyUnlocksPerSession: v),
                );
                widget.onChanged(_f);
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _NumberRow extends StatelessWidget {
  const _NumberRow({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(child: Text(label)),
        IconButton(
          tooltip: 'Decrease $label',
          onPressed: value <= min ? null : () => onChanged(value - 1),
          icon: const Icon(Icons.remove_circle_outline),
        ),
        SizedBox(width: 36, child: Center(child: Text('$value'))),
        IconButton(
          tooltip: 'Increase $label',
          onPressed: value >= max ? null : () => onChanged(value + 1),
          icon: const Icon(Icons.add_circle_outline),
        ),
      ],
    );
  }
}
