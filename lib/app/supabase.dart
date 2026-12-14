import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'env.dart';
import 'secure_auth_storage.dart';

final supabaseProvider =
    StateNotifierProvider<SupabaseController, SupabaseState>(
  (ref) => SupabaseController(),
);

class SupabaseState {
  const SupabaseState({
    required this.isInitialized,
    required this.isConfigured,
  });

  final bool isInitialized;
  final bool isConfigured;

  SupabaseClient? get client => isInitialized ? Supabase.instance.client : null;

  static const unconfigured = SupabaseState(
    isInitialized: false,
    isConfigured: false,
  );
}

class SupabaseController extends StateNotifier<SupabaseState> {
  SupabaseController() : super(SupabaseState.unconfigured);

  Future<void> initIfConfigured(Env env) async {
    if (!env.isReleaseConfigComplete()) {
      // Fail loudly: the app shows the setup screen ("can't start").
      debugPrint('Missing release config: ${env.missingReleaseConfig()}');
      state = const SupabaseState(isInitialized: false, isConfigured: false);
      return;
    }
    if (state.isInitialized) return;

    await Supabase.initialize(
      url: env.supabaseUrl,
      anonKey: env.supabaseAnonKey,
      // On mobile, configure the SDK to listen for auth deep links
      // (magic link sign-in, password reset). The SDK uses app_links internally.
      authOptions: kIsWeb
          ? const FlutterAuthClientOptions()
          : FlutterAuthClientOptions(
              authFlowType: AuthFlowType.pkce,
              // Keep the session and the PKCE verifier in the Keychain, not
              // in SharedPreferences, which goes into device backups.
              localStorage: SecureSessionStorage(
                persistSessionKey: sessionKeyForSupabaseUrl(env.supabaseUrl),
              ),
              pkceAsyncStorage: SecureGotrueAsyncStorage(),
            ),
    );
    state = const SupabaseState(isInitialized: true, isConfigured: true);
  }
}
