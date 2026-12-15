import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../app/env.dart';
import '../../../app/links.dart';
import '../../../data/social/social_models.dart';
import '../../../data/social/social_providers.dart';
import '../../../data/social/social_repository.dart';
import '../../../ui/app_scaffold.dart';
import '../../../ui/components/section_header.dart';
import '../../../ui/spacing.dart';
import '../../score/score_providers.dart';
import '../contacts_reader.dart';
import 'notification_primer.dart';
import 'user_profile_sheet.dart';
import '../social_badge.dart';

/// Returns the invite link for [username].
///
/// The base comes from `INVITE_BASE_URL`.
Uri inviteLinkFor(String username) {
  return Uri.parse('${Env.fromSources().inviteBaseUrl}$username');
}

/// Returns the share text for [username].
String inviteShareText(String username) {
  return 'Hold me accountable on Win the Year. '
      'Get the beta: $testFlightLink '
      'Then add me: ${inviteLinkFor(username)} (@$username)';
}

/// Shares a text with the system share sheet.
typedef ShareText = Future<void> Function(String text);

/// The share function. Tests override it to skip the platform channel.
final shareTextProvider = Provider<ShareText>(
  (ref) => (text) async {
    await SharePlus.instance.share(ShareParams(text: text));
  },
);

const Duration _searchDebounce = Duration(milliseconds: 300);
const int _minSearchLength = 2;

/// The server raises an error for more emails than this.
const int _maxContactEmails = 2000;

const String _noMatchText = 'No contacts use Win the Year yet.';
const String _deniedText = 'Allow Contacts access in Settings to find friends.';

/// The friends screen: search, requests, sent requests and friends.
class FriendsScreen extends StatelessWidget {
  const FriendsScreen({super.key, this.addUsername});

  /// The username that the route `/add/:username` passes in.
  final String? addUsername;

  @override
  Widget build(BuildContext context) {
    // After the onboarding, this screen is the only route (context.go), so it
    // has no back button and no tab bar. "Done" pops if it can, else it
    // goes to Today.
    final isRoot = !Navigator.of(context).canPop();
    final showDone = isRoot && GoRouter.maybeOf(context) != null;

    return AppScaffold(
      title: 'Friends',
      actions: [
        if (showDone)
          TextButton(
            onPressed: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go('/today');
              }
            },
            child: const Text('Done'),
          ),
      ],
      children: [FriendsPanel(addUsername: addUsername)],
    );
  }
}

/// The parts of [FriendsPanel].
enum FriendsPanelPart {
  /// Everything: search, requests, sent, friends, contacts, invite.
  all,

  /// Only the incoming requests (the Crew tab shows them near the top).
  requests,

  /// Everything but the incoming requests.
  friends,
}

/// The friends UI without a page around it. The Friends screen and the
/// Crew tab use it.
class FriendsPanel extends ConsumerStatefulWidget {
  const FriendsPanel({
    super.key,
    this.addUsername,
    this.part = FriendsPanelPart.all,
    this.showInvite = true,
    this.showEmptyText = true,
  });

  /// The username that the route `/add/:username` passes in.
  final String? addUsername;
  final FriendsPanelPart part;

  /// False hides the "Share invite link" button (a page shows its own).
  final bool showInvite;

  /// False hides the "No friends yet" text (a page shows its own).
  final bool showEmptyText;

  @override
  ConsumerState<FriendsPanel> createState() => _FriendsPanelState();
}

class _FriendsPanelState extends ConsumerState<FriendsPanel> {
  final TextEditingController _searchController = TextEditingController();
  Timer? _debounce;
  int _searchToken = 0;
  List<Profile> _results = const [];
  bool _searching = false;

  // The state of the contacts match.
  bool _matching = false;
  String? _contactsMessage;
  List<Profile> _contactMatches = const [];
  final Set<String> _requestedIds = {};

