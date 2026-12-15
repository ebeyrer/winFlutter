import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app/theme.dart';

/// The choice of the user about the AI assistant.
///
/// The assistant sends the text of a command to our server, and the server
/// sends it to OpenAI (`supabase/functions/assistant`). App Review guideline
/// 5.1.2(i) needs a notice and a consent before the app shares personal data
/// with a third-party AI.
///
/// The value is null until the user decides. Sign-out removes the key, so
/// each account decides one time.
final assistantAiConsentProvider =
    StateNotifierProvider<AssistantAiConsentController, bool?>((ref) {
  return AssistantAiConsentController(ref.watch(sharedPreferencesProvider));
});

final voiceConsentProvider =
    StateNotifierProvider<AssistantAiConsentController, bool?>((ref) {
  return AssistantAiConsentController(
    ref.watch(sharedPreferencesProvider),
    key: 'assistant_voice_consent_v1',
  );
});

class AssistantAiConsentController extends StateNotifier<bool?> {
  AssistantAiConsentController(this._prefs, {this.key = prefsKey})
      : super(_prefs.getBool(key));

  final String key;

  static const prefsKey = 'assistant_ai_consent_v1';

  final SharedPreferences _prefs;

  /// The saved choice, or null if the user did not decide.
  bool? get choice => state;

  Future<void> set(bool allowed) async {
    state = allowed;
    await _prefs.setBool(key, allowed);
  }
}

/// Gets the consent for one assistant command.
///
/// Returns true if the command can go to the AI, and false if the app must
/// use only the parser on the device. Returns null if the user closed the
/// notice without a choice. Then the app does not run the command.
///
/// [ask] shows the notice. It is called only when the user did not decide
/// before.
Future<bool?> resolveAssistantAiConsent({
  required AssistantAiConsentController controller,
  required Future<bool?> Function() ask,
}) async {
  final saved = controller.choice;
  if (saved != null) return saved;
  final answer = await ask();
  if (answer == null) return null;
  await controller.set(answer);
  return answer;
}

/// The one-time notice before the first assistant command.
Future<bool?> showAssistantAiConsentDialog(BuildContext context) {
  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Use AI for commands?'),
      content: const Text(
        'To understand a command, Win the Year sends its text and the '
        'selected date to OpenAI. OpenAI does not get your name or your '
        'email.\n\n'
        'If you say no, the app reads simple commands on your phone only. '
        'You can change this in Settings.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Not now'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Allow'),
        ),
      ],
    ),
  );
}

Future<bool?> showVoiceConsentDialog(BuildContext context) {
  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Use OpenAI for voice input?'),
      content: const Text(
        'While the mic is on, Win the Year can send audio to OpenAI to '
        'transcribe your command and detect when you finish speaking. '
        'You can change this in Settings.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Use device speech'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Allow'),
        ),
      ],
    ),
  );
}
