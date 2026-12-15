import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../app/auth.dart';
import '../../../app/errors.dart'
    show isObjectionableContentError, objectionableContentMessage;
import '../../../data/social/social_models.dart';
import '../../../data/social/social_providers.dart';
import '../../../ui/components/info_banner.dart';
import '../../../ui/components/legal_links.dart';
import '../../../ui/spacing.dart';
import '../../auth/apple_sign_in.dart';
import 'notification_primer.dart';

/// The copy for a user with an Apple "Hide My Email" address.
const String kRelayEmailUsernameTitle = 'Your email is hidden';
const String kRelayEmailUsernameMessage =
    'You signed in with Hide My Email, so friends can’t find you from their '
    'contacts. Share your username with them instead.';

/// The longest display name that the profiles table accepts.
const int _maxDisplayNameLength = 50;

/// The screen where the user claims a username.
///
/// [invitedBy] pre-fills the "Invited by?" field. After the claim, the
/// screen sends a friend request to that user.
///
/// [next] is the location to open after the save. The router sets it when
/// it sends the user here from a social screen. Null opens Friends.
class UsernameScreen extends ConsumerStatefulWidget {
  const UsernameScreen({super.key, this.invitedBy, this.next});

  final String? invitedBy;
  final String? next;

  @override
  ConsumerState<UsernameScreen> createState() => _UsernameScreenState();
}

class _UsernameScreenState extends ConsumerState<UsernameScreen> {
  late final TextEditingController _usernameController;
  late final TextEditingController _invitedByController;
  late final TextEditingController _displayNameController;

  /// Off for new users: finding someone by email is an opt-in.
  /// The server column still defaults to on (owned by the crew migrations),
  /// so the save turns it off explicitly unless the user opts in.
  bool _discoverable = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _usernameController = TextEditingController();
    _invitedByController = TextEditingController(text: widget.invitedBy ?? '');
    // Sign in with Apple saves the name in the user metadata. Offer it, also
    // when the auth state arrives later, unless the user typed a name.
    _displayNameController = TextEditingController();
    ref.listenManual(
      authStateProvider,
      (_, next) {
        final name = next.valueOrNull?.displayName;
        if (name != null && _displayNameController.text.isEmpty) {
          _displayNameController.text = name;
        }
      },
      fireImmediately: true,
    );
    _usernameController.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _invitedByController.dispose();
    _displayNameController.dispose();
    super.dispose();
  }

  bool get _canSave => !_saving && isValidUsername(_usernameController.text);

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

    // Friends see the name next to the username, and pushes use it instead
    // of "@sam_sim".
    String? displayName = _displayNameController.text.trim();
    if (displayName.isEmpty) displayName = null;
    if (displayName != null && displayName.length > _maxDisplayNameLength) {
      displayName = displayName.substring(0, _maxDisplayNameLength).trim();
    }

    final Profile me;
    try {
      me = await repo.claimUsername(username, displayName: displayName);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e is PostgrestException && e.code == '23505'
            ? 'That username is taken.'
            : isObjectionableContentError(e)
                ? objectionableContentMessage(e)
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
    // R2: a claimed username is the first point where push makes sense.
    primeNotifications(context);
    final next = widget.next ?? '/social/friends';
    // Keep the routes below, so that back returns to the origin.
    if (context.canPop()) {
      context.pushReplacement(next);
    } else {
      context.go(next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final email = ref.watch(authStateProvider).valueOrNull?.email;
    final relayEmail = isAppleRelayEmail(email);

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
            if (relayEmail) ...[
              Gap.h12,
              const InfoBanner(
                key: Key('relay_email_banner'),
                title: kRelayEmailUsernameTitle,
                message: kRelayEmailUsernameMessage,
              ),
            ],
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
              key: const Key('display_name_field'),
              controller: _displayNameController,
              enabled: !_saving,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.name],
              inputFormatters: [
                LengthLimitingTextInputFormatter(_maxDisplayNameLength),
              ],
              decoration: const InputDecoration(
                labelText: 'Display name (optional)',
                helperText: 'Friends see this in alerts, like “Sam”.',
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
            // Friends cannot know a relay address. The switch has no use.
            if (!relayEmail)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _discoverable,
                onChanged:
                    _saving ? null : (v) => setState(() => _discoverable = v),
                title: const Text('Let friends find me by email'),
                subtitle: const Text('Off by default. Your username works '
                    'without it.'),
              ),
            Gap.h16,
            const LegalLinks(
              key: Key('username_conduct_terms'),
              agreement: 'Be kind: no harassment, hate or sexual content, '
                  'and photos only of yourself. We remove content and '
                  'accounts that break the Terms of use.',
            ),
            Gap.h8,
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
