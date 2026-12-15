import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:win_flutter/app/errors.dart';
import 'package:win_flutter/features/auth/apple_sign_in.dart';

/// Records the calls of one [AppleSignInService.signIn].
class _Recorder {
  final List<String> calls = [];
  String? hashedNonceToApple;
  String? rawNonceToSupabase;
  String? idTokenToSupabase;
  final List<AppleName> savedNames = [];
  final List<String> sentCodes = [];
}

AppleSignInService _service(
  _Recorder r, {
  AppleCredential? credential,
  Object? appleError,
  Object? supabaseError,
  Object? saveError,
  Object? codeError,
  String nonce = 'raw-nonce-123',
}) {
  return AppleSignInService(
    nonce: () => nonce,
    requestCredential: ({required hashedNonce}) async {
      r.calls.add('apple');
      r.hashedNonceToApple = hashedNonce;
      if (appleError != null) throw appleError;
      return credential ??
          const AppleCredential(
            identityToken: 'id-token',
            authorizationCode: 'auth-code',
          );
    },
    signInWithIdToken: ({required idToken, required rawNonce}) async {
      r.calls.add('supabase');
      r.idTokenToSupabase = idToken;
      r.rawNonceToSupabase = rawNonce;
      if (supabaseError != null) throw supabaseError;
    },
    saveName: (name) async {
      r.calls.add('saveName');
      r.savedNames.add(name);
      if (saveError != null) throw saveError;
    },
    sendAuthorizationCode: (code) async {
      r.calls.add('sendCode');
      r.sentCodes.add(code);
      if (codeError != null) throw codeError;
    },
  );
}

