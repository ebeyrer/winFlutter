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

    test('a release build with DEMO_MODE=true in assets/env is not a demo',
        () {
      dotenv.loadFromString(envString: 'DEMO_MODE=true');
      expect(Env.fromSources(release: true).demoMode, isFalse);
      expect(Env.fromSources(release: false).demoMode, isTrue);
    });
  });

  group('Env.missingReleaseConfig', () {
    Env env({String privacy = ''}) => Env(
          supabaseUrl: 'https://x.supabase.co',
          supabaseAnonKey: 'anon',
          demoMode: false,
          privacyPolicyUrl: privacy,
        );

    test('a release build needs a privacy policy link', () {
      expect(env().missingReleaseConfig(), ['PRIVACY_POLICY_URL']);
      expect(env().isReleaseConfigComplete(release: true), isFalse);
      expect(env().isReleaseConfigComplete(release: false), isTrue);
    });

    test('a complete config starts', () {
      final complete = env(privacy: 'https://example.com/privacy');
      expect(complete.missingReleaseConfig(), isEmpty);
      expect(complete.isReleaseConfigComplete(release: true), isTrue);
    });
  });
}
