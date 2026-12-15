import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/auth_link_notice.dart';
import '../../app/errors.dart';
import '../../app/theme.dart';
import '../../ui/app_scaffold.dart';
import '../../ui/components/info_banner.dart';
import '../../ui/components/legal_links.dart';
import '../../ui/spacing.dart';
import 'apple_sign_in.dart';
import 'apple_sign_in_button.dart';
import 'email_auth_api.dart';

class AuthScreen extends ConsumerStatefulWidget {
  const AuthScreen({super.key, this.next, this.mode});

  /// `signup` opens the create-account form. Any other value opens sign-in.
  final String? mode;

  /// Safe relative path to return to after successful sign-in.
  /// Note: routing redirect logic is responsible for honoring this value.
  final String? next;

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  final _code = TextEditingController();

  final _emailFocus = FocusNode();
  final _passwordFocus = FocusNode();
  final _confirmFocus = FocusNode();

  late var _mode =
      widget.mode == 'signup' ? _AuthMode.signUp : _AuthMode.signIn;
  var _busy = false;
  var _appleBusy = false;
  String? _error;
  String? _info;
  bool _obscurePassword = true;
  bool _obscureConfirm = true;
  bool _submitted = false;

  /// True after "Forgot password?": only the email is checked then.
  bool _emailSubmitted = false;

  /// The message from an email link that did not sign the user in.
  AuthLinkNotice? _notice;

  /// Set after a sign-up that needs email confirmation. The screen then
  /// offers the 6-digit code and "Resend email" instead of the form.
  String? _sentTo;
  bool _codeSubmitted = false;

  /// Seconds until "Resend email" works again.
  int _resendSecondsLeft = 0;
  Timer? _resendTimer;

  static const resendCooldownSeconds = 60;

  /// True while an email request or the Apple sign-in runs.
  bool get _locked => _busy || _appleBusy;

