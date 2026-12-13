import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:win_flutter/app/env.dart';
import 'package:win_flutter/app/theme.dart' show sharedPreferencesProvider;
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/data/social/social_repository.dart';
import 'package:win_flutter/features/social/contacts_reader.dart';
import 'package:win_flutter/features/social/ui/friends_screen.dart';
import 'package:win_flutter/features/social/ui/user_profile_sheet.dart';
import 'package:win_flutter/platform/push/push_notification_service.dart';

import 'fake_push_service.dart';
import 'fake_social_repository.dart';

Profile _profile(String id, String username, {String? name}) => Profile(
      userId: id,
      username: username,
      displayName: name,
      discoverableByEmail: true,
    );

final _ana = _profile('ana-id', 'ana', name: 'Ana Incoming');
final _bo = _profile('bo-id', 'bo_x', name: 'Bo Outgoing');
final _cy = _profile('cy-id', 'cy_y', name: 'Cy Friend');

List<FriendEdge> _edges() => [
      FriendEdge(
        id: 'f-in',
        other: _ana,
        status: FriendStatus.pending,
        incoming: true,
      ),
      FriendEdge(
        id: 'f-out',
        other: _bo,
        status: FriendStatus.pending,
        incoming: false,
      ),
      FriendEdge(
        id: 'f-ok',
        other: _cy,
        status: FriendStatus.accepted,
        incoming: false,
      ),
    ];

/// A fake whose block, request and respond calls wait for [gate].
class _SlowRepository extends FakeSocialRepository {
  _SlowRepository({super.edges});

  final Completer<void> gate = Completer<void>();

  @override
  Future<void> block(String userId) async {
    await gate.future;
    await super.block(userId);
  }

  @override
  Future<void> respond(String friendshipId, {required bool accept}) async {
    await gate.future;
    await super.respond(friendshipId, accept: accept);
  }
}

/// A fake whose respond call always fails.
class _FailingRespondRepository extends FakeSocialRepository {
  _FailingRespondRepository({super.edges});

  @override
  Future<void> respond(String friendshipId, {required bool accept}) async {
    throw Exception('respond failed');
  }
}

/// A contacts reader that returns a fixed list. Null means denied.
class _FakeContactsReader implements ContactsReader {
  _FakeContactsReader(this.emails);

  final List<String>? emails;
  int reads = 0;

  @override
  Future<List<String>?> readEmails() async {
    reads++;
    return emails;
  }
}

/// A fake whose contacts match call throws [error].
class _FailingMatchRepository extends FakeSocialRepository {
  _FailingMatchRepository(this.error);

  final Object error;

  @override
  Future<List<Profile>> matchContacts(List<String> normalizedEmails) async {
    throw error;
  }
}

Future<void> _pump(
  WidgetTester tester,
  SocialRepository repo, {
  String? addUsername,
  List<String>? shared,
  ContactsReader? contacts,
  FakePushNotificationService? push,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        socialRepositoryProvider.overrideWithValue(repo),
        if (push != null)
          pushNotificationServiceProvider.overrideWithValue(push),
        shareTextProvider.overrideWithValue((text) async {
          shared?.add(text);
        }),
        if (contacts != null)
          contactsReaderProvider.overrideWithValue(contacts),
      ],
      child: MaterialApp(home: FriendsScreen(addUsername: addUsername)),
    ),
  );
  await tester.pumpAndSettle();
}

