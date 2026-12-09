import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:win_flutter/assistant/assistant_ai_consent.dart';

Future<AssistantAiConsentController> _controller(
  Map<String, Object> values,
) async {
  SharedPreferences.setMockInitialValues(values);
  return AssistantAiConsentController(await SharedPreferences.getInstance());
}

void main() {
  test('asks_one_time_and_saves_allow', () async {
    final c = await _controller({});
    var asked = 0;
    final first = await resolveAssistantAiConsent(
      controller: c,
      ask: () async {
        asked++;
        return true;
      },
    );
    final second = await resolveAssistantAiConsent(
      controller: c,
      ask: () async {
        asked++;
        return false;
      },
    );

    expect(first, isTrue);
    expect(second, isTrue);
    expect(asked, 1);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(AssistantAiConsentController.prefsKey), isTrue);
  });

  test('saves_not_now', () async {
    final c = await _controller({});
    final result = await resolveAssistantAiConsent(
      controller: c,
      ask: () async => false,
    );

    expect(result, isFalse);
    expect(c.choice, isFalse);
  });

  test('dismissed_notice_saves_nothing', () async {
    final c = await _controller({});
    final result = await resolveAssistantAiConsent(
      controller: c,
      ask: () async => null,
    );

    expect(result, isNull);
    expect(c.choice, isNull);
  });

  test('saved_choice_skips_the_notice', () async {
    final c = await _controller({AssistantAiConsentController.prefsKey: false});
    final result = await resolveAssistantAiConsent(
      controller: c,
      ask: () => fail('The notice must not show.'),
    );

    expect(result, isFalse);
  });
}
