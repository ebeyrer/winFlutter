import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:record/record.dart';
import 'package:web_socket_channel/io.dart';

bool canStreamVoice({
  required bool web,
  required TargetPlatform platform,
  required bool authenticated,
}) =>
    authenticated &&
    !web &&
    (platform == TargetPlatform.iOS || platform == TargetPlatform.android);

double pcmLevel(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  double energy = 0;
  final samples = bytes.length ~/ 2;
  for (var i = 0; i < samples; i++) {
    final amplitude = data.getInt16(i * 2, Endian.little) / 32768;
    energy += amplitude * amplitude;
  }
  return samples == 0 ? 0 : (sqrt(energy / samples) * 8).clamp(0.0, 1.0);
}

/// One utterance. A VAD boundary stops capture but recognition can lag behind.
class TranscriptionTurn {
  String? _item;
  String text = '';
  bool ended = false;
  bool complete = false;

  void accept(Map<String, dynamic> event) {
    if (complete) return;
    final type = event['type'];
    if (type == 'error' ||
        type == 'conversation.item.input_audio_transcription.failed') {
      throw const FormatException('Transcription failed');
    }
    final id = event['item_id'];
    if (id is! String || (_item != null && id != _item)) return;
    switch (type) {
      case 'input_audio_buffer.speech_started':
        _item = id;
      case 'input_audio_buffer.committed':
      case 'input_audio_buffer.speech_stopped':
        _item = id;
        ended = true;
      case 'conversation.item.input_audio_transcription.delta':
        _item = id;
        text += event['delta'] as String;
      case 'conversation.item.input_audio_transcription.completed':
        text = (event['transcript'] as String).trim();
        ended = complete = true;
    }
  }
}

/// Single-use. A null result requests device recognition, never a partial run.
class RealtimeTranscriber {
  final _turn = TranscriptionTurn();
  final _result = Completer<String?>();
  final _pending = <Uint8List>[];
  IOWebSocketChannel? _socket;
  AudioRecorder? _recorder;
  bool _drained = false;
  Timer? _deadline;
  bool _ready = false;
  bool _stopped = false;
  int _bytes = 0;

  void _finish(String? value) {
    if (!_result.isCompleted) _result.complete(value);
  }

  void cancel() {
    _finish('');
    if (!_stopped) {
      _stopped = true;
      unawaited(_recorder?.stop().catchError((_) => null));
    }
  }

  void _send(Uint8List bytes) {
    _socket!.sink.add(
      jsonEncode({
        'type': 'input_audio_buffer.append',
        'audio': base64Encode(bytes),
      }),
    );
    _bytes += bytes.length;
  }

  void _commit() {
    if (_turn.ended || _result.isCompleted) return;
    if (_bytes < 4800) return cancel(); // Minimum buffer is 100 ms.
    _socket!.sink.add(jsonEncode({'type': 'input_audio_buffer.commit'}));
  }

  void stop() {
    if (_stopped || _result.isCompleted) return;
    _stopped = true;
    // Flush the last microphone frames before a manual commit.
    unawaited(_recorder?.stop().catchError((_) => null));
    _deadline = Timer(const Duration(seconds: 10), cancel);
    if (_ready && _drained) _commit();
  }

  Future<String?> listen({
    required Future<String> Function() secret,
    required ValueChanged<String> transcript,
    required ValueChanged<double> level,
  }) async {
    final recorder = AudioRecorder();
    StreamSubscription<Uint8List>? audio;
    void fail([Object? error]) => _finish(_stopped ? '' : null);
    try {
      if (!await recorder.hasPermission()) return null;
      if (_stopped || _result.isCompleted) return '';
      final stream = await recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 24000,
          numChannels: 1,
        ),
      );
      if (_stopped || _result.isCompleted) return '';
      _recorder = recorder;
      audio = stream.listen(
        (bytes) {
          if (_turn.ended || _result.isCompleted) return;
          level(pcmLevel(bytes));
          if (_ready) {
            _send(bytes);
          } else {
            _pending.add(bytes);
          }
        },
        onError: fail,
        onDone: () {
          _drained = true;
          if (!_stopped) return fail();
          if (_ready) _commit();
        },
      );

      final token = await secret().timeout(const Duration(seconds: 5));
      if (_result.isCompleted) return await _result.future;
      final socket = _socket = IOWebSocketChannel.connect(
        'wss://api.openai.com/v1/realtime?intent=transcription',
        headers: {'Authorization': 'Bearer $token'},
        connectTimeout: const Duration(seconds: 5),
      );
      socket.stream.listen(
        (message) {
          if (_result.isCompleted) return;
          try {
            final previous = _turn.text;
            final event = jsonDecode(message as String) as Map<String, dynamic>;
            // A manual commit can race a VAD commit for the same audio.
            final error = event['error'];
            if (_stopped &&
                error is Map<String, dynamic> &&
                error['code'] == 'input_audio_buffer_commit_empty') {
              return;
            }
            _turn.accept(event);
            if (_turn.text != previous) transcript(_turn.text);
            if (_turn.ended) stop();
            if (_turn.complete) _finish(_turn.text);
          } catch (_) {
            fail();
          }
        },
        onError: fail,
        onDone: fail,
      );
      await socket.ready;
      if (!_result.isCompleted) {
        _ready = true;
        for (final bytes in _pending) {
          _send(bytes);
        }
        _pending.clear();
        if (_stopped && _drained) _commit();
      }
      return await _result.future;
    } catch (_) {
      return _stopped ? '' : null;
    } finally {
      _recorder = null;
      _deadline?.cancel();
      _finish('');
      unawaited(_socket?.sink.close().catchError((_) {}));
      try {
        await audio?.cancel();
      } finally {
        await recorder.dispose();
      }
    }
  }
}