  @override
  void initState() {
    super.initState();
    final notice = ref.read(authLinkNoticeProvider);
    if (notice != null) {
      _notice = notice;
      _mode = _AuthMode.signIn;
      final email = pendingSignupEmail(ref.read(sharedPreferencesProvider));
      if (email != null) _email.text = email;
      // Show it once. Clearing it also releases the router redirect.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref.read(authLinkNoticeProvider.notifier).state = null;
      });
    }
  }

  String _passwordResetRedirectTo() {
    // On web, default routing uses hash URLs unless explicitly configured
    // otherwise. Use a hash-based redirect so it works on static hosting.
    if (kIsWeb) return '${Uri.base.origin}/#/auth/recovery';
    // Mobile deep link scheme (also needs to be added to Supabase Redirect URLs).
    return 'winflutter://auth-callback';
  }

  String? _magicLinkRedirectTo() {
    // On web, Supabase handles the redirect automatically via the site URL.
    if (kIsWeb) return null;
    // Mobile deep link scheme (also needs to be added to Supabase Redirect URLs).
    return 'winflutter://auth-callback';
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    _code.dispose();
    _resendTimer?.cancel();
    _emailFocus.dispose();
    _passwordFocus.dispose();
    _confirmFocus.dispose();
    super.dispose();
  }

  String? _validateEmail(String raw) {
    final email = raw.trim();
    if (email.isEmpty) return 'Email is required.';
    if (!email.contains('@')) return 'Enter a valid email.';
    return null;
  }

  String? _validatePassword(String raw) {
    if (_mode == _AuthMode.magicLink) return null;
    if (raw.isEmpty) return 'Password is required.';
    if (_mode == _AuthMode.signUp && raw.length < 8) {
      return 'Use at least 8 characters.';
    }
    return null;
  }

  String? _validateConfirm(String raw) {
    if (_mode != _AuthMode.signUp) return null;
    if (raw.isEmpty) return 'Confirm your password.';
    if (raw != _password.text) return 'Passwords do not match.';
    return null;
  }

  String? _validateCode(String raw) {
    final code = raw.trim();
    if (code.isEmpty) return 'Enter the code from the email.';
    if (code.length != 6) return 'The code has 6 digits.';
    return null;
  }

  void _startResendCooldown() {
    _resendTimer?.cancel();
    setState(() => _resendSecondsLeft = resendCooldownSeconds);
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() => _resendSecondsLeft--);
      if (_resendSecondsLeft <= 0) timer.cancel();
    });
  }

  Future<void> _run(Future<void> Function() fn) async {
    setState(() {
      _notice = null;
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      await fn();
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    // A second tap before the rebuild must not send a second request.
    if (_locked) return;
    setState(() {
      _submitted = true;
      _emailSubmitted = false;
    });

    final emailError = _validateEmail(_email.text);
    final passwordError = _validatePassword(_password.text);
    final confirmError = _validateConfirm(_confirm.text);
    if (emailError != null || passwordError != null || confirmError != null) {
      return;
    }

    final api = ref.read(emailAuthApiProvider);
    if (api == null) return;
    final prefs = ref.read(sharedPreferencesProvider);

    await _run(() async {
      final email = _email.text.trim();
      switch (_mode) {
        case _AuthMode.signIn:
          await api.signInWithPassword(
            email: email,
            password: _password.text,
          );
          // Don't prompt to save; user is (likely) using an existing credential.
          TextInput.finishAutofillContext(shouldSave: false);
          unawaited(clearPendingSignupEmail(prefs));
          break;
        case _AuthMode.signUp:
          final hasSession = await api.signUp(
            email: email,
            password: _password.text,
            redirectTo: _magicLinkRedirectTo(),
          );
          // If they typed a new password, allow iOS to offer saving it.
          TextInput.finishAutofillContext(shouldSave: true);
          // With email confirmation on, sign-up returns no session. The
          // email has a link and a 6-digit code: the code works on any
          // device, the link may not (PKCE).
          if (!hasSession && mounted) {
            unawaited(rememberPendingSignupEmail(prefs, email));
            setState(() {
              _sentTo = email;
              _code.clear();
              _codeSubmitted = false;
            });
            _startResendCooldown();
          }
          break;
        case _AuthMode.magicLink:
          await api.sendMagicLink(
            email: email,
            redirectTo: _magicLinkRedirectTo(),
          );
          TextInput.finishAutofillContext(shouldSave: false);
          if (mounted) {
            setState(
              () => _info =
                  'We sent a sign-in link to $email. Open it on this device.',
            );
          }
          break;
      }
    });
  }

  Future<void> _verifyCode() async {
    if (_locked) return;
    final email = _sentTo;
    if (email == null) return;
    setState(() => _codeSubmitted = true);
    if (_validateCode(_code.text) != null) return;

    final api = ref.read(emailAuthApiProvider);
    if (api == null) return;
    final prefs = ref.read(sharedPreferencesProvider);

    await _run(() async {
      await api.verifySignupCode(email: email, code: _code.text.trim());
      // A session starts now; the router moves on.
      unawaited(clearPendingSignupEmail(prefs));
    });
  }

  Future<void> _resend() async {
    if (_locked || _resendSecondsLeft > 0) return;
    final email = _sentTo;
    if (email == null) return;

    final api = ref.read(emailAuthApiProvider);
    if (api == null) return;

    await _run(() async {
      await api.resendSignup(email: email, redirectTo: _magicLinkRedirectTo());
      if (!mounted) return;
      setState(() => _info = 'We sent a new email to $email.');
      _startResendCooldown();
    });
  }

  void _useDifferentEmail() {
    _resendTimer?.cancel();
    setState(() {
      _sentTo = null;
      _resendSecondsLeft = 0;
      _code.clear();
      _codeSubmitted = false;
      _submitted = false;
      _error = null;
      _info = null;
    });
  }

  Future<void> _forgotPassword() async {
    if (_locked) return;
    // Only the email matters here. The password field must not show
    // "Password is required." next to "Check your email".
    setState(() {
      _submitted = false;
      _emailSubmitted = true;
    });
    final emailError = _validateEmail(_email.text);
    if (emailError != null) return;

    final api = ref.read(emailAuthApiProvider);
    if (api == null) return;

    await _run(() async {
      final email = _email.text.trim();
      await api.resetPassword(
        email: email,
        redirectTo: _passwordResetRedirectTo(),
      );
      if (mounted) {
        setState(() => _info = 'We sent a reset link to $email.');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final client = ref.watch(emailAuthApiProvider);
    final emailError =
        (_submitted || _emailSubmitted) ? _validateEmail(_email.text) : null;
    final passwordError = _submitted ? _validatePassword(_password.text) : null;
    final confirmError = _submitted ? _validateConfirm(_confirm.text) : null;

    final passwordAutofillHints = _mode == _AuthMode.signUp
        ? const [AutofillHints.newPassword]
        : const [AutofillHints.password];

    final theme = Theme.of(context);
    final sentTo = _mode == _AuthMode.signUp ? _sentTo : null;
    final codeSent = sentTo != null;
    final showApple = ref.watch(appleSignInAvailableProvider) &&
        _mode != _AuthMode.magicLink &&
        !codeSent;
    final title = switch (_mode) {
      _AuthMode.signUp when codeSent => 'Confirm your email',
      _AuthMode.signUp => 'Create your account',
      _AuthMode.signIn => 'Welcome back',
      _AuthMode.magicLink => 'Sign in with a link',
    };

    void switchMode(_AuthMode mode) => setState(() {
          _mode = mode;
          _submitted = false;
          _emailSubmitted = false;
          _error = null;
          _info = null;
        });

    final notice = _notice;

    return AppScaffold(
      title: '',
      children: [
        Text(
          'Win the Year',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        Gap.h24,
        Text(
          title,
          style: theme.textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        Gap.h24,
        if (notice != null) ...[
          InfoBanner(
            title: notice.title,
            tone: notice.success
                ? InfoBannerTone.success
                : InfoBannerTone.neutral,
            message: notice.message,
            liveRegion: true,
          ),
          Gap.h16,
        ],
        if (codeSent)
          ..._buildCodeStep(sentTo)
        else ...[
          if (showApple) ...[
            AppleSignInSection(
              enabled: !_busy,
              onBusyChanged: (busy) => setState(() => _appleBusy = busy),
            ),
            Gap.h16,
            const _OrDivider(),
            Gap.h16,
          ],
          AutofillGroup(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _email,
                  focusNode: _emailFocus,
                  enabled: !_locked,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: _mode == _AuthMode.magicLink
                      ? TextInputAction.done
                      : TextInputAction.next,
                  autofillHints: const [AutofillHints.email],
                  decoration: InputDecoration(
                    labelText: 'Email',
                    errorText: emailError,
                  ),
                  onSubmitted: (_) {
                    if (_locked) return;
                    if (_mode == _AuthMode.magicLink) {
                      _submit();
                      return;
                    }
                    _passwordFocus.requestFocus();
                  },
                ),
                Gap.h12,
                if (_mode != _AuthMode.magicLink) ...[
                  TextField(
                    controller: _password,
                    focusNode: _passwordFocus,
                    enabled: !_locked,
                    keyboardType: TextInputType.visiblePassword,
                    textInputAction: _mode == _AuthMode.signUp
                        ? TextInputAction.next
                        : TextInputAction.done,
                    enableSuggestions: false,
                    autocorrect: false,
                    smartDashesType: SmartDashesType.disabled,
                    smartQuotesType: SmartQuotesType.disabled,
                    obscureText: _obscurePassword,
                    autofillHints: passwordAutofillHints,
                    decoration: InputDecoration(
                      labelText: 'Password',
                      errorText: passwordError,
                      helperText: _mode == _AuthMode.signUp
                          ? 'At least 8 characters.'
                          : null,
                      suffixIcon: IconButton(
                        tooltip: _obscurePassword
                            ? 'Show password'
                            : 'Hide password',
                        onPressed: _locked
                            ? null
                            : () => setState(
                                  () => _obscurePassword = !_obscurePassword,
                                ),
                        icon: Icon(
                          _obscurePassword
                              ? Icons.visibility
                              : Icons.visibility_off,
                        ),
                      ),
                    ),
                    onSubmitted: (_) {
                      if (_locked) return;
                      if (_mode == _AuthMode.signUp) {
                        _confirmFocus.requestFocus();
                      } else {
                        _submit();
                      }
                    },
                  ),
                  Gap.h12,
                  if (_mode == _AuthMode.signUp)
                    TextField(
                      controller: _confirm,
                      focusNode: _confirmFocus,
                      enabled: !_locked,
                      keyboardType: TextInputType.visiblePassword,
                      textInputAction: TextInputAction.done,
                      enableSuggestions: false,
                      autocorrect: false,
                      smartDashesType: SmartDashesType.disabled,
                      smartQuotesType: SmartQuotesType.disabled,
                      obscureText: _obscureConfirm,
                      autofillHints: const [AutofillHints.newPassword],
                      decoration: InputDecoration(
                        labelText: 'Confirm password',
                        errorText: confirmError,
                        suffixIcon: IconButton(
                          tooltip: _obscureConfirm
                              ? 'Show password'
                              : 'Hide password',
                          onPressed: _locked
                              ? null
                              : () => setState(
                                    () => _obscureConfirm = !_obscureConfirm,
                                  ),
                          icon: Icon(
                            _obscureConfirm
                                ? Icons.visibility
                                : Icons.visibility_off,
                          ),
                        ),
                      ),
                      onSubmitted: (_) {
                        if (_locked) return;
                        _submit();
                      },
                    ),
                ],
              ],
            ),
          ),
          if (_mode == _AuthMode.signIn)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _locked || client == null ? null : _forgotPassword,
                child: const Text('Forgot password?'),
              ),
            ),
        ],
        if (client == null) ...[
          Gap.h12,
          const InfoBanner(
            title: 'Can’t connect right now',
            tone: InfoBannerTone.warning,
            message: 'Check your connection, then try again.',
          ),
        ],
        if (_error != null) ...[
          Gap.h12,
          InfoBanner(
            title: codeSent
                ? 'Couldn’t confirm your email'
                : _mode == _AuthMode.signUp
                    ? 'Couldn’t create your account'
                    : 'Couldn’t sign you in',
            tone: InfoBannerTone.error,
            message: _error,
            liveRegion: true,
          ),
        ],
        if (_info != null) ...[
          Gap.h12,
          InfoBanner(
            title: 'Check your email',
            tone: InfoBannerTone.neutral,
            message: _info,
            liveRegion: true,
          ),
        ],
        Gap.h16,
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: _locked || client == null
              ? null
              : (codeSent ? _verifyCode : _submit),
          child: _busy
              ? Semantics(
                  label: codeSent ? 'Checking the code' : 'Please wait',
                  child: const SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              : Text(codeSent ? 'Verify code' : _mode.cta),
        ),
        Gap.h8,
        if (codeSent) ...[
          TextButton(
            onPressed: _locked || client == null || _resendSecondsLeft > 0
                ? null
                : _resend,
            child: Text(
              _resendSecondsLeft > 0
                  ? 'Resend email in $_resendSecondsLeft s'
                  : 'Resend email',
            ),
          ),
          TextButton(
            onPressed: _locked ? null : _useDifferentEmail,
            child: const Text('Use a different email'),
          ),
        ],
        if (_mode == _AuthMode.signIn)
          TextButton(
            onPressed: _locked ? null : () => switchMode(_AuthMode.magicLink),
            child: const Text('Email me a sign-in link instead'),
          )
        else if (_mode == _AuthMode.magicLink)
          TextButton(
            onPressed: _locked ? null : () => switchMode(_AuthMode.signIn),
            child: const Text('Use a password instead'),
          ),
        TextButton(
          onPressed: _locked
              ? null
              : () => switchMode(
                    _mode == _AuthMode.signUp
                        ? _AuthMode.signIn
                        : _AuthMode.signUp,
                  ),
          child: Text(
            _mode == _AuthMode.signUp
                ? 'I already have an account'
                : 'Create an account',
          ),
        ),
        Gap.h16,
        const LegalLinks(
          agreement: 'By continuing, you agree to the Terms of use and the Privacy policy.',
        ),
      ],
    );
  }
}

extension on _AuthScreenState {
  /// After a sign-up that needs confirmation: the 6-digit code from the
  /// email. It works on any device, unlike the link.
  List<Widget> _buildCodeStep(String email) {
    final codeError = _codeSubmitted ? _validateCode(_code.text) : null;
    return [
      InfoBanner(
        title: 'Check your email',
        tone: InfoBannerTone.neutral,
        message: 'We sent a link and a 6-digit code to $email. Open the '
            'link on any device, or enter the code here.',
        liveRegion: true,
      ),
      Gap.h16,
      TextField(
        key: const Key('auth_code_field'),
        controller: _code,
        enabled: !_locked,
        autofocus: true,
        keyboardType: TextInputType.number,
        textInputAction: TextInputAction.done,
        autofillHints: const [AutofillHints.oneTimeCode],
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(6),
        ],
        decoration: InputDecoration(
          labelText: 'Enter the 6-digit code',
          errorText: codeError,
        ),
        onSubmitted: (_) {
          if (_locked) return;
          _verifyCode();
        },
      ),
    ];
  }
}

/// A thin line with "or" between the Apple button and the email form.
class _OrDivider extends StatelessWidget {
  const _OrDivider();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        const Expanded(child: Divider()),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.s12),
          child: Text(
            'or use email',
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const Expanded(child: Divider()),
      ],
    );
  }
}

enum _AuthMode { signIn, signUp, magicLink }

extension on _AuthMode {
  String get cta => switch (this) {
        _AuthMode.signIn => 'Sign in',
        _AuthMode.signUp => 'Create account',
        _AuthMode.magicLink => 'Email me a link',
      };
}
