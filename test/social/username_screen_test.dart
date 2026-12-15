import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import 'package:win_flutter/app/auth.dart';
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/data/social/social_repository.dart';
import 'package:win_flutter/features/onboarding/onboarding_flow.dart';
import 'package:win_flutter/features/social/ui/username_screen.dart';

import 'fake_social_repository.dart';

const _helper = '3–20 characters: a–z, 0–9, _';

Profile _profile(String id, String username) => Profile(
      userId: id,
      username: username,
      displayName: null,
      discoverableByEmail: true,
    );

/// Claim fails with a Postgres unique violation.
class _TakenRepository extends FakeSocialRepository {
  @override
  Future<Profile> claimUsername(String username, {String? displayName}) {
    throw const PostgrestException(message: 'duplicate', code: '23505');
  }
}

/// The request to the inviter fails.
class _RequestFailsRepository extends FakeSocialRepository {
  _RequestFailsRepository({super.users});

  @override
  Future<void> sendRequest(String userId) {
    throw Exception('boom');
  }
}

Future<void> _pump(
  WidgetTester tester,
  SocialRepository repo, {
  String? invitedBy,
  AuthState? auth,
}) async {
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (_, __) => UsernameScreen(invitedBy: invitedBy),
      ),
      GoRoute(
        path: '/social/friends',
        builder: (_, __) => const Scaffold(body: Text('friends page')),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        socialRepositoryProvider.overrideWithValue(repo),
        if (auth != null)
          authStateProvider.overrideWith((ref) => Stream.value(auth)),
      ],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

Finder get _usernameField => find.byKey(const Key('username_field'));
Finder get _saveButton => find.widgetWithText(FilledButton, 'Save');