/// Pumps the screen as the only route of a GoRouter, as after
/// `context.go('/social/friends')` at the end of the onboarding.
Future<void> _pumpAsRoot(WidgetTester tester, {bool pushed = false}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final router = GoRouter(
    initialLocation: pushed ? '/today' : '/social/friends',
    routes: [
      GoRoute(
        path: '/today',
        builder: (_, __) => const Scaffold(body: Text('today page')),
      ),
      GoRoute(
        path: '/social/friends',
        builder: (_, __) => const FriendsScreen(),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        socialRepositoryProvider.overrideWithValue(FakeSocialRepository()),
      ],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  if (pushed) {
    unawaited(router.push('/social/friends'));
    await tester.pumpAndSettle();
  }
}

void main() {
  testWidgets('done_button_leaves_a_root_friends_screen', (tester) async {
    await _pumpAsRoot(tester);

    final done = find.widgetWithText(TextButton, 'Done');
    expect(done, findsOneWidget);
    await tester.tap(done);
    await tester.pumpAndSettle();

    expect(find.text('today page'), findsOneWidget);
  });

  testWidgets('no_done_button_when_the_screen_can_go_back', (tester) async {
    await _pumpAsRoot(tester, pushed: true);

    expect(find.widgetWithText(TextButton, 'Done'), findsNothing);
    expect(find.byType(BackButton), findsOneWidget);
  });
  testWidgets('shows_sections', (tester) async {
    await _pump(tester, FakeSocialRepository(edges: _edges()));

    expect(find.text('Requests'), findsOneWidget);
    expect(find.text('Sent'), findsOneWidget);
    expect(find.text('Friends'), findsNWidgets(2)); // App bar and header.
    expect(find.text('Ana Incoming'), findsOneWidget);
    expect(find.text('Bo Outgoing'), findsOneWidget);
    expect(find.text('Cy Friend'), findsOneWidget);
  });

  testWidgets('shows_empty_state_when_there_is_nothing', (tester) async {
    await _pump(tester, FakeSocialRepository());

    expect(find.textContaining('No friends yet'), findsOneWidget);
    expect(find.text('Requests'), findsNothing);
    expect(find.text('Share invite link'), findsOneWidget);
  });

  testWidgets('accept_calls_respond', (tester) async {
    final repo = FakeSocialRepository(edges: _edges());
    await _pump(tester, repo);

    await tester.tap(find.widgetWithText(FilledButton, 'Accept'));
    await tester.pumpAndSettle();

    expect(repo.calls, contains('respond:f-in:true'));
    expect(find.text('Request accepted.'), findsOneWidget);
  });

  testWidgets('accept_shows_primer_then_asks_for_push_permission_once',
      (tester) async {
    final push = FakePushNotificationService();
    await _pump(tester, FakeSocialRepository(edges: _edges()), push: push);

    await tester.tap(find.widgetWithText(FilledButton, 'Accept'));
    await tester.pumpAndSettle();

    // R2: the primer comes first; iOS asks only after the primary button.
    expect(find.text('Let your crew reach you'), findsOneWidget);
    expect(push.permissionRequests, 0);
    await tester.tap(find.byKey(const Key('notification_primer_enable')));
    await tester.pumpAndSettle();

    expect(push.permissionRequests, 1);
  });

  testWidgets('accept_with_push_allowed_shows_no_primer', (tester) async {
    final push =
        FakePushNotificationService(status: NotificationAuthStatus.authorized);
    await _pump(tester, FakeSocialRepository(edges: _edges()), push: push);

    await tester.tap(find.widgetWithText(FilledButton, 'Accept'));
    await tester.pumpAndSettle();

    expect(find.text('Let your crew reach you'), findsNothing);
    expect(push.permissionRequests, 0);
  });

  testWidgets('decline_does_not_ask_for_push_permission', (tester) async {
    final push = FakePushNotificationService();
    await _pump(tester, FakeSocialRepository(edges: _edges()), push: push);

    await tester.tap(find.widgetWithText(TextButton, 'Decline'));
    await tester.pumpAndSettle();

    expect(push.permissionRequests, 0);
  });

  testWidgets('accept_from_sheet_asks_for_push_permission_once',
      (tester) async {
    final push = FakePushNotificationService();
    await _pump(tester, FakeSocialRepository(edges: _edges()), push: push);

    await tester.tap(find.text('Ana Incoming'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(UserProfileSheet),
        matching: find.widgetWithText(FilledButton, 'Accept'),
      ),
    );
    await tester.pumpAndSettle();
    // The sheet closed; the primer opened on the root navigator.
    expect(find.byType(UserProfileSheet), findsNothing);
    await tester.tap(find.byKey(const Key('notification_primer_enable')));
    await tester.pumpAndSettle();

    expect(push.permissionRequests, 1);
  });

  testWidgets('failed_accept_does_not_ask_for_push_permission', (tester) async {
    final push = FakePushNotificationService();
    final repo = _FailingRespondRepository(edges: _edges());
    await _pump(tester, repo, push: push);

    await tester.tap(find.widgetWithText(FilledButton, 'Accept'));
    await tester.pumpAndSettle();

    expect(push.permissionRequests, 0);
  });

  testWidgets('cancel_sent_request_calls_remove', (tester) async {
    final repo = FakeSocialRepository(edges: _edges());
    await _pump(tester, repo);

    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();

    expect(repo.calls, contains('remove:bo-id'));
    expect(find.text('Bo Outgoing'), findsNothing);
  });

  testWidgets('search_debounces_and_lists', (tester) async {
    final repo = FakeSocialRepository(
      users: {'sam': _profile('sam-id', 'sam', name: 'Sam Found')},
    );
    await _pump(tester, repo);

    await tester.enterText(find.byKey(const Key('friend_search_field')), 's');
    await tester.pump(const Duration(milliseconds: 400));
    expect(repo.calls.where((c) => c.startsWith('search:')), isEmpty);

    await tester.enterText(find.byKey(const Key('friend_search_field')), 'sa');
    await tester.pump(const Duration(milliseconds: 299));
    expect(repo.calls.where((c) => c.startsWith('search:')), isEmpty);

    await tester.pump(const Duration(milliseconds: 1));
    await tester.pumpAndSettle();

    expect(repo.calls.where((c) => c == 'search:sa'), hasLength(1));
    expect(find.text('Sam Found'), findsOneWidget);
  });

  testWidgets('block_from_sheet_removes_friend', (tester) async {
    final repo = FakeSocialRepository(edges: _edges());
    await _pump(tester, repo);

    await tester.tap(find.text('Cy Friend'));
    await tester.pumpAndSettle();
    expect(find.text('Remove friend'), findsOneWidget);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Block'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Block'));
    await tester.pumpAndSettle();

    expect(repo.calls, contains('block:cy-id'));
    expect(find.text('Cy Friend'), findsNothing);
  });

  testWidgets('report_from_sheet', (tester) async {
    final repo = FakeSocialRepository(edges: _edges());
    await _pump(tester, repo);

    await tester.tap(find.text('Cy Friend'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Report'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Offensive name'));
    await tester.pumpAndSettle();

    expect(repo.calls, contains('report:cy-id:Offensive name'));
  });

  testWidgets('sheet_shows_requested_as_disabled_for_outgoing', (tester) async {
    await _pump(tester, FakeSocialRepository(edges: _edges()));

    await tester.tap(find.text('Bo Outgoing'));
    await tester.pumpAndSettle();

    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Requested'),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('add_username_opens_the_profile_sheet', (tester) async {
    final repo = FakeSocialRepository(
      users: {'sam': _profile('sam-id', 'sam', name: 'Sam Invited')},
    );
    await _pump(tester, repo, addUsername: 'sam');

    expect(repo.calls, contains('profile:sam'));
    expect(find.text('Sam Invited'), findsOneWidget);
    expect(find.text('Add friend'), findsOneWidget);

    await tester.tap(find.text('Add friend'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('request:sam-id'));
  });

  testWidgets('add_username_unknown_shows_snackbar', (tester) async {
    await _pump(tester, FakeSocialRepository(), addUsername: 'ghost');

    expect(find.text('Could not find @ghost'), findsOneWidget);
    expect(find.text('Add friend'), findsNothing);
  });

  testWidgets('share_invite_link_shares_text_with_link', (tester) async {
    final shared = <String>[];
    final repo = FakeSocialRepository(me: _profile('me', 'evan'));
    await _pump(tester, repo, shared: shared);

    await tester.tap(find.text('Share invite link'));
    await tester.pumpAndSettle();

    expect(shared, [
      'Hold me accountable on Win the Year. '
          'Get the beta: https://testflight.apple.com/join/Y57zJb4q '
          'Then add me: ${inviteLinkFor('evan')} (@evan)',
    ]);
    // F3: the text has the /add/<username> link.
    expect(shared.single, contains('/evan'));
  });

  testWidgets('sheet_closed_before_action_ends_keeps_the_screen',
      (tester) async {
    final repo = _SlowRepository(edges: _edges());
    await _pump(tester, repo);

    await tester.tap(find.text('Cy Friend'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Block'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Block'));
    await tester.pump();

    // The user swipes the sheet away before the call ends.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('Remove friend'), findsNothing);

    repo.gate.complete();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(repo.calls, contains('block:cy-id'));
    expect(find.text('Requests'), findsOneWidget);
    expect(find.text('Cy Friend'), findsNothing);
  });

  testWidgets('screen_closed_before_action_ends_does_not_throw',
      (tester) async {
    final repo = _SlowRepository(edges: _edges());
    await _pump(tester, repo);

    await tester.tap(find.widgetWithText(FilledButton, 'Accept'));
    await tester.pump();

    await tester.pumpWidget(const SizedBox());
    repo.gate.complete();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(repo.calls, contains('respond:f-in:true'));
  });

  test('normalize_emails_trims_lowercases_and_dedupes', () {
    expect(
      normalizeEmails([' A@B.com', 'a@b.com', '', 'nope']),
      ['a@b.com'],
    );
  });

  group('contacts', () {
    final sam = _profile('sam-id', 'sam', name: 'Sam Match');

    // The contacts button shows only on iOS.
    void iosWidgets(String name, WidgetTesterCallback body) => testWidgets(
          name,
          body,
          variant: TargetPlatformVariant.only(TargetPlatform.iOS),
        );

    testWidgets(
      'contacts_button_is_hidden_off_ios',
      (tester) async {
        await _pump(
          tester,
          FakeSocialRepository(),
          contacts: _FakeContactsReader(['a@x.com']),
        );
        expect(find.text('Find friends from contacts'), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );

    Future<void> tapFind(WidgetTester tester) async {
      await tester.ensureVisible(find.text('Find friends from contacts'));
      await tester.tap(find.text('Find friends from contacts'));
      await tester.pumpAndSettle();
    }

    iosWidgets('contacts_match_lists_results', (tester) async {
      final repo = FakeSocialRepository(matchResults: [sam]);
      final reader = _FakeContactsReader(['a@x.com', 'b@x.com']);
      await _pump(tester, repo, contacts: reader);
      expect(reader.reads, 0); // No permission request before the tap.

      await tapFind(tester);

      expect(repo.calls, contains('match:2'));
      expect(find.text('Sam Match'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Add'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await tester.pumpAndSettle();

      expect(repo.calls, contains('request:sam-id'));
      expect(find.text('Requested'), findsOneWidget);
      expect(find.text('Add'), findsNothing);
    });

    iosWidgets('contacts_permission_denied_shows_settings_hint',
        (tester) async {
      final repo = FakeSocialRepository(matchResults: [sam]);
      await _pump(tester, repo, contacts: _FakeContactsReader(null));

      await tapFind(tester);

      expect(
        find.text('Allow Contacts access in Settings to find friends.'),
        findsOneWidget,
      );
      expect(repo.calls.where((c) => c.startsWith('match:')), isEmpty);
    });

    iosWidgets('contacts_with_no_emails_skips_the_server', (tester) async {
      final repo = FakeSocialRepository(matchResults: [sam]);
      await _pump(tester, repo, contacts: _FakeContactsReader(['', 'nope']));

      await tapFind(tester);

      expect(find.text('No contacts use Win the Year yet.'), findsOneWidget);
      expect(repo.calls.where((c) => c.startsWith('match:')), isEmpty);
    });

    iosWidgets('contacts_zero_matches_shows_message', (tester) async {
      final repo = FakeSocialRepository();
      await _pump(tester, repo, contacts: _FakeContactsReader(['a@x.com']));

      await tapFind(tester);

      expect(repo.calls, contains('match:1'));
      expect(find.text('No contacts use Win the Year yet.'), findsOneWidget);
    });

    iosWidgets('contacts_hides_friends_pending_and_me', (tester) async {
      final me = _profile('me-id', 'me_x', name: 'Me Myself');
      final repo = FakeSocialRepository(
        me: me,
        edges: _edges(),
        matchResults: [_ana, _bo, _cy, me, sam],
      );
      await _pump(tester, repo, contacts: _FakeContactsReader(['a@x.com']));

      await tapFind(tester);

      expect(find.text('Sam Match'), findsOneWidget);
      expect(find.text('Me Myself'), findsNothing);
      // Each of these shows once, in its normal section only.
      expect(find.text('Ana Incoming'), findsOneWidget);
      expect(find.text('Bo Outgoing'), findsOneWidget);
      expect(find.text('Cy Friend'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Add'), findsOneWidget);
    });

    iosWidgets('contacts_rate_limit_shows_try_later', (tester) async {
      final repo = _FailingMatchRepository(
        const PostgrestException(message: 'rate', code: 'PT429'),
      );
      await _pump(tester, repo, contacts: _FakeContactsReader(['a@x.com']));

      await tapFind(tester);

      expect(find.text('Too many tries. Try again later.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    iosWidgets('contacts_other_error_shows_generic_message', (tester) async {
      final repo = _FailingMatchRepository(StateError('boom'));
      await _pump(tester, repo, contacts: _FakeContactsReader(['a@x.com']));

      await tapFind(tester);

      expect(find.text('Something went wrong. Try again.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    iosWidgets('contacts_sends_at_most_2000_emails', (tester) async {
      final repo = FakeSocialRepository();
      final emails = [for (var i = 0; i < 2500; i++) 'u$i@x.com'];
      await _pump(tester, repo, contacts: _FakeContactsReader(emails));

      await tapFind(tester);

      expect(repo.calls, contains('match:2000'));
    });
  });

  test('invite_link_format', () {
    final base = Env.fromSources().inviteBaseUrl;
    expect(inviteLinkFor('evan').toString(), '${base}evan');
    expect(base, 'https://example.invalid/add/');
  });
}
