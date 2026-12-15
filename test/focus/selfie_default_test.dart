// R3: the clown cam (photo check) is on by default with a crew.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/app/theme.dart' show sharedPreferencesProvider;
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/domain/focus/focus_session.dart';
import 'package:win_flutter/features/focus/dumb_phone_session_gate_controller.dart';
import 'package:win_flutter/features/focus/focus_session_controller.dart';
import 'package:win_flutter/features/social/crew_preferences.dart';

import '../social/fake_social_repository.dart';

const _key = 'settings_dumb_phone_require_selfie_to_end_early_v1';

class _NoSession extends ActiveFocusSessionController {
  @override
  Future<FocusSession?> build() async => null;
}

void main() {
  test('effective_value_rules', () {
    expect(effectiveRequireSelfie(explicit: null, hasCrew: true), isTrue);
    expect(effectiveRequireSelfie(explicit: null, hasCrew: false), isFalse);
    expect(effectiveRequireSelfie(explicit: false, hasCrew: true), isFalse);
    expect(effectiveRequireSelfie(explicit: true, hasCrew: false), isTrue);
  });

  Future<ProviderContainer> container({
    Map<String, Object> prefs = const {},
    bool withRepo = true,
  }) async {
    SharedPreferences.setMockInitialValues(prefs);
    final p = await SharedPreferences.getInstance();
    final c = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(p),
        socialUserIdProvider.overrideWithValue('me'),
        socialRepositoryProvider
            .overrideWithValue(withRepo ? FakeSocialRepository() : null),
        activeFocusSessionProvider.overrideWith(_NoSession.new),
      ],
    );
    addTearDown(c.dispose);
    // Keep the gate alive, as the focus screen does.
    c.listen(dumbPhoneSessionGateControllerProvider, (_, __) {});
    return c;
  }

  Future<DumbPhoneSessionGateState> gate(ProviderContainer c) =>
      c.read(dumbPhoneSessionGateControllerProvider.future);

  test('solo_default_is_off', () async {
    final c = await container();
    final s = await gate(c);
    expect(s.hasCrew, isFalse);
    expect(s.requireSelfieExplicit, isNull);
    expect(s.requireSelfieToEndEarly, isFalse);
  });

  test('saved_crew_turns_it_on', () async {
    final c = await container(prefs: {
      'social.lastCrew.me': ['u2'],
    },);
    final s = await gate(c);
    expect(s.hasCrew, isTrue);
    expect(s.requireSelfieToEndEarly, isTrue);
  });

  test('picked_crew_turns_it_on_and_solo_turns_it_off', () async {
    final c = await container();
    expect((await gate(c)).requireSelfieToEndEarly, isFalse);

    c.read(pendingCrewChoiceProvider.notifier).state =
        const CrewChoice(memberIds: ['u2'], hideTaskName: false);
    expect((await gate(c)).requireSelfieToEndEarly, isTrue);

    c.read(pendingCrewChoiceProvider.notifier).state = CrewChoice.none;
    expect((await gate(c)).requireSelfieToEndEarly, isFalse);
  });

  test('explicit_off_wins_over_a_crew', () async {
    final c = await container(prefs: {
      _key: false,
      'social.lastCrew.me': ['u2'],
    },);
    final s = await gate(c);
    expect(s.requireSelfieExplicit, isFalse);
    expect(s.requireSelfieToEndEarly, isFalse);
  });

  test('explicit_on_wins_when_solo', () async {
    final c = await container(prefs: {_key: true});
    expect((await gate(c)).requireSelfieToEndEarly, isTrue);
  });

  test('demo_mode_is_always_solo', () async {
    final c = await container(
      withRepo: false,
      prefs: {
        'social.lastCrew.me': ['u2'],
      },
    );
    expect((await gate(c)).requireSelfieToEndEarly, isFalse);
  });

  testWidgets('toggle_saves_an_explicit_choice', (tester) async {
    final c = await container(prefs: {
      'social.lastCrew.me': ['u2'],
    },);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                final s = ref.watch(dumbPhoneSessionGateControllerProvider);
                return TextButton(
                  onPressed: () => ref
                      .read(dumbPhoneSessionGateControllerProvider.notifier)
                      .setRequireSelfieToEndEarly(context, false),
                  child: Text('on=${s.valueOrNull?.requireSelfieToEndEarly}'),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('on=true'), findsOneWidget);

    await tester.tap(find.text('on=true'));
    await tester.pumpAndSettle();
    expect(find.text('on=false'), findsOneWidget);
    final prefs = c.read(sharedPreferencesProvider);
    expect(prefs.getBool(_key), isFalse);
  });
}