  @override
  void initState() {
    super.initState();
    final name = widget.addUsername;
    if (name != null && name.trim().isNotEmpty) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _openByUsername(name));
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openByUsername(String raw) async {
    var name = raw.trim();
    if (name.startsWith('@')) name = name.substring(1);
    name = name.toLowerCase();
    final repo = ref.read(socialRepositoryProvider);
    if (repo == null) {
      _toast('Social features are not available.');
      return;
    }
    try {
      final profile = await repo.profileByUsername(name);
      if (!mounted) return;
      if (profile == null) {
        _toast('Could not find @$name');
        return;
      }
      await UserProfileSheet.show(context, profile);
    } catch (e) {
      if (!mounted) return;
      _toast(socialErrorMessage(e));
    }
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    final query = value.trim();
    final token = ++_searchToken;
    if (query.length < _minSearchLength) {
      setState(() {
        _results = const [];
        _searching = false;
      });
      return;
    }
    _debounce = Timer(_searchDebounce, () => _search(query, token));
  }

  Future<void> _search(String query, int token) async {
    final repo = ref.read(socialRepositoryProvider);
    if (repo == null) return;
    setState(() => _searching = true);
    try {
      final found = await repo.search(query);
      if (!mounted || token != _searchToken) return;
      setState(() {
        _results = found;
        _searching = false;
      });
    } catch (e) {
      if (!mounted || token != _searchToken) return;
      setState(() => _searching = false);
      _toast(socialErrorMessage(e));
    }
  }

  /// Runs one action and shows a SnackBar. An exception never leaves it.
  Future<void> _run(
    Future<void> Function() action,
    String done, {
    bool askPushPermission = false,
  }) async {
    // Capture the container first. The screen can close during the await.
    final container = ProviderScope.containerOf(context);
    String message;
    var ok = false;
    try {
      await action();
      message = done;
      ok = true;
    } catch (e) {
      message = socialErrorMessage(e);
    }
    container.invalidate(friendEdgesProvider);
    // An answered request no longer waits: the Crew tab badge drops now,
    // not at the next refresh.
    _refreshBadge(container);
    if (!mounted) return;
    _toast(message);
    // R2: ask for push in context, with the primer first.
    if (ok && askPushPermission) primeNotifications(context);
  }

  /// Finds the contacts that use the app. An exception never leaves it.
  ///
  /// The permission request happens here, on the tap, and not before.
  Future<void> _findFromContacts() async {
    final repo = ref.read(socialRepositoryProvider);
    if (repo == null || _matching) return;
    final reader = ref.read(contactsReaderProvider);
    setState(() {
      _matching = true;
      _contactsMessage = null;
      _contactMatches = const [];
    });
    String? message;
    String? toast;
    var matches = const <Profile>[];
    try {
      final raw = await reader.readEmails();
      if (raw == null) {
        message = _deniedText;
      } else {
        final emails = normalizeEmails(raw).take(_maxContactEmails).toList();
        if (emails.isEmpty) {
          message = _noMatchText;
        } else {
          final found = await repo.matchContacts(emails);
          final hidden = await _hiddenProfileIds();
          matches = [
            for (final p in found)
              if (!hidden.contains(p.userId)) p,
          ];
          if (matches.isEmpty) message = _noMatchText;
        }
      }
    } catch (e) {
      if (e is PostgrestException && e.code == 'PT429') {
        toast = 'Too many tries. Try again later.';
      } else {
        toast = socialErrorMessage(e);
      }
    }
    if (!mounted) return;
    setState(() {
      _matching = false;
      _contactsMessage = message;
      _contactMatches = matches;
      _requestedIds.clear();
    });
    if (toast != null) _toast(toast);
  }

  /// Returns the ids of my profile and of each profile with a friend edge.
  Future<Set<String>> _hiddenProfileIds() async {
    final ids = <String>{};
    final me = await _safeMyProfile();
    if (me != null) ids.add(me.userId);
    try {
      final edges = await ref.read(friendEdgesProvider.future);
      for (final e in edges) {
        ids.add(e.other.userId);
      }
    } catch (_) {
      // Use the last known edges if the refresh fails.
      final edges = ref.read(friendEdgesProvider).valueOrNull ?? const [];
      for (final e in edges) {
        ids.add(e.other.userId);
      }
    }
    return ids;
  }

