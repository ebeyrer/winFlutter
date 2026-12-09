import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:win_flutter/app/errors.dart';
import 'package:win_flutter/platform/restriction_engine/restriction_engine.dart';

void main() {
  // Words that must never reach users in release builds.
  final jargon = RegExp(
    r'supabase|rls|migration|sql|table|function|\.dart|/|http|\b\d{3}\b|exception',
    caseSensitive: false,
  );

  String release(Object e) => friendlyError(e, debug: false);

  group('friendlyError in release builds', () {
    test('tells the user to choose apps when none are selected', () {
      expect(
        release(const NoBlockedAppsSelectedException()),
        NoBlockedAppsSelectedException.userMessage,
      );
    });

    test('maps network, socket and timeout errors to offline copy', () {
      expect(
        release(const SocketException('Failed host lookup')),
        kOfflineErrorMessage,
      );
      expect(release(TimeoutException('took too long')), kOfflineErrorMessage);
      expect(
        release(AuthRetryableFetchException(message: 'fetch failed')),
        kOfflineErrorMessage,
      );
    });

    test('keeps the friendly auth mappings', () {
      expect(
        release(const AuthException('Invalid login credentials')),
        contains('email or password'),
      );
      expect(
        release(const AuthException('User already registered')),
        contains('already registered'),
      );
      expect(
        release(const AuthException('Email not confirmed')),
        contains('Confirm your email'),
      );
    });

    test('maps auth rate limits', () {
      expect(
        release(
          const AuthException(
            'Request rate limit reached',
            statusCode: '429',
          ),
        ),
        kRateLimitErrorMessage,
      );
      expect(
        release(const AuthException('slow down', statusCode: '429')),
        kRateLimitErrorMessage,
      );
    });

    test('maps other auth errors to a generic sign-in message', () {
      expect(
        release(const AuthException('JWT expired: invalid claim')),
        kSignInErrorMessage,
      );
    });

    test('hides Postgrest permission, schema and function errors', () {
      final errors = [
        const PostgrestException(
          message: 'new row violates row-level security policy (RLS)',
          code: '42501',
        ),
        const PostgrestException(
          message: 'column tasks.in_progress does not exist',
        ),
        const PostgrestException(
          message: 'function public.is_admin() does not exist',
        ),
        const PostgrestException(
          message: 'relation "public.user_feedback" does not exist',
        ),
        const PostgrestException(message: 'something odd'),
      ];
      for (final e in errors) {
        final text = release(e);
        expect(text, kServerErrorMessage);
        expect(jargon.hasMatch(text), isFalse, reason: text);
      }
    });

    test('keeps the feedback length messages', () {
      expect(
        release(
          const PostgrestException(
            message:
                'violates check constraint "user_feedback_description_length"',
          ),
        ),
        contains('280 characters'),
      );
      expect(
        release(
          const PostgrestException(
            message: 'violates check constraint "user_feedback_details_length"',
          ),
        ),
        contains('2000 characters'),
      );
    });

    test('passes through only app-written StateError messages', () {
      expect(
        release(StateError('End time must be in the future.')),
        'End time must be in the future.',
      );
      expect(
        release(StateError('Missing ymd in local mode')),
        kGenericErrorMessage,
      );
      expect(
        release(StateError('Supabase is not configured. Check assets/env.')),
        kGenericErrorMessage,
      );
    });

    test('maps unknown errors to generic copy', () {
      expect(
        release(Exception('boom at lib/foo.dart:12')),
        kGenericErrorMessage,
      );
      expect(release(ArgumentError('bad')), kGenericErrorMessage);
    });
  });

  group('friendlyError in debug builds', () {
    test('keeps developer hints', () {
      final text = friendlyError(
        const PostgrestException(
          message: 'column tasks.in_progress does not exist',
        ),
        debug: true,
      );
      expect(text, contains('in_progress'));
    });

    test('passes StateError messages through', () {
      expect(
        friendlyError(StateError('Missing ymd in local mode'), debug: true),
        'Missing ymd in local mode',
      );
    });
  });
}
