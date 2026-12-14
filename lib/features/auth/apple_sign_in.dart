import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app/env.dart';
import '../../app/errors.dart';
import '../../app/supabase.dart';

/// The name of the Edge Function that keeps the Apple refresh token.
///
/// See `supabase/functions/apple_siwa/index.ts`.
const String kAppleSiwaFunction = 'apple_siwa';

/// The domain of the "Hide My Email" relay addresses of Apple.
const String kAppleRelayDomain = 'privaterelay.appleid.com';

/// The message for a sign-in with Apple that did not complete.
///
/// The message never contains raw exception text.
const String kAppleSignInFailedMessage =
    'Apple sign-in didn’t finish. Try again, or use your email.';

/// Returns true if [email] is an Apple "Hide My Email" relay address.
///
/// Friends do not have these addresses in their contacts. Thus the contact
/// match cannot find a user with a relay address.
bool isAppleRelayEmail(String? email) {
  final value = email?.trim().toLowerCase();
  if (value == null || value.isEmpty) return false;
  return value.endsWith('@$kAppleRelayDomain');
}

const String _nonceCharset =
    '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-._';

/// Makes a random nonce of [length] characters.
///
/// The app sends the raw nonce to Supabase and the SHA-256 hash of the nonce
/// to Apple. Apple puts the hash in the identity token. Supabase hashes the
/// raw nonce and compares the two values. This stops a replay of a token.
String generateRawNonce({int length = 32, Random? random}) {
  final source = random ?? Random.secure();
  return List.generate(
    length,
    (_) => _nonceCharset[source.nextInt(_nonceCharset.length)],
  ).join();
}

/// Returns the SHA-256 hash of [input] as 64 lowercase hex characters.
String sha256Hex(String input) => sha256.convert(utf8.encode(input)).toString();

/// The name that Apple sends. Apple sends it only on the first sign-in.
@immutable
class AppleName {
  const AppleName({this.givenName, this.familyName});

  final String? givenName;
  final String? familyName;

  /// Returns null if Apple sent no name parts.
  static AppleName? from(String? givenName, String? familyName) {
    final given = givenName?.trim() ?? '';
    final family = familyName?.trim() ?? '';
    if (given.isEmpty && family.isEmpty) return null;
    return AppleName(
      givenName: given.isEmpty ? null : given,
      familyName: family.isEmpty ? null : family,
    );
  }

  /// The parts of the name with one space between them.
  String get fullName => [givenName, familyName].whereType<String>().join(' ');

  /// The user metadata keys that Supabase and the app use.
  Map<String, dynamic> toMetadata() => {
        'full_name': fullName,
        'name': fullName,
        if (givenName != null) 'given_name': givenName,
        if (familyName != null) 'family_name': familyName,
      };
}

/// The parts of the Apple credential that the app uses.
@immutable
class AppleCredential {
  const AppleCredential({
    required this.identityToken,
    required this.authorizationCode,
    this.givenName,
    this.familyName,
  });

  final String? identityToken;

  /// A one-time code. The server changes it for a refresh token. The app
  /// needs the refresh token to revoke the Apple link at account deletion.
  final String authorizationCode;
  final String? givenName;
  final String? familyName;
}

/// The result of [AppleSignInService.signIn].
enum AppleSignInOutcome {
  /// The user is signed in to Supabase.
  signedIn,

  /// The user closed the Apple sheet. The UI shows nothing.
  canceled,
}

/// A sign-in with Apple that did not complete. [message] is safe to show.
class AppleSignInFailure implements Exception {
  const AppleSignInFailure(this.message);

  final String message;

  @override
  String toString() => 'AppleSignInFailure: $message';
}

/// Opens the Apple sheet with the hash of the nonce.
typedef AppleCredentialRequest = Future<AppleCredential> Function({
  required String hashedNonce,
});

/// Signs in to Supabase with the identity token and the raw nonce.
typedef AppleIdTokenSignIn = Future<void> Function({
  required String idToken,
  required String rawNonce,
});

/// Saves the name in the user metadata.
typedef AppleNameSaver = Future<void> Function(AppleName name);

/// Sends the authorization code to the server.
typedef AppleAuthorizationCodeSender = Future<void> Function(String code);

/// The native sign-in with Apple.
///
/// The steps, in this order:
/// 1. Make a raw nonce. Send its SHA-256 hash to Apple.
/// 2. Get the credential from Apple (email and name scopes).
/// 3. Sign in to Supabase with the identity token and the raw nonce.
/// 4. If Apple sent a name (first sign-in only), save it.
/// 5. Send the authorization code to the server. The server keeps the Apple
///    refresh token for the revoke at account deletion.
///
/// A failure in step 4 or 5 does not stop the sign-in.
class AppleSignInService {
  AppleSignInService({
    required AppleCredentialRequest requestCredential,
    required AppleIdTokenSignIn signInWithIdToken,
    required AppleNameSaver saveName,
    required AppleAuthorizationCodeSender sendAuthorizationCode,
    String Function()? nonce,
  })  : _requestCredential = requestCredential,
        _signInWithIdToken = signInWithIdToken,
        _saveName = saveName,
        _sendAuthorizationCode = sendAuthorizationCode,
        _nonce = nonce ?? generateRawNonce;