  /// Sends a request to a contact match. An exception never leaves it.
  Future<void> _addContact(Profile profile) async {
    final repo = ref.read(socialRepositoryProvider);
    if (repo == null) return;
    // Capture the container first. The screen can close during the await.
    final container = ProviderScope.containerOf(context);
    String? toast;
    try {
      await repo.sendRequest(profile.userId);
      container.invalidate(friendEdgesProvider);
    } catch (e) {
      toast = socialErrorMessage(e, notAllowed: cannotAddText);
    }
    if (!mounted) return;
    if (toast != null) {
      _toast(toast);
      return;
    }
    setState(() => _requestedIds.add(profile.userId));
    primeNotifications(context);
  }

  Future<void> _share() async {
    final me = await _safeMyProfile();
    if (!mounted) return;
    if (me == null) {
      _toast('Choose a username first.');
      return;
    }
    try {
      await ref.read(shareTextProvider)(inviteShareText(me.username));
    } catch (_) {
      if (!mounted) return;
      _toast('Could not open the share sheet.');
    }
  }

  Future<Profile?> _safeMyProfile() async {
    try {
      return await ref.read(myProfileProvider.future);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = ref.watch(socialRepositoryProvider);
    final edgesAsync = ref.watch(friendEdgesProvider);
    final edges = edgesAsync.valueOrNull ?? const <FriendEdge>[];

    final incoming = [
      for (final e in edges)
        if (e.status == FriendStatus.pending && e.incoming) e,
    ];
    final outgoing = [
      for (final e in edges)
        if (e.status == FriendStatus.pending && !e.incoming) e,
    ];
    // The friends with the longest streak come first.
    final streaks = ref.watch(friendStreaksProvider);
    final friends = [
      for (final e in edges)
        if (e.status == FriendStatus.accepted) e,
    ]..sort((a, b) {
        final byStreak = (streaks[b.other.userId] ?? 0)
            .compareTo(streaks[a.other.userId] ?? 0);
        if (byStreak != 0) return byStreak;
        return a.other.label
            .toLowerCase()
            .compareTo(b.other.label.toLowerCase());
      });
    final nothing = incoming.isEmpty && outgoing.isEmpty && friends.isEmpty;
    final searchActive =
        _searchController.text.trim().length >= _minSearchLength;

    final part = widget.part;
    if (part == FriendsPanelPart.requests) {
      if (incoming.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionHeader(title: 'Requests'),
          for (final e in incoming) _requestTile(repo, e),
        ],
      );
    }
    final showRequests = part == FriendsPanelPart.all;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const Key('friend_search_field'),
          controller: _searchController,
          enabled: repo != null,
          autocorrect: false,
          enableSuggestions: false,
          onChanged: (v) {
            setState(() {});
            _onQueryChanged(v);
          },
          decoration: const InputDecoration(
            labelText: 'Search by username',
            prefixIcon: Icon(Icons.search),
          ),
        ),
        if (searchActive) ...[
          Gap.h8,
          if (_searching)
            const Padding(
              padding: EdgeInsets.all(AppSpace.s8),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else if (_results.isEmpty)
            const Padding(
              padding: EdgeInsets.all(AppSpace.s8),
              child: Text('No users found.'),
            )
          else
            for (final p in _results)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(p.label),
                subtitle: _handle(p),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => UserProfileSheet.show(context, p),
              ),
        ],
        // F4: a failed load is not "no friends". Offer a retry.
        if (edgesAsync.hasError && !edgesAsync.hasValue)
          FriendsLoadError(
            onRetry: () => ref.invalidate(friendEdgesProvider),
          ),
        if (showRequests && incoming.isNotEmpty) ...[
          const SectionHeader(title: 'Requests'),
          for (final e in incoming) _requestTile(repo, e),
        ],
        if (outgoing.isNotEmpty) ...[
          const SectionHeader(title: 'Sent'),
          for (final e in outgoing)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(e.other.label),
              subtitle: _handle(e.other),
              onTap: () => UserProfileSheet.show(context, e.other),
              trailing: TextButton(
                onPressed: repo == null
                    ? null
                    : () => _run(
                          () => repo.removeFriend(e.other.userId),
                          'Request canceled.',
                        ),
                child: const Text('Cancel'),
              ),
            ),
        ],
        if (friends.isNotEmpty) ...[
          const SectionHeader(title: 'Friends'),
          for (final e in friends)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(e.other.label),
              subtitle: _friendSubtitle(e.other, streaks[e.other.userId]),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => UserProfileSheet.show(context, e.other),
            ),
        ],
        if (widget.showEmptyText &&
            nothing &&
            !edgesAsync.hasError &&
            !searchActive &&
            !edgesAsync.isLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: AppSpace.s24),
            child: Text(
              'No friends yet. Search for a username or share your invite link.',
              textAlign: TextAlign.center,
            ),
          ),
        Gap.h16,
        // Contacts work only on iOS in this version.
        if (contactsSupported)
          OutlinedButton.icon(
            onPressed: repo == null || _matching ? null : _findFromContacts,
            icon: const Icon(Icons.contacts_outlined),
            label: const Text('Find friends from contacts'),
          ),
        if (_matching)
          const Padding(
            padding: EdgeInsets.all(AppSpace.s8),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          ),
        if (_contactsMessage case final text?)
          Padding(
            padding: const EdgeInsets.all(AppSpace.s8),
            child: Text(text, textAlign: TextAlign.center),
          ),
        for (final p in _contactMatches)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(p.label),
            subtitle: _handle(p),
            trailing: _requestedIds.contains(p.userId)
                ? const Text('Requested')
                : FilledButton(
                    onPressed: repo == null ? null : () => _addContact(p),
                    child: const Text('Add'),
                  ),
          ),
        if (widget.showInvite) ...[
          Gap.h8,
          OutlinedButton.icon(
            onPressed: repo == null ? null : _share,
            icon: const Icon(Icons.ios_share),
            label: const Text('Share invite link'),
          ),
        ],
      ],
    );
  }

  Widget _requestTile(SocialRepository? repo, FriendEdge e) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(e.other.label),
      subtitle: _handle(e.other),
      onTap: () => UserProfileSheet.show(context, e.other),
      trailing: Wrap(
        spacing: AppSpace.s8,
        children: [
          TextButton(
            onPressed: repo == null
                ? null
                : () => _run(
                      () => repo.respond(e.id, accept: false),
                      'Request declined.',
                    ),
            child: const Text('Decline'),
          ),
          FilledButton(
            onPressed: repo == null
                ? null
                : () => _run(
                      () => repo.respond(e.id, accept: true),
                      'Request accepted.',
                      askPushPermission: true,
                    ),
            child: const Text('Accept'),
          ),
        ],
      ),
    );
  }
}

