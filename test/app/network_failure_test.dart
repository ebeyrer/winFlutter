import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:win_flutter/app/errors.dart';
import 'package:win_flutter/features/focus/ui/crew_exit_widgets.dart';
import 'package:win_flutter/features/social/ui/user_profile_sheet.dart';

/// Has the same type name as `package:http`'s ClientException, which
/// Supabase does not export.
class ClientException implements Exception {
  const ClientException(this.message);
  final String message;
  @override
  String toString() => message;
}

void main() {
  group('NetworkFailure.fromError', () {
    test('matches a SocketException and keeps it as the cause', () {
      const raw = SocketException('Failed host lookup');
      final failure = NetworkFailure.fromError(raw);
      expect(failure, isNotNull);
      expect(failure!.cause, same(raw));
    });

    test('returns the same NetworkFailure', () {
      const failure = NetworkFailure();
      expect(NetworkFailure.fromError(failure), same(failure));
    });

    test('matches the HTTP ClientException by type name', () {
      expect(NetworkFailure.matches(const ClientException('x')), isTrue);
    });

    test('matches an error that wraps a socket or client failure', () {
      expect(
        NetworkFailure.matches(
          Exception('ClientException: SocketException: Connection refused'),
        ),
        isTrue,
      );
      expect(NetworkFailure.matches(StateError('ClientException')), isTrue);
    });

    test('does not match server errors, state errors or timeouts', () {
      expect(
        NetworkFailure.matches(
          const PostgrestException(message: 'not_allowed', code: '42501'),
        ),
        isFalse,
      );
      expect(NetworkFailure.matches(StateError('boom')), isFalse);
      expect(NetworkFailure.matches(TimeoutException('slow')), isFalse);
    });

    test('isNetworkError and friendlyError treat it as offline', () {
      expect(isNetworkError(const NetworkFailure()), isTrue);
      expect(
        friendlyError(const NetworkFailure(), debug: false),
        kOfflineErrorMessage,
      );
    });
  });

  group('crewExitErrorMessage (unchanged behaviour)', () {
    test('a SocketException is no connection', () {
      expect(
        crewExitErrorMessage(const SocketException('offline')),
        kNoConnectionMessage,
      );
    });

    test('a wrapped SocketException or ClientException is no connection', () {
      expect(
        crewExitErrorMessage(Exception('SocketException: Network down')),
        kNoConnectionMessage,
      );
      expect(
        crewExitErrorMessage(const ClientException('Connection closed')),
        kNoConnectionMessage,
      );
    });

    test('a server code still wins over the network text', () {
      expect(
        crewExitErrorMessage(
          const PostgrestException(message: 'not_allowed', code: '42501'),
        ),
        'That is not allowed.',
      );
    });

    test('other errors stay generic', () {
      expect(
        crewExitErrorMessage(TimeoutException('slow')),
        'Something went wrong. Try again.',
      );
    });
  });

  group('socialErrorMessage', () {
    test('a SocketException is no connection', () {
      expect(
        socialErrorMessage(const SocketException('offline')),
        kNoConnectionMessage,
      );
    });

    test('a NetworkFailure is no connection', () {
      expect(
        socialErrorMessage(const NetworkFailure()),
        kNoConnectionMessage,
      );
    });

    test('a refused action keeps its own text', () {
      expect(
        socialErrorMessage(
          const PostgrestException(message: 'x', code: '42501'),
          notAllowed: cannotAddText,
        ),
        cannotAddText,
      );
    });

    test('other errors stay generic', () {
      expect(
        socialErrorMessage(StateError('boom')),
        'Something went wrong. Try again.',
      );
    });
  });
}
