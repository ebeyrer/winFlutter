import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/features/social/ui/alert_detail_screen.dart';
import 'package:win_flutter/features/social/ui/alerts_screen.dart';

import 'fake_social_repository.dart';

Profile _profile(String id, String username, {String? name}) => Profile(
      userId: id,
      username: username,
      displayName: name,
      discoverableByEmail: true,
    );

final _evan = _profile('evan-id', 'evan');
final _sam = _profile('sam-id', 'sam', name: 'Sam');

QuitAlert _alert({
  String id = 'a1',
  Profile? owner,
  AlertKind kind = AlertKind.earlyExit,
  int? minutesLeft = 10,
  int minutesIn = 5,
  String? taskTitle = 'Write report',
  DateTime? createdAt,
}) =>
    QuitAlert(
      id: id,
      sessionId: 's-$id',
      owner: owner ?? _evan,
      kind: kind,
      minutesLeft: minutesLeft,
      minutesIn: minutesIn,
      taskTitle: taskTitle,
      createdAt: createdAt ?? DateTime.now(),
    );

/// A fake whose react call always fails.
class _FailingReactRepository extends FakeSocialRepository {
  _FailingReactRepository({super.me, super.alertList});

  @override
  Future<void> react(String alertId, ReactionKey key) async {
    throw Exception('react failed');
  }
}

Future<void> _pump(
  WidgetTester tester,
  FakeSocialRepository repo, {
  String alertId = 'a1',
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [socialRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp(home: AlertDetailScreen(alertId: alertId)),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _tile(ReactionKey key) => find.byKey(ValueKey('reaction-${key.wire}'));

bool _selected(WidgetTester tester, ReactionKey key) =>
    tester.widget<ReactionTile>(_tile(key)).selected;

void main() {
  testWidgets('member_sees_grid_and_reacts', (tester) async {
    final repo = FakeSocialRepository(me: _sam, alertList: [_alert()]);
    await _pump(tester, repo);

    expect(find.byType(ReactionTile), findsNWidgets(8));
    expect(find.byType(Image), findsNWidgets(8));
    expect(_selected(tester, ReactionKey.clown), isFalse);

    await tester.tap(_tile(ReactionKey.clown));
    await tester.pumpAndSettle();

    expect(repo.calls, contains('react:a1:clown'));
    expect(_selected(tester, ReactionKey.clown), isTrue);
  });

  testWidgets('member_current_reaction_is_selected', (tester) async {
    final repo = FakeSocialRepository(
      me: _sam,
      alertList: [_alert()],
      reactionsByAlert: {
        'a1': [
          Reaction(
            alertId: 'a1',
            reactor: _sam,
            key: ReactionKey.skull,
            createdAt: DateTime.now(),
          ),
        ],
      },
    );
    await _pump(tester, repo);

    expect(_selected(tester, ReactionKey.skull), isTrue);
    expect(_selected(tester, ReactionKey.clown), isFalse);
  });

  testWidgets('failed_react_reverts_selection', (tester) async {
    final repo = _FailingReactRepository(me: _sam, alertList: [_alert()]);
    await _pump(tester, repo);

    await tester.tap(_tile(ReactionKey.clown));
    await tester.pumpAndSettle();

    expect(_selected(tester, ReactionKey.clown), isFalse);
    expect(find.byType(SnackBar), findsOneWidget);
  });

  testWidgets('owner_sees_reactions_not_grid', (tester) async {
    final repo = FakeSocialRepository(
      me: _evan,
      alertList: [_alert()],
      reactionsByAlert: {
        'a1': [
          Reaction(
            alertId: 'a1',
            reactor: _sam,
            key: ReactionKey.clown,
            createdAt: DateTime.now(),
          ),
        ],
      },
    );
    await _pump(tester, repo);

    expect(find.text('Sam · Clown'), findsOneWidget);
    expect(find.byType(ReactionTile), findsNothing);
  });

  testWidgets('owner_empty_state', (tester) async {
    final repo = FakeSocialRepository(me: _evan, alertList: [_alert()]);
    await _pump(tester, repo);

    expect(find.text('No reactions yet.'), findsOneWidget);
    expect(find.byType(ReactionTile), findsNothing);
  });

  testWidgets('hidden_task_not_shown', (tester) async {
    final repo = FakeSocialRepository(
      me: _sam,
      alertList: [_alert(taskTitle: null)],
    );
    await _pump(tester, repo);

    expect(find.textContaining('Task:'), findsNothing);
  });

  testWidgets('task_shown_when_present', (tester) async {
    final repo = FakeSocialRepository(me: _sam, alertList: [_alert()]);
    await _pump(tester, repo);

    expect(find.text('Task: Write report'), findsOneWidget);
    expect(find.text('@evan quit focus 10 min early.'), findsOneWidget);
  });

  testWidgets('went_dark_copy', (tester) async {
    final repo = FakeSocialRepository(
      me: _sam,
      alertList: [
        _alert(kind: AlertKind.wentDark, minutesLeft: null, minutesIn: 25),
      ],
    );
    await _pump(tester, repo);

    expect(find.text('@evan never checked in from focus.'), findsOneWidget);
  });

  testWidgets('missing_alert_shows_not_found', (tester) async {
    final repo = FakeSocialRepository(me: _sam);
    await _pump(tester, repo, alertId: 'nope');

    expect(find.text('This alert is no longer available.'), findsOneWidget);
  });

  testWidgets('alerts_screen_splits_mine_and_friends', (tester) async {
    final repo = FakeSocialRepository(
      me: _evan,
      alertList: [
        _alert(id: 'mine'),
        _alert(id: 'theirs', owner: _sam, minutesLeft: 3),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [socialRepositoryProvider.overrideWithValue(repo)],
        child: const MaterialApp(home: AlertsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('@evan quit focus 10 min early.'), findsOneWidget);
    expect(find.text('Sam quit focus 3 min early.'), findsNothing);

    await tester.tap(find.text('Friends'));
    await tester.pumpAndSettle();

    expect(find.text('Sam quit focus 3 min early.'), findsOneWidget);
  });

  testWidgets('alerts_screen_empty_state', (tester) async {
    final repo = FakeSocialRepository(me: _evan);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [socialRepositoryProvider.overrideWithValue(repo)],
        child: const MaterialApp(home: AlertsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No alerts yet.'), findsOneWidget);
  });

  testWidgets('member_reports_a_photo_from_the_alert', (tester) async {
    final repo = FakeSocialRepository(me: _sam, alertList: [_alert()]);
    await _pump(tester, repo);

    await tester.tap(find.byTooltip('Report or block'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Report'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Inappropriate photo'));
    await tester.pumpAndSettle();

    // The report names the alert (guideline 1.2). This alert has no photo.
    expect(repo.calls, contains('report:evan-id:Inappropriate photo:a1:'));
  });

  testWidgets('owner_has_no_report_action', (tester) async {
    final repo = FakeSocialRepository(me: _evan, alertList: [_alert()]);
    await _pump(tester, repo);

    expect(find.byTooltip('Report or block'), findsNothing);
  });
}
