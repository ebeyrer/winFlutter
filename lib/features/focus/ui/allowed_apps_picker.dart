import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/errors.dart';
import '../../../domain/focus/app_identifier.dart';
import '../../../platform/restriction_engine/app_catalog.dart';
import '../../../ui/spacing.dart';

/// Opens a full-height sheet where the user picks the apps that stay open
/// during a Focus session on Android.
///
/// Returns the new list, or null if the user closes the sheet without "Done".
Future<List<AppIdentifier>?> showAllowedAppsPicker(
  BuildContext context, {
  required List<AppIdentifier> initial,
}) {
  return showModalBottomSheet<List<AppIdentifier>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.92,
      child: AllowedAppsPicker(initial: initial),
    ),
  );
}

class AllowedAppsPicker extends ConsumerStatefulWidget {
  const AllowedAppsPicker({super.key, required this.initial});

  final List<AppIdentifier> initial;

  @override
  ConsumerState<AllowedAppsPicker> createState() => _AllowedAppsPickerState();
}

class _AllowedAppsPickerState extends ConsumerState<AllowedAppsPicker> {
  late Future<List<InstalledApp>> _apps;
  late final Set<String> _selected = {
    for (final a in widget.initial)
      if (a.platform == AppPlatform.android) a.id,
  };
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    _apps = ref.read(appCatalogProvider).listLaunchableApps();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _done(List<InstalledApp> apps) {
    final byId = {for (final a in apps) a.id: a};
    final result = <AppIdentifier>[
      for (final id in _selected)
        // Keep an app that is selected but not installed now. The user can
        // remove it in the editor.
        AppIdentifier(
          platform: AppPlatform.android,
          id: id,
          displayName: byId[id]?.displayName ??
              widget.initial
                  .where((a) => a.id == id)
                  .map((a) => a.displayName)
                  .firstOrNull,
        ),
    ]..sort(
        (a, b) => (a.displayName ?? a.id)
            .toLowerCase()
            .compareTo((b.displayName ?? b.id).toLowerCase()),
      );
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FutureBuilder<List<InstalledApp>>(
      future: _apps,
      builder: (context, snap) {
        final apps = snap.data ?? const <InstalledApp>[];
        final q = _search.text.trim().toLowerCase();
        final visible = q.isEmpty
            ? apps
            : apps
                .where(
                  (a) =>
                      a.displayName.toLowerCase().contains(q) ||
                      a.id.toLowerCase().contains(q),
                )
                .toList(growable: false);
        final chosenCount = apps
            .where((a) => !a.alwaysAllowed && _selected.contains(a.id))
            .length;

        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.s16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Allowed apps', style: theme.textTheme.titleLarge),
                    Gap.h4,
                    Text(
                      'These apps stay open during a session. All other apps '
                      'are blocked.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    Gap.h12,
                    TextField(
                      controller: _search,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: 'Search apps',
                      ),
                    ),
                    Gap.h8,
                  ],
                ),
              ),
              Expanded(
                child: switch (snap.connectionState) {
                  ConnectionState.done when snap.hasError => Center(
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpace.s16),
                        child: Text(
                          'Couldn’t load your apps. ${friendlyError(snap.error!)}',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ConnectionState.done => visible.isEmpty
                      ? const Center(child: Text('No apps found'))
                      : ListView.builder(
                          itemCount: visible.length,
                          itemBuilder: (context, i) {
                            final app = visible[i];
                            return _AppTile(
                              app: app,
                              selected: app.alwaysAllowed ||
                                  _selected.contains(app.id),
                              onChanged: app.alwaysAllowed
                                  ? null
                                  : (v) => setState(
                                        () => v
                                            ? _selected.add(app.id)
                                            : _selected.remove(app.id),
                                      ),
                            );
                          },
                        ),
                  _ => const Center(child: CircularProgressIndicator()),
                },
              ),
              Padding(
                padding: const EdgeInsets.all(AppSpace.s16),
                child: FilledButton(
                  onPressed: snap.hasData ? () => _done(apps) : null,
                  child: Text(
                    chosenCount == 0 ? 'Done' : 'Done ($chosenCount allowed)',
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _AppTile extends StatelessWidget {
  const _AppTile({
    required this.app,
    required this.selected,
    required this.onChanged,
  });

  final InstalledApp app;
  final bool selected;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final icon = app.iconPng;
    return CheckboxListTile(
      value: selected,
      onChanged: onChanged == null ? null : (v) => onChanged!(v ?? false),
      secondary: icon == null
          ? const Icon(Icons.android, size: 32)
          : Image.memory(icon, width: 32, height: 32, gaplessPlayback: true),
      title:
          Text(app.displayName, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: app.alwaysAllowed ? const Text('Always open') : null,
    );
  }
}
