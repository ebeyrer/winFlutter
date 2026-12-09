import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final envProvider = Provider<Env>((ref) => Env.fromSources());

class Env {
  Env({
    required this.supabaseUrl,
    required this.supabaseAnonKey,
    required this.demoMode,
    this.inviteBaseUrl = defaultInviteBaseUrl,
    this.privacyPolicyUrl = '',
    this.termsUrl = '',
  });

  /// The owner must replace this placeholder with the real invite domain.
  static const String defaultInviteBaseUrl = 'https://example.invalid/add/';

  final String supabaseUrl;
  final String supabaseAnonKey;
  final bool demoMode;

  /// The start of an invite link. The username follows it.
  final String inviteBaseUrl;

  /// The public privacy policy page. Empty hides the link.
  final String privacyPolicyUrl;

  /// The public terms of use page. Empty hides the link.
  final String termsUrl;

  bool get isSupabaseConfigured =>
      supabaseUrl.trim().isNotEmpty && supabaseAnonKey.trim().isNotEmpty;

  static Env fromSources() {
    // Prefer compile-time defines, then dotenv.
    const urlDefine = String.fromEnvironment('SUPABASE_URL');
    const keyDefine = String.fromEnvironment('SUPABASE_ANON_KEY');
    const demoDefine = String.fromEnvironment('DEMO_MODE');
    const inviteDefine = String.fromEnvironment('INVITE_BASE_URL');
    const privacyDefine = String.fromEnvironment('PRIVACY_POLICY_URL');
    const termsDefine = String.fromEnvironment('TERMS_URL');

    String dotenvGet(String key) {
      try {
        return dotenv.maybeGet(key) ?? '';
      } catch (_) {
        // flutter_dotenv throws NotInitializedError if no dotenv file was loaded.
        return '';
      }
    }

    final supabaseUrl =
        urlDefine.isNotEmpty ? urlDefine : dotenvGet('SUPABASE_URL');
    final supabaseAnonKey =
        keyDefine.isNotEmpty ? keyDefine : dotenvGet('SUPABASE_ANON_KEY');

    final demoRaw = demoDefine.isNotEmpty
        ? demoDefine
        : (dotenvGet('DEMO_MODE').isEmpty ? 'false' : dotenvGet('DEMO_MODE'));
    final demoMode = demoRaw.toLowerCase().trim() == 'true';

    final inviteRaw =
        inviteDefine.isNotEmpty ? inviteDefine : dotenvGet('INVITE_BASE_URL');
    final inviteBaseUrl =
        inviteRaw.trim().isEmpty ? defaultInviteBaseUrl : inviteRaw.trim();

    final privacyPolicyUrl = (privacyDefine.isNotEmpty
            ? privacyDefine
            : dotenvGet('PRIVACY_POLICY_URL'))
        .trim();
    final termsUrl =
        (termsDefine.isNotEmpty ? termsDefine : dotenvGet('TERMS_URL')).trim();

    return Env(
      supabaseUrl: supabaseUrl,
      supabaseAnonKey: supabaseAnonKey,
      demoMode: demoMode,
      inviteBaseUrl: inviteBaseUrl,
      privacyPolicyUrl: privacyPolicyUrl,
      termsUrl: termsUrl,
    );
  }
}
