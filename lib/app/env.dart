import 'package:flutter/foundation.dart' show kReleaseMode;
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
    this.termsUrl = defaultTermsUrl,
  });

  /// Apple's standard license agreement. The app uses it as its terms of
  /// use unless TERMS_URL names a custom page.
  static const String defaultTermsUrl =
      'https://www.apple.com/legal/internet-services/itunes/dev/stdeula/';

  /// The owner must replace this placeholder with the real invite domain.
  static const String defaultInviteBaseUrl = 'https://example.invalid/add/';

  final String supabaseUrl;
  final String supabaseAnonKey;
  final bool demoMode;

  /// The start of an invite link. The username follows it.
  final String inviteBaseUrl;

  /// The public privacy policy page (PRIVACY_POLICY_URL). There is no
  /// default: a release build without it does not start (see
  /// [isReleaseConfigComplete]), because App Review requires the link.
  final String privacyPolicyUrl;

  /// The public terms of use page (TERMS_URL). Default: [defaultTermsUrl].
  final String termsUrl;

  bool get isSupabaseConfigured =>
      supabaseUrl.trim().isNotEmpty && supabaseAnonKey.trim().isNotEmpty;

  /// True if both legal links are set.
  bool get hasLegalLinks =>
      privacyPolicyUrl.trim().isNotEmpty && termsUrl.trim().isNotEmpty;

  /// The settings that a release build must have. A release build that
  /// misses one shows the setup screen ("can't start") instead of running
  /// without a privacy policy link (App Review guideline 5.1.1).
  List<String> missingReleaseConfig() => [
        if (!isSupabaseConfigured) 'SUPABASE_URL/SUPABASE_ANON_KEY',
        if (privacyPolicyUrl.trim().isEmpty) 'PRIVACY_POLICY_URL',
        if (termsUrl.trim().isEmpty) 'TERMS_URL',
      ];

  /// See [missingReleaseConfig]. In debug and profile builds only the
  /// Supabase settings are required.
  bool isReleaseConfigComplete({bool release = kReleaseMode}) =>
      release ? missingReleaseConfig().isEmpty : isSupabaseConfigured;

  /// Parses DEMO_MODE. Demo mode signs in a fake local user and skips the
  /// server, so it is a development switch only: a release build ignores
  /// it, even if `assets/env` or `--dart-define` turns it on.
  static bool demoModeFrom(String raw, {bool release = kReleaseMode}) =>
      !release && raw.toLowerCase().trim() == 'true';

  static Env fromSources({bool release = kReleaseMode}) {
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
    final demoMode = demoModeFrom(demoRaw, release: release);

    final inviteRaw =
        inviteDefine.isNotEmpty ? inviteDefine : dotenvGet('INVITE_BASE_URL');
    final inviteBaseUrl =
        inviteRaw.trim().isEmpty ? defaultInviteBaseUrl : inviteRaw.trim();

    final privacyPolicyUrl = (privacyDefine.isNotEmpty
            ? privacyDefine
            : dotenvGet('PRIVACY_POLICY_URL'))
        .trim();
    final termsRaw =
        (termsDefine.isNotEmpty ? termsDefine : dotenvGet('TERMS_URL')).trim();
    final termsUrl = termsRaw.isEmpty ? defaultTermsUrl : termsRaw;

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
