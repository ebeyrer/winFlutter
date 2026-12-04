import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../../app/env.dart';
import '../../../data/social/social_models.dart';
import '../../../data/social/social_providers.dart';
import '../../../ui/app_scaffold.dart';
import '../../../ui/components/section_header.dart';
import '../../../ui/spacing.dart';
import 'user_profile_sheet.dart';

/// Returns the invite link for [username].
///
/// The base comes from `INVITE_BASE_URL`.
Uri inviteLinkFor(String username) {
  return Uri.parse('${Env.fromSources().inviteBaseUrl}$username');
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

/// The friends screen: search, requests, sent requests and friends.
class FriendsScreen extends ConsumerStatefulWidget {
  const FriendsScreen({super.key, this.addUsername});

  /// The username that the route `/add/:username` passes in.
  final String? addUsername;

  @override
  ConsumerState<FriendsScreen> createState() => _FriendsScreenState();
}

class _FriendsScreenState extends ConsumerState<FriendsScreen> {
  final TextEditingController _searchController = TextEditingController();
  Timer? _debounce;
  int _searchToken = 0;
  List<Profile> _results = const [];
  bool _searching = false;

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
  Future<void> _run(Future<void> Function() action, String done) async {
    // Capture the container first. The screen can close during the await.
    final container = ProviderScope.containerOf(context);
    String message;
    try {
      await action();
      message = done;
    } catch (e) {
      message = socialErrorMessage(e);
    }
    container.invalidate(friendEdgesProvider);
    if (!mounted) return;
    _toast(message);
  }

  Future<void> _share() async {
    final me = await _safeMyProfile();
    if (!mounted) return;
    if (me == null) {
      _toast('Choose a username first.');
      return;
    }
    final link = inviteLinkFor(me.username);
    try {
      await ref.read(shareTextProvider)(
        'Hold me accountable on Win the Year: $link',
      );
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
    final friends = [
      for (final e in edges)
        if (e.status == FriendStatus.accepted) e,
    ];
    final nothing = incoming.isEmpty && outgoing.isEmpty && friends.isEmpty;
    final searchActive =
        _searchController.text.trim().length >= _minSearchLength;

    return AppScaffold(
      title: 'Friends',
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
                subtitle: Text('@${p.username}'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => UserProfileSheet.show(context, p),
              ),
        ],
        if (incoming.isNotEmpty) ...[
          const SectionHeader(title: 'Requests'),
          for (final e in incoming)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(e.other.label),
              subtitle: Text('@${e.other.username}'),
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
                            ),
                    child: const Text('Accept'),
                  ),
                ],
              ),
            ),
        ],
        if (outgoing.isNotEmpty) ...[
          const SectionHeader(title: 'Sent'),
          for (final e in outgoing)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(e.other.label),
              subtitle: Text('@${e.other.username}'),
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
              subtitle: Text('@${e.other.username}'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => UserProfileSheet.show(context, e.other),
            ),
        ],
        if (nothing && !searchActive && !edgesAsync.isLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: AppSpace.s24),
            child: Text(
              'No friends yet. Search for a username or share your invite link.',
              textAlign: TextAlign.center,
            ),
          ),
        Gap.h16,
        // Task 7 adds the "Find friends from contacts" button here.
        OutlinedButton.icon(
          onPressed: repo == null ? null : _share,
          icon: const Icon(Icons.ios_share),
          label: const Text('Share invite link'),
        ),
      ],
    );
  }
}
