import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/app/auth_link_notice.dart';
import 'package:win_flutter/ui/components/info_banner.dart';
import 'package:win_flutter/app/theme.dart';
import 'package:win_flutter/features/auth/apple_sign_in.dart';
import 'package:win_flutter/features/auth/auth_screen.dart';
import 'package:win_flutter/features/auth/email_auth_api.dart';

class _FakeApi implements EmailAuthApi {
  final calls = <String>[];

  /// When set, sign-up waits for it, so a test can tap twice in flight.
  Completer<void>? signUpGate;

  @override
  Future<void> signInWithPassword({
    required String email,
    required String password,
  }) async =>
      calls.add('signIn $email');

  @override
  Future<bool> signUp({
    required String email,
    required String password,
    String? redirectTo,
  }) async {
    calls.add('signUp $email');
    await signUpGate?.future;
    return false;
  }

  @override
  Future<void> resendSignup({required String email, String? redirectTo}) async =>
      calls.add('resend $email');

  @override
  Future<void> verifySignupCode({
    required String email,
    required String code,
  }) async =>
      calls.add('verify $email $code');

  @override
  Future<void> sendMagicLink({
    required String email,
    String? redirectTo,
  }) async =>
      calls.add('magic $email');

  @override
  Future<void> resetPassword({
    required String email,
    String? redirectTo,
  }) async =>
      calls.add('reset $email');
}

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  required _FakeApi api,
  required SharedPreferences prefs,
  String mode = 'signin',
  AuthLinkNotice? notice,
}) async {
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      appleSignInAvailableProvider.overrideWithValue(false),
      emailAuthApiProvider.overrideWithValue(api),
    ],
  );
  addTearDown(container.dispose);
  if (notice != null) {
    container.read(authLinkNoticeProvider.notifier).state = notice;
  }
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: AuthScreen(mode: mode)),
    ),
  );
  await tester.pump();
  return container;
}

Finder _field(String label) => find.widgetWithText(TextField, label);

Future<void> _fillSignUp(WidgetTester tester) async {
  await tester.enterText(_field('Email'), 'dana@example.com');
  await tester.enterText(_field('Password'), 'longpassword');
  await tester.enterText(_field('Confirm password'), 'longpassword');
}