/// The error state when the friend list cannot load (offline).
class FriendsLoadError extends StatelessWidget {
  const FriendsLoadError({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      key: const Key('friends_load_error'),
      padding: const EdgeInsets.symmetric(vertical: AppSpace.s16),
      child: Column(
        children: [
          Icon(Icons.cloud_off_outlined, color: theme.colorScheme.onSurfaceVariant),
          Gap.h8,
          Text(
            'Could not load your friends. Check your connection.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium,
          ),
          Gap.h8,
          OutlinedButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }
}

/// The handle line under a name, or null when the name is the handle (F27).
Widget? _handle(Profile p) {
  final handle = p.handleLine;
  return handle == null ? null : Text(handle);
}

/// "@sam", "@sam · 5-day streak" or "5-day streak". A streak of 0 shows
/// nothing. With no display name the title is already the handle (F27).
Widget? _friendSubtitle(Profile p, int? streak) {
  final parts = [
    if (p.handleLine case final h?) h,
    if (streak != null && streak > 0) '$streak-day streak',
  ];
  return parts.isEmpty ? null : Text(parts.join(' · '));
}

/// Drops the Crew tab badge now. The container can be gone if the app closed
/// during the action: then there is no badge to update.
void _refreshBadge(ProviderContainer container) {
  try {
    unawaited(container.read(socialBadgeCountsProvider.notifier).refresh());
  } on StateError catch (_) {
    // Disposed container.
  }
}
