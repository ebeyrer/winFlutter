import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A message for the sign-in screen after an email link that did not sign
/// the user in.
///
/// The usual case: the user taps the confirmation link on another device or
/// in another browser. The server confirms the account, but the app there
/// has no PKCE verifier, so the code exchange fails and no session starts.
class AuthLinkNotice {
  const AuthLinkNotice({
    required this.title,
    required this.message,
    this.success = false,
  });

  final String title;
  final String message;

  /// True when the link did what it was for. The banner then shows a check;
  /// otherwise it is a plain notice.
  final bool success;

  static const emailConfirmed = AuthLinkNotice(
    title: 'Email confirmed',
    message: 'Sign in to continue.',
    success: true,
  );

  static const linkExpired = AuthLinkNotice(
    title: 'That link has expired',
    message: 'Sign in, or ask for a new email.',
  );

  static const linkFailed = AuthLinkNotice(
    title: 'Sign in to finish',
    message: 'If you just confirmed your email, your account is ready. '
        'That link can’t sign you in on this device, so sign in here.',
  );

  @override
  bool operator ==(Object other) =>
      other is AuthLinkNotice &&
      other.title == title &&
      other.message == message &&
      other.success == success;

  @override
  int get hashCode => Object.hash(title, message, success);
}

/// Set at launch (or on a failed deep link). The auth screen shows it once
/// and clears it. While set and signed out, the router opens sign-in.
final authLinkNoticeProvider = StateProvider<AuthLinkNotice?>((_) => null);

/// The notice for the URL the app opened with, or null.
///
/// [hasSession] is true when the link did sign the user in: then there is
/// nothing to say.
AuthLinkNotice? authLinkNoticeFromUri(Uri uri, {required bool hasSession}) {
  if (hasSession) return null;

  final fragment = uri.fragment;
  // The password reset link has its own screen with its own message.
  if (fragment.startsWith('/auth/recovery')) return null;

  final params = <String, String>{
    ..._fragmentParams(fragment),
    ...uri.queryParameters,
  };

  final hasError = params.containsKey('error') ||
      params.containsKey('error_code') ||
      params.containsKey('error_description');
  if (hasError) {
    return params['error_code'] == 'otp_expired'
        ? AuthLinkNotice.linkExpired
        : AuthLinkNotice.linkFailed;
  }
  if ((params['code'] ?? '').isNotEmpty) return AuthLinkNotice.emailConfirmed;
  return null;
}

/// The key=value pairs in a fragment such as `error=...&error_code=...` or
/// `/welcome?error=...`. Empty for a plain route fragment.
Map<String, String> _fragmentParams(String fragment) {
  if (!fragment.contains('=')) return const {};
  final q = fragment.indexOf('?');
  final raw = q >= 0 ? fragment.substring(q + 1) : fragment;
  try {
    return Uri.splitQueryString(raw);
  } catch (_) {
    return const {};
  }
}

const _pendingEmailKey = 'auth_pending_signup_email_v1';

/// The email of the last sign-up on this device, to prefill sign-in after
/// the user confirms.
String? pendingSignupEmail(SharedPreferences prefs) {
  final raw = prefs.getString(_pendingEmailKey)?.trim();
  return (raw == null || raw.isEmpty) ? null : raw;
}

Future<void> rememberPendingSignupEmail(
  SharedPreferences prefs,
  String email,
) =>
    prefs.setString(_pendingEmailKey, email);

Future<void> clearPendingSignupEmail(SharedPreferences prefs) =>
    prefs.remove(_pendingEmailKey);
