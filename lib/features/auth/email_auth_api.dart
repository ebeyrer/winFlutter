import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app/supabase.dart';

/// The email calls of the auth screen.
///
/// The screen talks to this interface, not to the Supabase client, so that
/// tests can fake each call.
abstract class EmailAuthApi {
  Future<void> signInWithPassword({
    required String email,
    required String password,
  });

  /// Creates the account. Returns true when a session started at once
  /// (email confirmation off), false when the user must confirm first.
  Future<bool> signUp({
    required String email,
    required String password,
    String? redirectTo,
  });

  /// Sends the confirmation email (link and 6-digit code) again.
  Future<void> resendSignup({required String email, String? redirectTo});

  /// Confirms the account with the 6-digit code from the email.
  Future<void> verifySignupCode({required String email, required String code});

  Future<void> sendMagicLink({required String email, String? redirectTo});

  Future<void> resetPassword({required String email, String? redirectTo});
}

/// Null while Supabase is not ready.
final emailAuthApiProvider = Provider<EmailAuthApi?>((ref) {
  final client = ref.watch(supabaseProvider).client;
  if (client == null) return null;
  return SupabaseEmailAuthApi(client);
});

class SupabaseEmailAuthApi implements EmailAuthApi {
  SupabaseEmailAuthApi(this._client);

  final SupabaseClient _client;

  @override
  Future<void> signInWithPassword({
    required String email,
    required String password,
  }) async {
    await _client.auth.signInWithPassword(email: email, password: password);
  }

  @override
  Future<bool> signUp({
    required String email,
    required String password,
    String? redirectTo,
  }) async {
    final response = await _client.auth.signUp(
      email: email,
      password: password,
      emailRedirectTo: redirectTo,
    );
    return response.session != null;
  }

  @override
  Future<void> resendSignup({required String email, String? redirectTo}) async {
    await _client.auth.resend(
      type: OtpType.signup,
      email: email,
      emailRedirectTo: redirectTo,
    );
  }

  @override
  Future<void> verifySignupCode({
    required String email,
    required String code,
  }) async {
    await _client.auth.verifyOTP(
      type: OtpType.signup,
      email: email,
      token: code,
    );
  }

  @override
  Future<void> sendMagicLink({
    required String email,
    String? redirectTo,
  }) async {
    await _client.auth.signInWithOtp(email: email, emailRedirectTo: redirectTo);
  }

  @override
  Future<void> resetPassword({
    required String email,
    String? redirectTo,
  }) async {
    await _client.auth.resetPasswordForEmail(email, redirectTo: redirectTo);
  }
}
