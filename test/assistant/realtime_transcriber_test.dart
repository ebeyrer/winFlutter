import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/assistant/realtime_transcriber.dart';

void main() {
  const prefix = 'conversation.item.input_audio_transcription';
  for (final boundary in ['speech_stopped', 'committed']) {
    test('$boundary waits for matching final words', () {
      final turn = TranscriptionTurn();
      void send(String type, {String id = 'a', String text = ''}) =>
          turn.accept(
            {'type': type, 'item_id': id, 'delta': text, 'transcript': text},
          );
      send('input_audio_buffer.speech_started');
      send('$prefix.delta', text: 'Add');
      send('input_audio_buffer.$boundary');
      expect(turn.ended, isTrue);
      send('$prefix.delta', text: ' tea');
      expect(turn.text, 'Add tea');
      send('$prefix.completed', id: 'b', text: 'unrelated');
      expect(turn.complete, isFalse);
      send('$prefix.completed', text: 'Add tea tomorrow');
      send('$prefix.completed', text: 'duplicate');
      expect(turn.complete, isTrue);
      expect(turn.text, 'Add tea tomorrow');
    });
  }

  test('ignores session events and fails without accepting partials', () {
    final turn = TranscriptionTurn();
    turn.accept({'type': 'session.created'});
    expect(turn.ended, isFalse);
    for (final type in ['error', '$prefix.failed']) {
      expect(() => turn.accept({'type': type}), throwsFormatException);
    }
    expect(turn.complete, isFalse);
  });

  test('only signed-in native mobile sessions attempt streaming', () {
    for (final platform in TargetPlatform.values) {
      bool supported({bool web = false, bool auth = true}) =>
          canStreamVoice(web: web, platform: platform, authenticated: auth);
      expect(supported(web: true), isFalse);
      expect(supported(auth: false), isFalse);
      expect(
        supported(),
        [TargetPlatform.android, TargetPlatform.iOS].contains(platform),
      );
    }
  });

  test('meter reads signed little endian PCM and clamps peaks', () {
    expect(pcmLevel(Uint8List(12)), 0);
    expect(pcmLevel(Uint8List.fromList([0, 248, 0, 8])), 0.5);
    expect(pcmLevel(Uint8List.fromList([0, 128])), 1);
  });
}
