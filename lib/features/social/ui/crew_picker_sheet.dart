import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme.dart';
import '../../../data/social/social_models.dart';
import '../../../data/social/social_providers.dart';
import '../../../ui/spacing.dart';
import '../crew_preferences.dart';
import 'crew_avatar.dart';
import 'crew_consent_widgets.dart' show refereeOptOutsProvider;
import 'friends_screen.dart' show inviteShareText, shareTextProvider;
import 'notification_primer.dart';

/// The crew choice that the app uses for the next session.
///
/// [choice] only holds friends that are still accepted. If [filtered] is
/// true, the source choice held ids of people who are no longer friends.
class EffectiveCrew {
  const EffectiveCrew({required this.choice, required this.filtered});

  final CrewChoice choice;
  final bool filtered;
}

final _savedCrewProvider = FutureProvider.autoDispose<CrewChoice>((ref) {
  return ref.watch(crewPreferencesProvider).load();
});

/// The pending choice, or else the saved choice, without ex-friends.
final effectiveCrewProvider =
    Provider.autoDispose<AsyncValue<EffectiveCrew>>((ref) {
  final pending = ref.watch(pendingCrewChoiceProvider);
  final source = pending != null
      ? AsyncData<CrewChoice>(pending)
      : ref.watch(_savedCrewProvider);
  final friends = ref.watch(acceptedFriendsProvider);

  if (source.hasError) {
    return AsyncError(source.error!, source.stackTrace ?? StackTrace.empty);
  }
  if (friends.hasError) {
    return AsyncError(friends.error!, friends.stackTrace ?? StackTrace.empty);
  }
  final base = source.valueOrNull;
  final list = friends.valueOrNull;
  if (base == null || list == null) return const AsyncLoading();

  final friendIds = {for (final f in list) f.userId};
  final kept = [
    for (final id in base.memberIds)
      if (friendIds.contains(id)) id,
  ];
  return AsyncData(
    EffectiveCrew(
      choice: base.withMembers(kept),
      filtered: kept.length != base.memberIds.length,
    ),
  );
});

// ---------------------------------------------------------------------------
// Stake (R11)
// ---------------------------------------------------------------------------

/// The preset amounts of the stake chips, in cents.
const List<int> stakePresetCents = [500, 1000, 2000];

/// Returns the cents of a custom dollar amount ("12" or "12.50"), or null
/// if the text is not a number.
int? parseStakeDollars(String text) {
  final t = text.trim().replaceAll(r'$', '').replaceAll(',', '.');
  if (t.isEmpty) return null;
  final v = double.tryParse(t);
  if (v == null || v.isNaN || v.isInfinite) return null;
  return (v * 100).round();
}

/// Formats cents as "$10" or "$12.50".
String formatStakeCents(int cents) {
  if (cents % 100 == 0) return '\$${cents ~/ 100}';
  return '\$${(cents / 100).toStringAsFixed(2)}';
}

/// Returns the first problem of a stake, or null if it is valid.
String? stakeError({
  required int? amountCents,
  required String charity,
  required String? refereeId,
  required Iterable<String> crewIds,
}) {
  if (amountCents == null ||
      amountCents < CrewStake.minCents ||
      amountCents > CrewStake.maxCents) {
    return 'Pick an amount from \$1 to \$100.';
  }
  final c = charity.trim();
  if (c.isEmpty) return 'Name the charity.';
  if (c.length > 80) return 'Use 80 characters or less for the charity.';
  if (refereeId == null || !crewIds.contains(refereeId)) {
    return 'Pick a referee from your crew.';
  }
  return null;
}

const String charityNotAllowedText =
    "That charity name has words we don't allow. Use another name.";

/// The crew row text (R21: each friend gets an invite and can say no).
String crewRowText(int n) => n == 1
    ? '1 friend invited. If they say yes, they see if you quit.'
    : '$n friends invited. Those who say yes see if you quit.';

/// R22: the stake waits for the referee.
const String stakeRefereeCopy =
    'Your referee gets 10 minutes to say yes. If they say no or do not '
    'answer, the session runs without a stake and we tell you.';

/// The friends of [crew] who can be the referee (R24: not those who said
/// "never make me referee").
List<Profile> refereeCandidates(List<Profile> crew, Set<String> optOuts) => [
      for (final p in crew)
        if (!optOuts.contains(p.userId)) p,
    ];

const String stakeHonorCopy =
    'Win the Year never charges you. If you quit early, you owe this to the '
    'charity and your referee checks.';

// ---------------------------------------------------------------------------
// Crew row (R13)
// ---------------------------------------------------------------------------