  /// Uses the Apple plugin and [client].
  factory AppleSignInService.live(SupabaseClient client) {
    return AppleSignInService(
      requestCredential: requestAppleCredential,
      signInWithIdToken: ({required idToken, required rawNonce}) async {
        await client.auth.signInWithIdToken(
          provider: OAuthProvider.apple,
          idToken: idToken,
          nonce: rawNonce,
        );
      },
      saveName: (name) async {
        await client.auth.updateUser(UserAttributes(data: name.toMetadata()));
      },
      sendAuthorizationCode: (code) async {
        await client.functions.invoke(
          kAppleSiwaFunction,
          body: {'action': 'store_code', 'code': code},
        );
      },
    );
  }

  final AppleCredentialRequest _requestCredential;
  final AppleIdTokenSignIn _signInWithIdToken;
  final AppleNameSaver _saveName;
  final AppleAuthorizationCodeSender _sendAuthorizationCode;
  final String Function() _nonce;

  /// Signs in. Throws [AppleSignInFailure] if the sign-in does not complete.
  Future<AppleSignInOutcome> signIn() async {
    final rawNonce = _nonce();
    final hashedNonce = sha256Hex(rawNonce);

    final AppleCredential credential;
    try {
      credential = await _requestCredential(hashedNonce: hashedNonce);
    } on SignInWithAppleAuthorizationException catch (e) {
      if (e.code == AuthorizationErrorCode.canceled) {
        return AppleSignInOutcome.canceled;
      }
      debugPrint('Apple sign-in: authorization failed (${e.code.name}).');
      throw const AppleSignInFailure(kAppleSignInFailedMessage);
    } catch (e) {
      debugPrint('Apple sign-in: credential request failed ($e).');
      throw const AppleSignInFailure(kAppleSignInFailedMessage);
    }

    final idToken = credential.identityToken;
    if (idToken == null || idToken.isEmpty) {
      debugPrint('Apple sign-in: Apple sent no identity token.');
      throw const AppleSignInFailure(kAppleSignInFailedMessage);
    }

    try {
      await _signInWithIdToken(idToken: idToken, rawNonce: rawNonce);
    } catch (e) {
      debugPrint('Apple sign-in: Supabase sign-in failed ($e).');
      throw AppleSignInFailure(
        isNetworkError(e) ? kOfflineErrorMessage : kAppleSignInFailedMessage,
      );
    }

    // The user is signed in now. The next steps must not undo that.
    final name = AppleName.from(credential.givenName, credential.familyName);
    if (name != null) {
      try {
        await _saveName(name);
      } catch (e) {
        debugPrint('Apple sign-in: name save failed ($e).');
      }
    }

    if (credential.authorizationCode.isNotEmpty) {
      try {
        await _sendAuthorizationCode(credential.authorizationCode);
      } catch (e) {
        debugPrint('Apple sign-in: authorization code send failed ($e).');
      }
    }

    return AppleSignInOutcome.signedIn;
  }
}

/// Opens the native Apple sheet. Asks for the email and the full name.
Future<AppleCredential> requestAppleCredential({
  required String hashedNonce,
}) async {
  final result = await SignInWithApple.getAppleIDCredential(
    scopes: const [
      AppleIDAuthorizationScopes.email,
      AppleIDAuthorizationScopes.fullName,
    ],
    nonce: hashedNonce,
  );
  return AppleCredential(
    identityToken: result.identityToken,
    authorizationCode: result.authorizationCode,
    givenName: result.givenName,
    familyName: result.familyName,
  );
}

/// Returns true if the app shows "Sign in with Apple".
///
/// The button shows only on iOS, with a backend, and not in demo mode.
bool isAppleSignInAvailable({
  required bool demoMode,
  required bool isWeb,
  required TargetPlatform platform,
  required bool backendReady,
}) {
  if (demoMode || isWeb) return false;
  // The Mac app has the same bundle id as the iPhone app, so the identity
  // token has the same "aud" and the same Supabase Apple provider works.
  if (platform != TargetPlatform.iOS && platform != TargetPlatform.macOS) {
    return false;
  }
  return backendReady;
}

/// True if the app shows "Sign in with Apple".
final appleSignInAvailableProvider = Provider<bool>((ref) {
  final env = ref.watch(envProvider);
  final supabase = ref.watch(supabaseProvider);
  return isAppleSignInAvailable(
    demoMode: env.demoMode,
    isWeb: kIsWeb,
    platform: defaultTargetPlatform,
    backendReady: supabase.isInitialized,
  );
});

/// The sign-in service. Null if the button does not show.
final appleSignInServiceProvider = Provider<AppleSignInService?>((ref) {
  if (!ref.watch(appleSignInAvailableProvider)) return null;
  return AppleSignInService.live(Supabase.instance.client);
});

/// Returns true if the user signed in with Apple at least once.
bool isAppleLinkedUser(User? user) {
  if (user == null) return false;
  final identities = user.identities ?? const <UserIdentity>[];
  if (identities.any((i) => i.provider == 'apple')) return true;
  final providers = user.appMetadata['providers'];
  return providers is List && providers.contains('apple');
}
