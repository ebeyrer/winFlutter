import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:win_flutter/app/env.dart';
import 'package:win_flutter/app/supabase.dart';
import 'package:win_flutter/app/theme.dart';
import 'package:win_flutter/features/auth/apple_sign_in.dart';
import 'package:win_flutter/features/auth/apple_sign_in_button.dart';
import 'package:win_flutter/features/auth/auth_screen.dart';
import 'package:win_flutter/features/onboarding/welcome_screen.dart';

/// A Supabase controller that reports an initialized client.
class _ReadySupabase extends SupabaseController {
  _ReadySupabase() {
    state = const SupabaseState(isInitialized: true, isConfigured: true);
  }
}

Env _env({required bool demoMode}) => Env(
      supabaseUrl: 'http://localhost',
      supabaseAnonKey: 'anon',
      demoMode: demoMode,
    );

/// A service with a fixed result for each tap.
AppleSignInService _fakeService({
  Object? appleError,
  List<String>? log,
}) =>
    AppleSignInService(
      requestCredential: ({required hashedNonce}) async {
        log?.add('apple');
        if (appleError != null) throw appleError;
        return const AppleCredential(
          identityToken: 'id',
          authorizationCode: 'code',
        );
      },
      signInWithIdToken: ({required idToken, required rawNonce}) async =>
          log?.add('supabase'),
      saveName: (_) async {},
      sendAuthorizationCode: (_) async {},
    );

Widget _app(
  Widget child, {
  List<Override> overrides = const [],
  ThemeMode themeMode = ThemeMode.light,
}) {
  final router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, __) => child),
      GoRoute(
        path: '/auth',
        builder: (_, state) =>
            Text('auth ${state.uri.queryParameters['mode']}'),
      ),
    ],
  );
  return ProviderScope(
    overrides: overrides,
    child: MaterialApp.router(
      theme: ThemeData(brightness: Brightness.light),
      darkTheme: ThemeData(brightness: Brightness.dark),
      themeMode: themeMode,
      routerConfig: router,
    ),
  );
}

List<Override> _available(AppleSignInService service) => [
      appleSignInAvailableProvider.overrideWithValue(true),
      appleSignInServiceProvider.overrideWithValue(service),
    ];

Finder get _appleButton => find.byType(SignInWithAppleButton);

