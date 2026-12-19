import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import 'auth_link_notice.dart';
import 'env.dart';
import 'supabase.dart';

final authStateProvider = StreamProvider<AuthState>((ref) {
  final env = ref.watch(envProvider);
  final supabase = ref.watch(supabaseProvider);

  // Demo mode behaves like an always-signed-in user.
  if (env.demoMode) {
    return Stream<AuthState>.value(const AuthState.signedIn(isDemo: true));
  }

  // If Supabase isn't configured, force "signed out" (setup required).
  if (!supabase.isInitialized) {
    return Stream<AuthState>.value(const AuthState.signedOut(needsSetup: true));
  }

  final client = sb.Supabase.instance.client;
  final controller = StreamController<AuthState>();

  void emit({required sb.Session? session, required bool needsPasswordReset}) {
    if (session == null) {
      controller.add(const AuthState.signedOut(needsSetup: false));
      return;
    }
    controller.add(
      AuthState.signedIn(
        isDemo: false,
        email: session.user.email,
        displayName: _metadataName(session.user.userMetadata),
        userId: session.user.id,
        accountCreatedAt: DateTime.tryParse(session.user.createdAt),
        needsPasswordReset: needsPasswordReset,
      ),
    );
  }

  // Emit current session immediately.
  emit(session: client.auth.currentSession, needsPasswordReset: false);

  final sub = client.auth.onAuthStateChange.listen(
    (data) {
      final needsPasswordReset =
          data.event == sb.AuthChangeEvent.passwordRecovery;
      emit(session: data.session, needsPasswordReset: needsPasswordReset);
    },
    // The SDK reports a failed auth deep link (for example a code exchange
    // with no PKCE verifier) as a stream error. Show a calm message on the
    // sign-in screen instead of an unhandled error.
    onError: (Object error, StackTrace _) {
      if (error is! sb.AuthException) return;
      if (client.auth.currentSession != null) return;
      ref.read(authLinkNoticeProvider.notifier).state =
          AuthLinkNotice.linkFailed;
    },
  );

  ref.onDispose(() async {
    await sub.cancel();
    await controller.close();
  });

  return controller.stream;
});

/// The full name in the user metadata, or null.
///
/// Sign in with Apple saves the name here on the first sign-in.
String? _metadataName(Map<String, dynamic>? metadata) {
  final raw = metadata?['full_name'];
  if (raw is! String) return null;
  final name = raw.trim();
  return name.isEmpty ? null : name;
}

final authIdentityProvider = Provider((ref) {
  final auth = ref.watch(authStateProvider).value;
  return auth == null
      ? null
      : (isSignedIn: auth.isSignedIn, isDemo: auth.isDemo, userId: auth.userId);
});

class AuthState {
  Object get _fields => (
        isSignedIn,
        isDemo,
        needsSetup,
        email,
        displayName,
        userId,
        needsPasswordReset,
        accountCreatedAt
      );

  @override
  bool operator ==(Object other) =>
      other is AuthState && other._fields == _fields;

  @override
  int get hashCode => _fields.hashCode;

  const AuthState._({
    required this.isSignedIn,
    required this.isDemo,
    required this.needsSetup,
    required this.email,
    required this.userId,
    required this.needsPasswordReset,
    this.accountCreatedAt,
    this.displayName,
  });

  final bool isSignedIn;
  final bool isDemo;
  final bool needsSetup;
  final String? email;

  /// The full name from the user metadata. Null if the user has none.
  final String? displayName;

  /// The Supabase user id. Null when signed out and in demo mode.
  final String? userId;
  final bool needsPasswordReset;

  /// When the account was made. Null when signed out and in demo mode.
  final DateTime? accountCreatedAt;

  const AuthState.signedIn({
    required bool isDemo,
    String? email,
    String? displayName,
    String? userId,
    DateTime? accountCreatedAt,
    bool needsPasswordReset = false,
  }) : this._(
          isSignedIn: true,
          isDemo: isDemo,
          needsSetup: false,
          email: email,
          displayName: displayName,
          userId: userId,
          accountCreatedAt: accountCreatedAt,
          needsPasswordReset: needsPasswordReset,
        );

  const AuthState.signedOut({required bool needsSetup})
      : this._(
          isSignedIn: false,
          isDemo: false,
          needsSetup: needsSetup,
          email: null,
          userId: null,
          needsPasswordReset: false,
        );
}