void main() {
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  group('sign-up', () {
    testWidgets('a double tap on Create account sends one request',
        (tester) async {
      final api = _FakeApi()..signUpGate = Completer<void>();
      await _pump(tester, api: api, prefs: prefs, mode: 'signup');
      await _fillSignUp(tester);

      final button = find.widgetWithText(FilledButton, 'Create account');
      await tester.tap(button);
      await tester.tap(button, warnIfMissed: false);
      await tester.pump();
      expect(api.calls, ['signUp dana@example.com']);

      // In flight, the button is disabled.
      final filled = tester.widget<FilledButton>(find.byType(FilledButton));
      expect(filled.onPressed, isNull);

      api.signUpGate!.complete();
      await tester.pump();
      await tester.pump();
      expect(api.calls, ['signUp dana@example.com']);
      // After success, Create account is gone: the code step replaces it.
      expect(find.text('Create account'), findsNothing);
      expect(find.text('Verify code'), findsOneWidget);
    });

    testWidgets('after sign-up, the 6-digit code confirms the account',
        (tester) async {
      final api = _FakeApi();
      await _pump(tester, api: api, prefs: prefs, mode: 'signup');
      await _fillSignUp(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Create account'));
      await tester.pump();

      expect(find.text('Confirm your email'), findsOneWidget);
      expect(find.textContaining('6-digit code to dana@example.com'),
          findsOneWidget,);
      expect(pendingSignupEmail(prefs), 'dana@example.com');

      // A short code is an error, and sends nothing.
      await tester.enterText(find.byKey(const Key('auth_code_field')), '123');
      await tester.tap(find.widgetWithText(FilledButton, 'Verify code'));
      await tester.pump();
      expect(find.text('The code has 6 digits.'), findsOneWidget);
      expect(api.calls.where((c) => c.startsWith('verify')), isEmpty);

      await tester.enterText(
        find.byKey(const Key('auth_code_field')),
        '123456',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Verify code'));
      await tester.pump();
      expect(api.calls.last, 'verify dana@example.com 123456');
    });

    testWidgets('Resend email waits 60 seconds', (tester) async {
      final api = _FakeApi();
      await _pump(tester, api: api, prefs: prefs, mode: 'signup');
      await _fillSignUp(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Create account'));
      await tester.pump();

      Finder resend() => find.byWidgetPredicate(
            (w) =>
                w is TextButton &&
                w.child is Text &&
                (w.child! as Text).data!.startsWith('Resend email'),
          );
      expect(find.text('Resend email in 60 s'), findsOneWidget);
      expect(tester.widget<TextButton>(resend()).onPressed, isNull);

      await tester.pump(const Duration(seconds: 30));
      expect(find.text('Resend email in 30 s'), findsOneWidget);

      await tester.pump(const Duration(seconds: 30));
      expect(find.text('Resend email'), findsOneWidget);
      await tester.tap(resend());
      await tester.pump();
      expect(api.calls.last, 'resend dana@example.com');
      // The cooldown starts again.
      expect(find.text('Resend email in 60 s'), findsOneWidget);
      // Let the timer end before the test does.
      await tester.pump(const Duration(seconds: 61));
    });
  });

  group('sign-in', () {
    testWidgets('Forgot password checks only the email', (tester) async {
      final api = _FakeApi();
      await _pump(tester, api: api, prefs: prefs);
      await tester.enterText(_field('Email'), 'dana@example.com');
      await tester.tap(find.text('Forgot password?'));
      await tester.pump();

      expect(api.calls, ['reset dana@example.com']);
      expect(find.text('Check your email'), findsOneWidget);
      expect(find.text('Password is required.'), findsNothing);
    });

    testWidgets('the info and error banners are live regions', (tester) async {
      final handle = tester.ensureSemantics();
      final api = _FakeApi();
      await _pump(tester, api: api, prefs: prefs);
      await tester.enterText(_field('Email'), 'dana@example.com');
      await tester.tap(find.text('Forgot password?'));
      await tester.pump();

      final node = tester.getSemantics(
        find
            .ancestor(
              of: find.text('Check your email'),
              matching: find.byType(Semantics),
            )
            .first,
      );
      expect(node.flagsCollection.isLiveRegion, isTrue);
      handle.dispose();
    });

    testWidgets('the password field uses the right autofill hint',
        (tester) async {
      await _pump(tester, api: _FakeApi(), prefs: prefs);
      expect(
        tester.widget<TextField>(_field('Password')).autofillHints,
        [AutofillHints.password],
      );
      expect(
        tester.widget<TextField>(_field('Email')).autofillHints,
        [AutofillHints.email],
      );
    });
  });

  group('email link notice', () {
    testWidgets('shows "Email confirmed" with the email prefilled',
        (tester) async {
      await rememberPendingSignupEmail(prefs, 'dana@example.com');
      final container = await _pump(
        tester,
        api: _FakeApi(),
        prefs: prefs,
        mode: 'signup',
        notice: AuthLinkNotice.emailConfirmed,
      );

      expect(find.text('Email confirmed'), findsOneWidget);
      expect(find.text('Sign in to continue.'), findsOneWidget);
      // The notice opens sign-in, not sign-up.
      expect(find.text('Welcome back'), findsOneWidget);
      expect(
        tester.widget<TextField>(_field('Email')).controller!.text,
        'dana@example.com',
      );
      // Shown once: the provider is clear, so the router lets go.
      expect(container.read(authLinkNoticeProvider), isNull);
    });

    testWidgets('a link that did not sign in shows no success check',
        (tester) async {
      await _pump(
        tester,
        api: _FakeApi(),
        prefs: prefs,
        mode: 'signin',
        notice: AuthLinkNotice.linkFailed,
      );

      expect(find.text('Sign in to finish'), findsOneWidget);
      final banner = tester.widget<InfoBanner>(find.byType(InfoBanner).first);
      expect(banner.tone, InfoBannerTone.neutral);
    });
  });

  group('authLinkNoticeFromUri', () {
    test('a code with no session means the email is confirmed', () {
      expect(
        authLinkNoticeFromUri(
          Uri.parse('https://app.example/?code=abc#/today'),
          hasSession: false,
        ),
        AuthLinkNotice.emailConfirmed,
      );
    });

    test('a code that signed the user in needs no notice', () {
      expect(
        authLinkNoticeFromUri(
          Uri.parse('https://app.example/?code=abc'),
          hasSession: true,
        ),
        isNull,
      );
    });

    test('an expired link in the fragment', () {
      expect(
        authLinkNoticeFromUri(
          Uri.parse(
            'https://app.example/#error=access_denied&error_code=otp_expired'
            '&error_description=Email+link+is+invalid+or+has+expired',
          ),
          hasSession: false,
        ),
        AuthLinkNotice.linkExpired,
      );
    });

    test('other errors', () {
      expect(
        authLinkNoticeFromUri(
          Uri.parse('https://app.example/?error=server_error'),
          hasSession: false,
        ),
        AuthLinkNotice.linkFailed,
      );
    });

    test('a plain launch and the recovery link need no notice', () {
      expect(
        authLinkNoticeFromUri(
          Uri.parse('https://app.example/#/today'),
          hasSession: false,
        ),
        isNull,
      );
      expect(
        authLinkNoticeFromUri(
          Uri.parse('https://app.example/?code=abc#/auth/recovery'),
          hasSession: false,
        ),
        isNull,
      );
    });
  });
}