void main() {
  // Widget tests must not change debugPrint. Unit tests reset the platform.
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  group('availability provider', () {
    ProviderContainer container({required bool demoMode}) {
      final c = ProviderContainer(
        overrides: [
          envProvider.overrideWithValue(_env(demoMode: demoMode)),
          supabaseProvider.overrideWith((ref) => _ReadySupabase()),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    test('true on iOS with a backend', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(
        container(demoMode: false).read(appleSignInAvailableProvider),
        isTrue,
      );
    });

    test('false in demo mode, also on iOS; no service', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final c = container(demoMode: true);
      expect(c.read(appleSignInAvailableProvider), isFalse);
      expect(c.read(appleSignInServiceProvider), isNull);
    });

    test('false on Android', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(
        container(demoMode: false).read(appleSignInAvailableProvider),
        isFalse,
      );
    });
  });

  group('welcome screen', () {
    testWidgets('demo mode on iOS hides the button', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await tester.pumpWidget(
        _app(
          WelcomeScreen(now: DateTime(2026, 12, 8)),
          overrides: [
            envProvider.overrideWithValue(_env(demoMode: true)),
            supabaseProvider.overrideWith((ref) => _ReadySupabase()),
          ],
        ),
      );
      expect(_appleButton, findsNothing);
      expect(find.text('Create account'), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a platform other than iOS hides the button', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await tester.pumpWidget(
        _app(
          WelcomeScreen(now: DateTime(2026, 12, 8)),
          overrides: [
            envProvider.overrideWithValue(_env(demoMode: false)),
            supabaseProvider.overrideWith((ref) => _ReadySupabase()),
          ],
        ),
      );
      expect(_appleButton, findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('the button is above "Create account" and has the same width',
        (tester) async {
      await tester.pumpWidget(
        _app(
          WelcomeScreen(now: DateTime(2026, 12, 8)),
          overrides: _available(_fakeService()),
        ),
      );
      expect(_appleButton, findsOneWidget);
      final apple = tester.getRect(_appleButton);
      final create =
          tester.getRect(find.widgetWithText(FilledButton, 'Create account'));
      expect(apple.bottom, lessThanOrEqualTo(create.top));
      expect(apple.width, create.width);
      expect(apple.height, kAuthButtonHeight);
      expect(find.text('I already have an account'), findsOneWidget);
    });

    testWidgets('black in light mode, white in dark mode', (tester) async {
      await tester.pumpWidget(
        _app(
          WelcomeScreen(now: DateTime(2026, 12, 8)),
          overrides: _available(_fakeService()),
        ),
      );
      expect(
        tester.widget<SignInWithAppleButton>(_appleButton).style,
        SignInWithAppleButtonStyle.black,
      );

      await tester.pumpWidget(
        _app(
          WelcomeScreen(now: DateTime(2026, 12, 8)),
          overrides: _available(_fakeService()),
          themeMode: ThemeMode.dark,
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<SignInWithAppleButton>(_appleButton).style,
        SignInWithAppleButtonStyle.white,
      );
    });
  });

  group('tap', () {
    testWidgets('a cancel shows nothing', (tester) async {
      final log = <String>[];
      await tester.pumpWidget(
        _app(
          const AppleSignInSection(),
          overrides: _available(
            _fakeService(
              log: log,
              appleError: const SignInWithAppleAuthorizationException(
                code: AuthorizationErrorCode.canceled,
                message: 'canceled',
              ),
            ),
          ),
        ),
      );
      await tester.tap(_appleButton);
      await tester.pumpAndSettle();
      expect(log, ['apple']);
      expect(find.text('Couldn’t sign you in'), findsNothing);
      expect(_appleButton, findsOneWidget);
    });

    testWidgets('a failure shows the calm message, not the raw error',
        (tester) async {
      await tester.pumpWidget(
        _app(
          const AppleSignInSection(),
          overrides: _available(
            _fakeService(
              appleError: const SignInWithAppleAuthorizationException(
                code: AuthorizationErrorCode.failed,
                message: 'ASAuthorizationErrorFailed 1004',
              ),
            ),
          ),
        ),
      );
      await tester.tap(_appleButton);
      await tester.pumpAndSettle();
      expect(find.text('Couldn’t sign you in'), findsOneWidget);
      expect(find.text(kAppleSignInFailedMessage), findsOneWidget);
      expect(find.textContaining('1004'), findsNothing);
    });

    testWidgets('a success calls Apple, then Supabase', (tester) async {
      final log = <String>[];
      await tester.pumpWidget(
        _app(
          const AppleSignInSection(),
          overrides: _available(_fakeService(log: log)),
        ),
      );
      await tester.tap(_appleButton);
      await tester.pumpAndSettle();
      expect(log, ['apple', 'supabase']);
      expect(find.text('Couldn’t sign you in'), findsNothing);
    });
  });

  group('auth screen', () {
    late SharedPreferences prefs;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    testWidgets('shows the button above the email form', (tester) async {
      await tester.pumpWidget(
        _app(
          const AuthScreen(mode: 'signin'),
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            ..._available(_fakeService()),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(_appleButton, findsOneWidget);
      expect(find.text('or use email'), findsOneWidget);
      final apple = tester.getRect(_appleButton);
      final email = tester.getRect(find.widgetWithText(TextField, 'Email'));
      expect(apple.bottom, lessThan(email.top));
    });

    testWidgets('without Apple, the email form has no change', (tester) async {
      await tester.pumpWidget(
        _app(
          const AuthScreen(mode: 'signin'),
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            appleSignInAvailableProvider.overrideWithValue(false),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(_appleButton, findsNothing);
      expect(find.text('or use email'), findsNothing);
      expect(find.widgetWithText(TextField, 'Email'), findsOneWidget);
    });
  });
}
