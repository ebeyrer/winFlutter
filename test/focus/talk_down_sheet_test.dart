import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/data/social/social_models.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:win_flutter/features/focus/ui/crew_exit_widgets.dart';
import 'package:win_flutter/features/focus/ui/talk_down_sheet.dart';

import '../social/fake_social_repository.dart';

const _alex = Profile(
  userId: 'u2',
  username: 'alex',
  displayName: 'Alex',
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

  setUp(() => repo = FakeSocialRepository());

  /// Opens the sheet with [TalkDownSheet.show]. Returns a holder for the
  /// result.
  Future<List<TalkDownOutcome>> open(
    WidgetTester tester, {
    List<Profile> crew = const [_alex, _sam],
  }) async {
    final results = <TalkDownOutcome>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () async {
                  results.add(
                    await TalkDownSheet.show(
                      context,
                      repository: repo,
                      sessionId: 's1',
                      crew: crew,
                      plannedEndAt:
                          DateTime.now().add(const Duration(minutes: 18)),
                    ),
                  );
                },
                child: const Text('end'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('end'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    return results;
  }

  String requestId() => repo.exitRequests.keys.single;

  bool endEnabled(WidgetTester tester) => tester
      .widget<OutlinedButton>(find.byKey(const Key('talk_down_end')))
      .enabled;

  testWidgets('sends a talk-down request and lists the crew as waiting',
      (tester) async {
    await open(tester);

    expect(repo.calls, ['requestExit:s1:talk_down']);
    expect(
      find.text('Your crew has 60 seconds\nto talk you down'),
      findsOneWidget,
    );
    expect(find.text('Alex'), findsOneWidget);
    expect(find.text('Sam'), findsOneWidget);
    expect(find.text('waiting…'), findsNWidgets(2));
    expect(endEnabled(tester), isFalse);

    await tester.tap(find.byKey(const Key('talk_down_stay')));
    await tester.pumpAndSettle();
  });

  testWidgets('a Stay answer shows up live and prominently', (tester) async {
    await open(tester);
    repo.addExitResponse(requestId(), _alex, ExitResponseKind.stay);

    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 100));

    final banner = find.byKey(const Key('talk_down_stay_banner'));
    expect(banner, findsOneWidget);
    final text = tester.widget<Text>(
      find.descendant(of: banner, matching: find.byType(Text)),
    );
    expect(text.data, startsWith("Alex: Stay 💪 — you've got "));
    expect(text.data, endsWith(' min left'));
    // The list row shows the answer too.
    expect(find.text('Stay 💪'), findsOneWidget);
    expect(find.text('waiting…'), findsOneWidget);
    expect(endEnabled(tester), isFalse);

    await tester.tap(find.byKey(const Key('talk_down_stay')));
    await tester.pumpAndSettle();
  });

  testWidgets('End anyway works only after the 60 s window', (tester) async {
    final results = await open(tester);
    await tester.pump(const Duration(seconds: 30));
    expect(endEnabled(tester), isFalse);
    expect(find.text('End anyway in 30s'), findsOneWidget);

    await tester.pump(const Duration(seconds: 31));
    expect(endEnabled(tester), isTrue);
    expect(find.text('End anyway'), findsOneWidget);

    await tester.tap(find.byKey(const Key('talk_down_end')));
    await tester.pumpAndSettle();
    expect(results, [TalkDownOutcome.endAnyway]);
    expect(repo.calls.where((c) => c.startsWith('withdrawExit')), isEmpty);
  });

  testWidgets('End anyway works at once when every crew member answered',
      (tester) async {
    await open(tester);
    repo.addExitResponse(requestId(), _alex, ExitResponseKind.release);
    repo.addExitResponse(requestId(), _sam, ExitResponseKind.release);

    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 100));

    expect(endEnabled(tester), isTrue);
    expect(find.text('Everyone answered.'), findsOneWidget);

    await tester.tap(find.byKey(const Key('talk_down_stay')));
    await tester.pumpAndSettle();
  });

  testWidgets("I'll stay withdraws the request and keeps the session",
      (tester) async {
    final results = await open(tester);

    await tester.tap(find.byKey(const Key('talk_down_stay')));
    await tester.pumpAndSettle();

    expect(results, [TalkDownOutcome.stay]);
    expect(repo.calls.last, 'withdrawExit:${requestId()}');
    expect(
      repo.exitRequests[requestId()]!.status,
      ExitRequestStatus.withdrawn,
    );
  });

  testWidgets('offline: no sheet, the old end flow runs', (tester) async {
    repo.offline = true;
    final results = await open(tester);
    await tester.pumpAndSettle();

    expect(results, [TalkDownOutcome.fallback]);
    expect(find.byType(TalkDownSheet), findsNothing);
  });

  testWidgets('the emergency link returns emergency', (tester) async {
    final results = await open(tester);

    await tester.tap(find.byKey(const Key('talk_down_emergency')));
    await tester.pumpAndSettle();

    expect(results, [TalkDownOutcome.emergency]);
  });

  testWidgets('the window is capped at 60 s', (tester) async {
    final req = await repo.requestExit('s1', ExitRequestKind.talkDown);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TalkDownSheet(
            repository: repo,
            request: req,
            crew: const [_alex],
            plannedEndAt: DateTime.now().add(const Duration(minutes: 5)),
            window: const Duration(minutes: 5),
          ),
        ),
      ),
    );
    expect(
      find.text('Your crew has 60 seconds\nto talk you down'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 61));
    expect(endEnabled(tester), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  test('server error codes map to friendly copy', () {
    PostgrestException err(String m, String c) =>
        PostgrestException(message: m, code: c);
    expect(
      crewExitErrorMessage(err('emergency_limit', 'P0001')),
      emergencyLimitText,
    );
    expect(
      crewExitErrorMessage(err('pause_limit', 'P0001')),
      'No call pauses left in this session.',
    );
    expect(
      crewExitErrorMessage(err('request_closed', '22023')),
      'This request is already over.',
    );
    expect(
      crewExitErrorMessage(err('rate_limited', 'PT429')),
      'You just asked your crew. Try again in 2 minutes.',
    );
    expect(
      crewExitErrorMessage(err('session_not_running', '22023')),
      'This focus session is already over.',
    );
    expect(
      crewExitErrorMessage(err('not_allowed', '42501')),
      'That is not allowed.',
    );
    expect(
      crewExitErrorMessage(StateError('boom')),
      'Something went wrong. Try again.',
    );
  });
}
