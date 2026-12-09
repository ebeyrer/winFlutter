import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../data/social/social_models.dart';
import '../../../data/social/social_providers.dart';
import '../../../ui/spacing.dart';

/// The screen where the user claims a username.
///
/// [invitedBy] pre-fills the "Invited by?" field. After the claim, the
/// screen sends a friend request to that user.
class UsernameScreen extends ConsumerStatefulWidget {
  const UsernameScreen({super.key, this.invitedBy});

  final String? invitedBy;

  @override
  ConsumerState<UsernameScreen> createState() => _UsernameScreenState();
}

class _UsernameScreenState extends ConsumerState<UsernameScreen> {
  late final TextEditingController _usernameController;
  late final TextEditingController _invitedByController;

  bool _discoverable = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _usernameController = TextEditingController();
    _invitedByController = TextEditingController(text: widget.invitedBy ?? '');
    _usernameController.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _invitedByController.dispose();
    super.dispose();
  }

  bool get _canSave =>
      !_saving && isValidUsername(_usernameController.text);

  String _normalizeInviter(String raw) {
    var name = raw.trim();
    if (name.startsWith('@')) name = name.substring(1);
    return name.trim().toLowerCase();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || !mounted) return;
    _invitedByController.text = _normalizeInviter(text);
  }

  Future<void> _save() async {
    final repo = ref.read(socialRepositoryProvider);
    if (repo == null) {
      setState(() => _error = 'Social features are not available.');
      return;
    }
    final username = _usernameController.text;
    final inviter = _normalizeInviter(_invitedByController.text);
    final messenger = ScaffoldMessenger.of(context);

    setState(() {
      _saving = true;
      _error = null;
    });

    final Profile me;
    try {
      me = await repo.claimUsername(username);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e is PostgrestException && e.code == '23505'
            ? 'That username is taken.'
            : 'Could not save the username. Try again.';
      });
      return;
    }

    // The profile exists now. Later failures must not undo it.
    // The server default is on, so only call it for off.
    if (!_discoverable) {
      try {
        await repo.setDiscoverable(false);
      } catch (_) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Could not update your email privacy.')),
        );
      }
    }

    if (inviter.isNotEmpty && inviter != me.username) {
      try {
        final target = await repo.profileByUsername(inviter);
        if (target == null) {
          messenger.showSnackBar(
            SnackBar(content: Text('Could not find @$inviter')),
          );
        } else if (target.userId != me.userId) {
          await repo.sendRequest(target.userId);
        }
      } catch (_) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Could not send the invite request.')),
        );
      }
    }

    if (!mounted) return;
    ref.invalidate(myProfileProvider);
    context.go('/social/friends');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Choose a username'),
        actions: [
          // From the onboarding, this screen is the only route (context.go).
          // "Not now" lets the user skip the username and go to Today.
          if (!Navigator.of(context).canPop() &&
              GoRouter.maybeOf(context) != null)
            TextButton(
              onPressed: _saving ? null : () => context.go('/today'),
              child: const Text('Not now'),
            ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(AppSpace.s16),
          children: [
            Text(
              'Friends find you by this name.',
              style: theme.textTheme.bodyMedium,
            ),
            Gap.h16,
            TextField(
              key: const Key('username_field'),
              controller: _usernameController,
              enabled: !_saving,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.next,
              inputFormatters: [
                TextInputFormatter.withFunction(
                  (oldValue, newValue) => newValue.copyWith(
                    text: newValue.text.toLowerCase(),
                  ),
                ),
              ],
              decoration: InputDecoration(
                labelText: 'Username',
                prefixText: '@',
                helperText: '3–20 characters: a–z, 0–9, _',
                errorText: _error,
              ),
            ),
            Gap.h16,
            TextField(
              key: const Key('invited_by_field'),
              controller: _invitedByController,
              enabled: !_saving,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'Invited by?',
                prefixText: '@',
                suffixIcon: TextButton(
                  onPressed: _saving ? null : _paste,
                  child: const Text('Paste'),
                ),
              ),
            ),
            Gap.h12,
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _discoverable,
              onChanged:
                  _saving ? null : (v) => setState(() => _discoverable = v),
              title: const Text('Let friends find me by email'),
            ),
            Gap.h16,
            FilledButton(
              onPressed: _canSave ? _save : null,
              child: _saving
                  ? const SizedBox(
                      height: 18,
                      width: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }
}