/// Shows who will know if the user quits, on the focus start card.
///
/// With no crew it says so and offers "Add crew" (or "Invite a friend")
/// and "Start solo". [onStartSolo] starts the session with no crew; with
/// null, the row has no "Start solo" button.
class CrewRow extends ConsumerWidget {
  const CrewRow({super.key, this.onStartSolo});

  final VoidCallback? onStartSolo;

  Future<void> _openPicker(BuildContext context, WidgetRef ref) async {
    final choice = await CrewPickerSheet.show(context);
    if (choice == null) return;
    ref.read(pendingCrewChoiceProvider.notifier).state = choice;
    // R2: a picked crew is a moment where push makes sense.
    if (choice.memberIds.isNotEmpty && context.mounted) {
      primeNotifications(context);
    }
  }

  Future<void> _invite(BuildContext context, WidgetRef ref) async {
    final me = ref.read(myProfileProvider).valueOrNull;
    if (me == null) return;
    try {
      await ref.read(shareTextProvider)(inviteShareText(me.username));
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open the share sheet.')),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Demo mode has no repository. Then the row does not show.
    if (ref.watch(socialRepositoryProvider) == null) {
      return const SizedBox.shrink();
    }

    final profile = ref.watch(myProfileProvider);
    final crew = ref.watch(effectiveCrewProvider);
    final friendsList = ref.watch(acceptedFriendsProvider).valueOrNull;

    if (profile.hasValue && profile.value == null) {
      return _row(
        context,
        'Set up a username to add a crew',
        () => context.push('/social/username'),
      );
    }

    final effective = crew.valueOrNull;
    if (effective == null || !profile.hasValue || friendsList == null) {
      // Still loading, or a load failed. Show a neutral row.
      return _row(context, 'Crew', null);
    }

    if (effective.filtered) {
      // Replace the stale ids before the session starts.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        ref.read(pendingCrewChoiceProvider.notifier).state = effective.choice;
      });
    }

    final ids = effective.choice.memberIds;
    if (ids.isEmpty) {
      return _SoloRow(
        hasFriends: friendsList.isNotEmpty,
        onAddCrew: () => _openPicker(context, ref),
        onInvite: () => _invite(context, ref),
        onStartSolo: onStartSolo == null
            ? null
            : () {
                ref.read(pendingCrewChoiceProvider.notifier).state = CrewChoice(
                  memberIds: const [],
                  hideTaskName: effective.choice.hideTaskName,
                );
                onStartSolo!();
              },
      );
    }

    final byId = {for (final f in friendsList) f.userId: f};
    final members = [
      for (final id in ids)
        if (byId[id] case final p?) p,
    ];
    final n = ids.length;
    final text = crewRowText(n);
    final stake = effective.choice.stake;
    final theme = Theme.of(context);
    return InkWell(
      key: const Key('crew_row'),
      borderRadius: BorderRadius.circular(kRadiusMedium),
      onTap: () => _openPicker(context, ref),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpace.s8),
        child: Row(
          children: [
            CrewAvatarStack(profiles: members),
            Gap.w12,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(text, style: theme.textTheme.bodyLarge),
                  if (stake != null)
                    Text(
                      '${formatStakeCents(stake.amountCents)} to '
                      '${stake.charity} if you quit',
                      key: const Key('crew_row_stake'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, String text, VoidCallback? onTap) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.group_outlined),
      title: Text(text),
      trailing: onTap == null ? null : const Icon(Icons.chevron_right),
      onTap: onTap,
    );
  }
}

class _SoloRow extends StatelessWidget {
  const _SoloRow({
    required this.hasFriends,
    required this.onAddCrew,
    required this.onInvite,
    required this.onStartSolo,
  });

