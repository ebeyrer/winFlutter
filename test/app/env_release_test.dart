import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/app/env.dart';

void main() {
  group('Env.demoModeFrom', () {
    test('debug and profile builds honour DEMO_MODE=true', () {
      expect(Env.demoModeFrom('true', release: false), isTrue);
      expect(Env.demoModeFrom(' TRUE ', release: false), isTrue);
    });

    test('anything but true is off', () {
      expect(Env.demoModeFrom('', release: false), isFalse);
      expect(Env.demoModeFrom('false', release: false), isFalse);
      expect(Env.demoModeFrom('yes', release: false), isFalse);
    });

    test('a release build ignores DEMO_MODE', () {
      expect(Env.demoModeFrom('true', release: true), isFalse);
    });
  });

  group('Env.fromSources', () {
    tearDown(dotenv.clean);

    test('a release build with DEMO_MODE=true in assets/env is not a demo', () {
      dotenv.loadFromString(envString: 'DEMO_MODE=true');
      expect(Env.fromSources(release: true).demoMode, isFalse);
      expect(Env.fromSources(release: false).demoMode, isTrue);
    });
  });

  group('Env.missingReleaseConfig', () {
    Env env({String privacy = '', String invite = ''}) => Env(
          supabaseUrl: 'https://x.supabase.co',
          supabaseAnonKey: 'anon',
          demoMode: false,
          privacyPolicyUrl: privacy,
          inviteBaseUrl: invite,
        );

    test('a release build needs a privacy policy link', () {
      final noPrivacy = env(invite: 'https://wintheyear.example/add/');
      expect(noPrivacy.missingReleaseConfig(), ['PRIVACY_POLICY_URL']);
      expect(noPrivacy.isReleaseConfigComplete(release: true), isFalse);
      expect(noPrivacy.isReleaseConfigComplete(release: false), isTrue);
    });

    test('a release build needs a real invite base', () {
      final noInvite = env(privacy: 'https://example.com/privacy');
      expect(noInvite.missingReleaseConfig(), ['INVITE_BASE_URL']);
      expect(noInvite.isReleaseConfigComplete(release: true), isFalse);
      expect(noInvite.isReleaseConfigComplete(release: false), isTrue);

      final placeholder = env(
        privacy: 'https://example.com/privacy',
        invite: 'https://example.invalid/add/',
      );
      expect(placeholder.missingReleaseConfig(), ['INVITE_BASE_URL']);
    });

    test('a complete config starts', () {
      final complete = env(
        privacy: 'https://example.com/privacy',
        invite: 'https://wintheyear.example/add/',
      );
      expect(complete.missingReleaseConfig(), isEmpty);
      expect(complete.isReleaseConfigComplete(release: true), isTrue);
    });
  });

  group('INVITE_BASE_URL from sources', () {
    tearDown(dotenv.clean);

    test('debug builds fall back to the placeholder', () {
      dotenv.loadFromString(envString: 'SUPABASE_URL=https://x.supabase.co');
      expect(
        Env.fromSources(release: false).inviteBaseUrl,
        'https://example.invalid/add/',
      );
    });

    test('release builds have no fallback, so the app does not start', () {
      dotenv.loadFromString(
        envString: 'SUPABASE_URL=https://x.supabase.co\n'
            'SUPABASE_ANON_KEY=anon\n'
            'PRIVACY_POLICY_URL=https://example.com/privacy',
      );
      final env = Env.fromSources(release: true);
      expect(env.inviteBaseUrl, isEmpty);
      expect(env.missingReleaseConfig(), ['INVITE_BASE_URL']);
    });

    test('a set INVITE_BASE_URL is used as is', () {
      dotenv.loadFromString(
        envString: 'INVITE_BASE_URL= https://wintheyear.example/add/ ',
      );
      expect(
        Env.fromSources(release: true).inviteBaseUrl,
        'https://wintheyear.example/add/',
      );
    });
  });
}
