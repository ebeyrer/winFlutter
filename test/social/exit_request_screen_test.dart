import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/features/social/ui/exit_request_screen.dart';

import 'fake_social_repository.dart';

const _me = Profile(
  userId: 'me',
  username: 'evan',
  displayName: 'Evan',
  discoverableByEmail: true,
);
const _sam = Profile(
  userId: 'u3',
  username: 'sam',
  displayName: 'Sam',
  discoverableByEmail: true,
);

void main() {
  late FakeSocialRepository repo;

  setUp(() {
    repo = FakeSocialRepository(me: _me);
    repo.activityList = [
      CrewActivity(
        sessionId: 'sx',
        owner: _sam,
        startedAt: DateTime.now().subtract(const Duration(minutes: 10)),
        plannedEndAt: DateTime.now().add(const Duration(minutes: 22, seconds: 30)),
      ),
    ];
  });

  void addRequest(ExitRequestKind kind, {String? reason}) {
    repo.exitRequests['r1'] = ExitRequest(
      id: 'r1',
      kind: kind,
      status: ExitRequestStatus.pending,
      expiresAt: DateTime.now().add(const Duration(seconds: 60)),
      sessionId: 'sx',
      ownerId: 'u3',
      reason: reason,
    );
  }

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          socialRepositoryProvider.overrideWithValue(repo),
          myProfileProvider.overrideWith((ref) async => _me),
        ],
        child: const MaterialApp(home: ExitRequestScreen(requestId: 'r1')),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows who wants out and the minutes left; Stay answers',
      (tester) async {
    addRequest(ExitRequestKind.talkDown);
    await pump(tester);

    expect(find.text('Sam wants out — 22 min left'), findsOneWidget);
    await tester.tap(find.byKey(const Key('exit_request_stay')));
    await tester.pumpAndSettle();

    expect(repo.calls, ['respondExit:r1:stay']);
    expect(find.byKey(const Key('exit_request_answered')), findsOneWidget);
    expect(find.text('You said Stay 💪. Sam sees it now.'), findsOneWidget);
    // My own row says "You".
    expect(find.text('You'), findsOneWidget);

    // A member may change the answer while the request is open.
    await tester.tap(find.byKey(const Key('exit_request_change')));
    await tester.pumpAndSettle();
    expect(repo.calls.last, 'respondExit:r1:release');
  });

  testWidgets('emergency: Let go excuses the friend', (tester) async {
    addRequest(ExitRequestKind.emergency, reason: 'Kid is sick');
    await pump(tester);

    expect(find.text('Sam asks to be excused'), findsOneWidget);
    expect(find.text('“Kid is sick”'), findsOneWidget);
    await tester.tap(find.byKey(const Key('exit_request_release')));
    await tester.pumpAndSettle();

    expect(repo.calls, ['respondExit:r1:release']);
    expect(repo.exitRequests['r1']!.status, ExitRequestStatus.approved);
    expect(find.text('You let Sam go. Hope all is well.'), findsOneWidget);
  });

  testWidgets('a closed request shows no buttons', (tester) async {
    repo.exitRequests['r1'] = ExitRequest(
      id: 'r1',
      kind: ExitRequestKind.talkDown,
      status: ExitRequestStatus.withdrawn,
      expiresAt: DateTime.now(),
      ownerId: 'u3',
    );
    await pump(tester);

    expect(find.text('Sam decided to stay.'), findsOneWidget);
    expect(find.byKey(const Key('exit_request_stay')), findsNothing);
  });

  testWidgets('an ended request says it ended, not "right now"',
      (tester) async {
    repo.exitRequests['r1'] = ExitRequest(
      id: 'r1',
      kind: ExitRequestKind.talkDown,
      status: ExitRequestStatus.expired,
      expiresAt: DateTime.now().subtract(const Duration(minutes: 1)),
      sessionId: 'sx',
      ownerId: 'u3',
    );
    await pump(tester);

    expect(find.text('Sam wanted out'), findsOneWidget);
    expect(find.text('Nothing to answer now.'), findsOneWidget);
    expect(find.textContaining('right now'), findsNothing);
    expect(find.textContaining('min left'), findsNothing);
  });

  testWidgets('a missing request says so', (tester) async {
    await pump(tester);
    expect(find.text('This request is no longer available.'), findsOneWidget);
  });
}