  final bool hasFriends;
  final VoidCallback onAddCrew;
  final VoidCallback onInvite;
  final VoidCallback? onStartSolo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final add = hasFriends
        ? OutlinedButton.icon(
            key: const Key('crew_row_add_crew'),
            onPressed: onAddCrew,
            icon: const Icon(Icons.group_add_outlined, size: 18),
            label: const Text('Add crew'),
          )
        : OutlinedButton.icon(
            key: const Key('crew_row_invite'),
            onPressed: onInvite,
            icon: const Icon(Icons.ios_share, size: 18),
            label: const Text('Invite a friend'),
          );
    final solo = onStartSolo == null
        ? null
        : FilledButton.tonal(
            key: const Key('crew_row_start_solo'),
            onPressed: onStartSolo,
            child: const Text('Start solo'),
          );
    return Container(
      key: const Key('crew_row_solo'),
      margin: const EdgeInsets.symmetric(vertical: AppSpace.s8),
      padding: const EdgeInsets.all(AppSpace.s12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(kRadiusMedium),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.person_outline, color: scheme.onSurfaceVariant),
              Gap.w12,
              Expanded(
                child: Text(
                  'Just you today. That counts.',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ],
          ),
          Gap.h12,
          // With a large text size, the buttons stack so the labels fit.
          if (MediaQuery.textScalerOf(context).scale(1) > 1.3) ...[
            add,
            if (solo != null) ...[Gap.h8, solo],
          ] else
            Row(
              children: [
                Expanded(child: add),
                if (solo != null) ...[Gap.w8, Expanded(child: solo)],
              ],
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Picker sheet
// ---------------------------------------------------------------------------

/// A bottom sheet where the user picks the crew for one focus session.
class CrewPickerSheet extends ConsumerStatefulWidget {
  const CrewPickerSheet({super.key});

  /// Returns the new choice, or null if the user closes the sheet.
  static Future<CrewChoice?> show(BuildContext context) {
    return showModalBottomSheet<CrewChoice>(
      context: context,
      // Above the tab bar, so the stake form has room.
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const CrewPickerSheet(),
    );
  }

  @override
  ConsumerState<CrewPickerSheet> createState() => _CrewPickerSheetState();
}

class _CrewPickerSheetState extends ConsumerState<CrewPickerSheet> {
  // Set once from the current choice, after the data is loaded.
  Set<String>? _selected;
  bool? _hideTaskName;

  // The stake form (R11).
  bool _stakeInit = false;
  bool _stakeOn = false;

  /// A preset amount in cents, or null for a custom amount.
  int? _preset = 1000;
  final TextEditingController _custom = TextEditingController();
  final TextEditingController _charity = TextEditingController();
  String? _refereeId;

  @override
  void dispose() {
    _custom.dispose();
    _charity.dispose();
    super.dispose();
  }

  void _initStake(CrewChoice choice) {
    if (_stakeInit) return;
    _stakeInit = true;
    final current = choice.stake;
    final draft = ref.read(crewPreferencesProvider).loadStakeDraft();
    _stakeOn = current != null;
    final cents = current?.amountCents ?? draft.amountCents ?? 1000;
    if (stakePresetCents.contains(cents)) {
      _preset = cents;
    } else {
      _preset = null;
      _custom.text = formatStakeCents(cents).substring(1);
    }
    _charity.text = current?.charity ?? draft.charity;
    _refereeId = current?.refereeId ?? draft.refereeId;
  }

  int? get _amountCents => _preset ?? parseStakeDollars(_custom.text);

  /// The selected friends, in list order.
  List<Profile> _crew(List<Profile> friends) => [
        for (final f in friends)
          if (_selected!.contains(f.userId)) f,
      ];

  /// Read here; build watches the provider, so a load rebuilds the sheet.
  Set<String> get _optOuts =>
      ref.read(refereeOptOutsProvider).valueOrNull ?? const {};

  String? _referee(List<Profile> crew) {
    final ids =
        refereeCandidates(crew, _optOuts).map((p) => p.userId).toList();
    if (_refereeId != null && ids.contains(_refereeId)) return _refereeId;
    return ids.isEmpty ? null : ids.first;
  }

  String? _stakeProblem(List<Profile> crew) {
    if (!_stakeOn || crew.isEmpty) return null;
    final candidates = refereeCandidates(crew, _optOuts);
    if (candidates.isEmpty) {
      return 'Nobody on this crew referees stakes. Add someone who does.';
    }
    return stakeError(
      amountCents: _amountCents,
      charity: _charity.text,
      refereeId: _referee(crew),
      crewIds: candidates.map((p) => p.userId),
    );
  }

  bool _checking = false;

  Future<void> _done(List<Profile> friends) async {
    final crew = _crew(friends);
    final ids = [for (final f in crew) f.userId];
    CrewStake? stake;
    if (_stakeOn && crew.isNotEmpty && _stakeProblem(crew) == null) {
      stake = CrewStake(
        amountCents: _amountCents!,
        charity: _charity.text.trim(),
        refereeId: _referee(crew)!,
      );
    }
    if (stake != null) {
      // The crew sees the charity name in a push. The server filter rejects
      // objectionable names (guideline 1.2); check early for a clear message.
      final repo = ref.read(socialRepositoryProvider);
      if (repo != null) {
        setState(() => _checking = true);
        var allowed = true;
        try {
          allowed = await repo.isContentAllowed(stake.charity);
        } catch (_) {
          // Offline: the server checks again when the session starts.
        }
        if (!mounted) return;
        setState(() => _checking = false);
        if (!allowed) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            const SnackBar(content: Text(charityNotAllowedText)),
          );
          return;
        }
      }
    }
    if (!mounted) return;
    Navigator.of(context).pop(
      CrewChoice(
        memberIds: ids,
        hideTaskName: _hideTaskName ?? false,
        stake: stake,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final friends = ref.watch(acceptedFriendsProvider);
    final crewAsync = ref.watch(effectiveCrewProvider);
    ref.watch(refereeOptOutsProvider);
    final theme = Theme.of(context);

    final list = friends.valueOrNull;
    final effective = crewAsync.valueOrNull;
    if (list == null || effective == null) {
      return const SizedBox(
        height: 160,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    _selected ??= effective.choice.memberIds.toSet();
    _hideTaskName ??= effective.choice.hideTaskName;
    _initStake(effective.choice);

    if (list.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'It’s just you for now, and that counts. Add a friend any time to build a crew.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () {
                final router = GoRouter.of(context);
                Navigator.of(context).pop();
                router.push('/social/friends');
              },
              child: const Text('Find friends'),
            ),
          ],
        ),
      );
    }

    final crew = _crew(list);
    final problem = _stakeProblem(crew);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final f in list)
                    CheckboxListTile(
                      value: _selected!.contains(f.userId),
                      title: Text(f.label),
                      subtitle: f.handleLine == null ? null : Text(f.handleLine!),
                      onChanged: (v) => setState(() {
                        if (v ?? false) {
                          _selected!.add(f.userId);
                        } else {
                          _selected!.remove(f.userId);
                        }
                      }),
                    ),
                  SwitchListTile(
                    value: _hideTaskName ?? false,
                    title: const Text('Hide task name'),
                    onChanged: (v) => setState(() => _hideTaskName = v),
                  ),
                  if (crew.isNotEmpty) ...[
                    const Divider(),
                    _stakeSection(context, crew, problem),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const Key('crew_picker_done'),
                  onPressed: problem == null && !_checking
                      ? () => _done(list)
                      : null,
                  child: const Text('Done'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stakeSection(
    BuildContext context,
    List<Profile> crew,
    String? problem,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final referee = _referee(crew);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          key: const Key('stake_switch'),
          value: _stakeOn,
          title: const Text('Put money on it'),
          subtitle: const Text('Optional. Pledge to a charity if you quit.'),
          onChanged: (v) => setState(() => _stakeOn = v),
        ),
        if (_stakeOn)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.s16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: AppSpace.s8,
                  runSpacing: AppSpace.s8,
                  children: [
                    for (final c in stakePresetCents)
                      ChoiceChip(
                        key: Key('stake_chip_$c'),
                        label: Text(formatStakeCents(c)),
                        selected: _preset == c,
                        onSelected: (_) => setState(() => _preset = c),
                      ),
                    ChoiceChip(
                      key: const Key('stake_chip_custom'),
                      label: const Text('Custom'),
                      selected: _preset == null,
                      onSelected: (_) => setState(() => _preset = null),
                    ),
                  ],
                ),
                if (_preset == null) ...[
                  Gap.h12,
                  TextField(
                    key: const Key('stake_custom_field'),
                    controller: _custom,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                      LengthLimitingTextInputFormatter(6),
                    ],
                    decoration: const InputDecoration(
                      labelText: 'Amount (USD 1-100)',
                      prefixText: '\$ ',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ],
                Gap.h12,
                TextField(
                  key: const Key('stake_charity_field'),
                  controller: _charity,
                  textCapitalization: TextCapitalization.words,
                  inputFormatters: [LengthLimitingTextInputFormatter(80)],
                  decoration: const InputDecoration(
                    labelText: 'Charity',
                    hintText: 'For example, Red Cross',
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                Gap.h12,
                DropdownButtonFormField<String>(
                  // A new crew makes a new field, so its value is always
                  // a crew member.
                  key: ValueKey(
                    'stake_referee_${crew.map((p) => p.userId).join(',')}',
                  ),
                  initialValue: referee,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Referee'),
                  items: [
                    // R24: friends who never referee are not offered.
                    for (final p in refereeCandidates(crew, _optOuts))
                      DropdownMenuItem(
                        value: p.userId,
                        child: Text(
                          p.handleLine == null
                              ? p.label
                              : '${p.label} (${p.handleLine})',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (v) => setState(() => _refereeId = v),
                ),
                Gap.h8,
                Text(
                  stakeRefereeCopy,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                Gap.h12,
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.volunteer_activism_outlined,
                      size: 18,
                      color: scheme.onSurfaceVariant,
                    ),
                    Gap.w8,
                    Expanded(
                      child: Text(
                        stakeHonorCopy,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
                if (problem != null) ...[
                  Gap.h8,
                  Text(
                    problem,
                    key: const Key('stake_error'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                Gap.h8,
              ],
            ),
          ),
      ],
    );
  }
}