void main() {
  late DebugPrintCallback originalDebugPrint;

  setUp(() {
    // The service logs failures. Keep the test output clean.
    originalDebugPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {};
  });

  tearDown(() => debugPrint = originalDebugPrint);

  group('nonce', () {
    test('sha256Hex matches the known SHA-256 vector', () {
      expect(
        sha256Hex('abc'),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
    });

    test('the raw nonce is 32 URL-safe characters and changes each time', () {
      final a = generateRawNonce();
      final b = generateRawNonce();
      expect(a, hasLength(32));
      expect(RegExp(r'^[0-9A-Za-z\-._]+$').hasMatch(a), isTrue);
      expect(a, isNot(b));
      expect(generateRawNonce(length: 8, random: Random(1)), hasLength(8));
    });

    test('Apple gets the hash and Supabase gets the raw nonce', () async {
      final r = _Recorder();
      await _service(r, nonce: 'my-raw-nonce').signIn();
      expect(r.rawNonceToSupabase, 'my-raw-nonce');
      expect(r.hashedNonceToApple, sha256Hex('my-raw-nonce'));
      expect(r.hashedNonceToApple, hasLength(64));
      expect(r.hashedNonceToApple, isNot('my-raw-nonce'));
      expect(r.idTokenToSupabase, 'id-token');
    });
  });

  group('name capture', () {
    test('the first sign-in saves the name that Apple sends', () async {
      final r = _Recorder();
      final outcome = await _service(
        r,
        credential: const AppleCredential(
          identityToken: 'id-token',
          authorizationCode: 'auth-code',
          givenName: ' Evan ',
          familyName: 'Beyrer',
        ),
      ).signIn();

      expect(outcome, AppleSignInOutcome.signedIn);
      expect(r.calls, ['apple', 'supabase', 'saveName', 'sendCode']);
      expect(r.savedNames.single.fullName, 'Evan Beyrer');
      expect(r.savedNames.single.toMetadata(), {
        'full_name': 'Evan Beyrer',
        'name': 'Evan Beyrer',
        'given_name': 'Evan',
        'family_name': 'Beyrer',
      });
    });

    test('a later sign-in (no name from Apple) does not touch the name',
        () async {
      final r = _Recorder();
      await _service(r).signIn();
      expect(r.savedNames, isEmpty);
      expect(r.calls, ['apple', 'supabase', 'sendCode']);
    });

    test('blank name parts count as no name', () async {
      final r = _Recorder();
      await _service(
        r,
        credential: const AppleCredential(
          identityToken: 'id-token',
          authorizationCode: 'auth-code',
          givenName: '  ',
          familyName: '',
        ),
      ).signIn();
      expect(r.savedNames, isEmpty);
    });

    test('only a given name gives a name without a family name', () {
      final name = AppleName.from('Evan', null)!;
      expect(name.fullName, 'Evan');
      expect(name.toMetadata().containsKey('family_name'), isFalse);
    });

    test('a name save failure does not stop the sign-in', () async {
      final r = _Recorder();
      final outcome = await _service(
        r,
        credential: const AppleCredential(
          identityToken: 'id-token',
          authorizationCode: 'auth-code',
          givenName: 'Evan',
        ),
        saveError: Exception('offline'),
      ).signIn();
      expect(outcome, AppleSignInOutcome.signedIn);
      expect(r.calls, ['apple', 'supabase', 'saveName', 'sendCode']);
    });
  });

  group('cancel and errors', () {
    test('a cancel returns canceled and does nothing else', () async {
      final r = _Recorder();
      final outcome = await _service(
        r,
        appleError: const SignInWithAppleAuthorizationException(
          code: AuthorizationErrorCode.canceled,
          message: 'The user canceled the authorization attempt.',
        ),
      ).signIn();
      expect(outcome, AppleSignInOutcome.canceled);
      expect(r.calls, ['apple']);
    });

    test('an Apple failure throws a calm message without raw text', () async {
      final r = _Recorder();
      await expectLater(
        _service(
          r,
          appleError: const SignInWithAppleAuthorizationException(
            code: AuthorizationErrorCode.failed,
            message: 'ASAuthorizationError 1004 internal',
          ),
        ).signIn(),
        throwsA(
          isA<AppleSignInFailure>()
              .having((e) => e.message, 'message', kAppleSignInFailedMessage)
              .having((e) => e.message, 'raw', isNot(contains('1004'))),
        ),
      );
      expect(r.calls, ['apple']);
    });

    test('a plugin error of another kind also gives the calm message',
        () async {
      final r = _Recorder();
      await expectLater(
        _service(r, appleError: StateError('channel gone')).signIn(),
        throwsA(
          isA<AppleSignInFailure>()
              .having((e) => e.message, 'message', kAppleSignInFailedMessage),
        ),
      );
    });

    test('no identity token throws and does not call Supabase', () async {
      final r = _Recorder();
      await expectLater(
        _service(
          r,
          credential: const AppleCredential(
            identityToken: null,
            authorizationCode: 'auth-code',
          ),
        ).signIn(),
        throwsA(isA<AppleSignInFailure>()),
      );
      expect(r.calls, ['apple']);
    });

    test('a Supabase failure throws the calm message', () async {
      final r = _Recorder();
      await expectLater(
        _service(
          r,
          supabaseError:
              const AuthException('Unacceptable audience in id_token'),
        ).signIn(),
        throwsA(
          isA<AppleSignInFailure>()
              .having((e) => e.message, 'message', kAppleSignInFailedMessage),
        ),
      );
      expect(r.calls, ['apple', 'supabase']);
    });

    test('a network failure at Supabase says to check the connection',
        () async {
      final r = _Recorder();
      await expectLater(
        _service(r, supabaseError: TimeoutException('slow')).signIn(),
        throwsA(
          isA<AppleSignInFailure>()
              .having((e) => e.message, 'message', kOfflineErrorMessage),
        ),
      );
    });

    test('the code goes to the server; a failure there does not stop it',
        () async {
      final r = _Recorder();
      final outcome =
          await _service(r, codeError: Exception('function down')).signIn();
      expect(outcome, AppleSignInOutcome.signedIn);
      expect(r.sentCodes, ['auth-code']);
    });

    test('the failure message is calm: no exclamation mark, no codes', () {
      expect(kAppleSignInFailedMessage.contains('!'), isFalse);
      expect(RegExp(r'\d').hasMatch(kAppleSignInFailedMessage), isFalse);
    });
  });

  group('availability', () {
    test('only on iOS and macOS, with a backend, and not in demo mode', () {
      bool available({
        bool demoMode = false,
        bool isWeb = false,
        TargetPlatform platform = TargetPlatform.iOS,
        bool backendReady = true,
      }) =>
          isAppleSignInAvailable(
            demoMode: demoMode,
            isWeb: isWeb,
            platform: platform,
            backendReady: backendReady,
          );

      expect(available(), isTrue);
      expect(available(demoMode: true), isFalse);
      expect(available(isWeb: true), isFalse);
      expect(available(platform: TargetPlatform.android), isFalse);
      expect(available(platform: TargetPlatform.macOS), isTrue);
      expect(available(platform: TargetPlatform.windows), isFalse);
      expect(available(backendReady: false), isFalse);
    });
  });

  group('relay email', () {
    test('detects Hide My Email addresses', () {
      expect(isAppleRelayEmail('x7y2k9@privaterelay.appleid.com'), isTrue);
      expect(isAppleRelayEmail(' X7Y2K9@PrivateRelay.AppleID.com '), isTrue);
      expect(isAppleRelayEmail('evan@icloud.com'), isFalse);
      expect(isAppleRelayEmail('privaterelay.appleid.com@gmail.com'), isFalse);
      expect(isAppleRelayEmail(null), isFalse);
      expect(isAppleRelayEmail(''), isFalse);
    });
  });

  group('Apple-linked user', () {
    User user({List<String> providers = const [], List<String>? identities}) =>
        User(
          id: 'u1',
          appMetadata: {'providers': providers},
          userMetadata: const {},
          aud: 'authenticated',
          createdAt: '2026-12-08T00:00:00Z',
          identities: identities
              ?.map(
                (p) => UserIdentity(
                  id: 'i-$p',
                  identityId: 'ii-$p',
                  userId: 'u1',
                  identityData: const {},
                  provider: p,
                  createdAt: null,
                  lastSignInAt: null,
                ),
              )
              .toList(),
        );

    test('an Apple identity or provider marks the user', () {
      expect(isAppleLinkedUser(user(identities: ['apple'])), isTrue);
      expect(isAppleLinkedUser(user(providers: ['email', 'apple'])), isTrue);
    });

    test('an email user is not Apple-linked', () {
      expect(
        isAppleLinkedUser(user(providers: ['email'], identities: ['email'])),
        isFalse,
      );
      expect(isAppleLinkedUser(null), isFalse);
    });
  });
}