void main() {
  testWidgets('not_now_leaves_a_root_username_screen', (tester) async {
    final router = GoRouter(
      initialLocation: '/social/username',
      routes: [
        GoRoute(
          path: '/today',
          builder: (_, __) => const Scaffold(body: Text('today page')),
        ),
        GoRoute(
          path: '/social/username',
          builder: (_, __) => const UsernameScreen(),
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          socialRepositoryProvider.overrideWithValue(FakeSocialRepository()),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    final notNow = find.widgetWithText(TextButton, 'Not now');
    expect(notNow, findsOneWidget);
    await tester.tap(notNow);
    await tester.pumpAndSettle();

    expect(find.text('today page'), findsOneWidget);
  });

  testWidgets('rejects_invalid_username', (tester) async {
    await _pump(tester, FakeSocialRepository());

    await tester.enterText(_usernameField, 'Ev');
    await tester.pump();

    expect(tester.widget<FilledButton>(_saveButton).onPressed, isNull);
    expect(find.text(_helper), findsOneWidget);
  });

  testWidgets('lowercases_input_as_the_user_types', (tester) async {
    await _pump(tester, FakeSocialRepository());

    await tester.enterText(_usernameField, 'EvAn');
    await tester.pump();

    expect(find.text('evan'), findsOneWidget);
    expect(tester.widget<FilledButton>(_saveButton).onPressed, isNotNull);
  });

  testWidgets('claims_and_sends_invite_request', (tester) async {
    final repo =
        FakeSocialRepository(users: {'sam': _profile('sam-id', 'sam')});
    await _pump(tester, repo, invitedBy: 'sam');

    expect(find.text('sam'), findsOneWidget);

    await tester.enterText(_usernameField, 'evan');
    await tester.pump();
    await tester.tap(_saveButton);
    await tester.pumpAndSettle();

    expect(repo.calls, containsAllInOrder(['claim:evan', 'request:sam-id']));
    // Email discovery is off unless the user opts in.
    expect(repo.calls, contains('discoverable:false'));
    expect(find.text('friends page'), findsOneWidget);
  });

  testWidgets('unknown_inviter_shows_error_but_keeps_profile', (tester) async {
    final repo = FakeSocialRepository();
    await _pump(tester, repo, invitedBy: 'ghost');

    await tester.enterText(_usernameField, 'evan');
    await tester.pump();
    await tester.tap(_saveButton);
    await tester.pumpAndSettle();

    expect(repo.calls, contains('claim:evan'));
    expect(repo.me?.username, 'evan');
    expect(repo.calls.where((c) => c.startsWith('request:')), isEmpty);
    expect(find.text('Could not find @ghost'), findsOneWidget);
    expect(find.text('friends page'), findsOneWidget);
  });

  testWidgets('failed_invite_request_keeps_profile', (tester) async {
    final repo = _RequestFailsRepository(
      users: {'sam': _profile('sam-id', 'sam')},
    );
    await _pump(tester, repo, invitedBy: 'sam');

    await tester.enterText(_usernameField, 'evan');
    await tester.pump();
    await tester.tap(_saveButton);
    await tester.pumpAndSettle();

    expect(repo.me?.username, 'evan');
    expect(find.text('friends page'), findsOneWidget);
  });

  testWidgets('inviter_is_normalized_and_self_invite_is_skipped',
      (tester) async {
    final repo = FakeSocialRepository(
      users: {'evan': _profile('me', 'evan')},
    );
    await _pump(tester, repo);

    await tester.enterText(
      find.byKey(const Key('invited_by_field')),
      ' @Evan ',
    );
    await tester.enterText(_usernameField, 'evan');
    await tester.pump();
    await tester.tap(_saveButton);
    await tester.pumpAndSettle();

    expect(repo.calls.where((c) => c.startsWith('request:')), isEmpty);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('discoverable_switch_defaults_off', (tester) async {
    await _pump(tester, FakeSocialRepository());

    final tile = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, 'Let friends find me by email'),
    );
    expect(tile.value, isFalse);
  });

  testWidgets('switch_off_calls_set_discoverable_false', (tester) async {
    final repo = FakeSocialRepository();
    await _pump(tester, repo);

    await tester.enterText(_usernameField, 'evan');
    await tester.pump();
    await tester.tap(_saveButton);
    await tester.pumpAndSettle();

    expect(
      repo.calls,
      containsAllInOrder(['claim:evan', 'discoverable:false']),
    );
  });

  testWidgets('opting_in_leaves_discovery_on', (tester) async {
    final repo = FakeSocialRepository();
    await _pump(tester, repo);

    await tester.tap(find.text('Let friends find me by email'));
    await tester.enterText(_usernameField, 'evan');
    await tester.pump();
    await tester.tap(_saveButton);
    await tester.pumpAndSettle();

    expect(repo.calls, contains('claim:evan'));
    expect(repo.calls.where((c) => c.startsWith('discoverable')), isEmpty);
  });

  testWidgets('the optional display name goes with the claim', (tester) async {
    final repo = FakeSocialRepository();
    await _pump(tester, repo);

    await tester.enterText(
      find.byKey(const Key('display_name_field')),
      '  Sam  ',
    );
    await tester.enterText(_usernameField, 'sam_sim');
    await tester.pump();
    await tester.tap(_saveButton);
    await tester.pumpAndSettle();

    expect(repo.me?.displayName, 'Sam');
  });

  testWidgets('an empty display name saves none', (tester) async {
    final repo = FakeSocialRepository();
    await _pump(tester, repo);

    await tester.enterText(_usernameField, 'sam_sim');
    await tester.pump();
    await tester.tap(_saveButton);
    await tester.pumpAndSettle();

    expect(repo.me?.displayName, isNull);
  });

  testWidgets('taken_username_shows_inline_error', (tester) async {
    await _pump(tester, _TakenRepository());

    await tester.enterText(_usernameField, 'evan');
    await tester.pump();
    await tester.tap(_saveButton);
    await tester.pumpAndSettle();

    expect(find.text('That username is taken.'), findsOneWidget);
    expect(find.text('friends page'), findsNothing);
  });

  group('relay email (Sign in with Apple, Hide My Email)', () {
    const relay = AuthState.signedIn(
      isDemo: false,
      userId: 'me',
      email: 'x7y2k9@privaterelay.appleid.com',
      displayName: 'Evan Beyrer',
    );
    const plain = AuthState.signedIn(
      isDemo: false,
      userId: 'me',
      email: 'evan@example.com',
    );

    testWidgets('a relay user sees why the username matters; no email switch',
        (tester) async {
      await _pump(tester, FakeSocialRepository(), auth: relay);

      expect(find.byKey(const Key('relay_email_banner')), findsOneWidget);
      expect(find.text(kRelayEmailUsernameMessage), findsOneWidget);
      expect(find.text('Let friends find me by email'), findsNothing);
    });

    testWidgets('an email user sees no change', (tester) async {
      await _pump(tester, FakeSocialRepository(), auth: plain);

      expect(find.byKey(const Key('relay_email_banner')), findsNothing);
      expect(find.text('Let friends find me by email'), findsOneWidget);
    });

    testWidgets('the Apple name becomes the display name of the profile',
        (tester) async {
      final repo = FakeSocialRepository();
      await _pump(tester, repo, auth: relay);

      await tester.enterText(_usernameField, 'evan');
      await tester.pump();
      await tester.ensureVisible(_saveButton);
      await tester.pumpAndSettle();
      await tester.tap(_saveButton);
      await tester.pumpAndSettle();

      expect(repo.me?.displayName, 'Evan Beyrer');
    });

    test('the onboarding friends step does not promise a contact match', () {
      final relayCopy =
          friendsStepUsernameCopy('x7y2k9@privaterelay.appleid.com');
      expect(relayCopy, kFriendsStepRelayUsernameText);
      expect(relayCopy, contains('can’t find you from their contacts'));
      expect(relayCopy, contains('username'));

      expect(
        friendsStepUsernameCopy('evan@example.com'),
        kFriendsStepUsernameText,
      );
      expect(friendsStepUsernameCopy(null), kFriendsStepUsernameText);
    });
  });
}
