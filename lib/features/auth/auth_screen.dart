import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/errors.dart';
import '../../app/supabase.dart';
import '../../ui/app_scaffold.dart';
import '../../ui/components/info_banner.dart';
import '../../ui/components/legal_links.dart';
import '../../ui/spacing.dart';
import 'apple_sign_in.dart';
import 'apple_sign_in_button.dart';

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

  /// True while an email request or the Apple sign-in runs.
  bool get _locked => _busy || _appleBusy;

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

  Future<void> _run(Future<void> Function() fn) async {
    setState(() {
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
    setState(() => _submitted = true);

    final emailError = _validateEmail(_email.text);
    final passwordError = _validatePassword(_password.text);
    final confirmError = _validateConfirm(_confirm.text);
    if (emailError != null || passwordError != null || confirmError != null) {
      return;
    }

    final supabase = ref.read(supabaseProvider);
    final client = supabase.client;
    if (client == null) return;

    await _run(() async {
      final email = _email.text.trim();
      switch (_mode) {
        case _AuthMode.signIn:
          await client.auth.signInWithPassword(
            email: email,
            password: _password.text,
          );
          // Don't prompt to save; user is (likely) using an existing credential.
          TextInput.finishAutofillContext(shouldSave: false);
          break;
        case _AuthMode.signUp:
          final response = await client.auth.signUp(
            email: email,
            password: _password.text,
            emailRedirectTo: _magicLinkRedirectTo(),
          );
          // If they typed a new password, allow iOS to offer saving it.
          TextInput.finishAutofillContext(shouldSave: true);
          // With email confirmation on, sign-up returns no session.
          if (response.session == null && mounted) {
            setState(() => _info =
                'We sent a link to $email. Open it on this phone to finish.');
          }
          break;
        case _AuthMode.magicLink:
          await client.auth.signInWithOtp(
            email: email,
            emailRedirectTo: _magicLinkRedirectTo(),
          );
          TextInput.finishAutofillContext(shouldSave: false);
          if (mounted) {
            setState(() => _info =
                'We sent a sign-in link to $email. Open it on this phone.');
          }
          break;
      }
    });
  }

  Future<void> _forgotPassword() async {
    setState(() => _submitted = true);
    final emailError = _validateEmail(_email.text);
    if (emailError != null) return;

    final supabase = ref.read(supabaseProvider);
    final client = supabase.client;
    if (client == null) return;

    await _run(() async {
      final email = _email.text.trim();
      await client.auth.resetPasswordForEmail(
        email,
        redirectTo: _passwordResetRedirectTo(),
      );
      if (mounted) {
        setState(() => _info = 'We sent a reset link to $email.');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final supabase = ref.watch(supabaseProvider);
    final client = supabase.client;
    final emailError = _submitted ? _validateEmail(_email.text) : null;
    final passwordError = _submitted ? _validatePassword(_password.text) : null;
    final confirmError = _submitted ? _validateConfirm(_confirm.text) : null;

    final passwordAutofillHints = _mode == _AuthMode.signUp
        ? const [AutofillHints.newPassword]
        : const [AutofillHints.password];

    final theme = Theme.of(context);
    final showApple =
        ref.watch(appleSignInAvailableProvider) && _mode != _AuthMode.magicLink;
    final title = switch (_mode) {
      _AuthMode.signUp => 'Create your account',
      _AuthMode.signIn => 'Welcome back',
      _AuthMode.magicLink => 'Sign in with a link',
    };

    void switchMode(_AuthMode mode) => setState(() {
          _mode = mode;
          _submitted = false;
          _error = null;
          _info = null;
        });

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
                      tooltip:
                          _obscurePassword ? 'Show password' : 'Hide password',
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
                    decoration: InputDecoration(
                      labelText: 'Confirm password',
                      errorText: confirmError,
                      suffixIcon: IconButton(
                        tooltip:
                            _obscureConfirm ? 'Show password' : 'Hide password',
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
            title: _mode == _AuthMode.signUp
                ? 'Couldn’t create your account'
                : 'Couldn’t sign you in',
            tone: InfoBannerTone.error,
            message: _error,
          ),
        ],
        if (_info != null) ...[
          Gap.h12,
          InfoBanner(
            title: 'Check your email',
            tone: InfoBannerTone.neutral,
            message: _info,
          ),
        ],
        Gap.h16,
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: _locked || client == null ? null : _submit,
          child: _busy
              ? const SizedBox(
                  height: 18,
                  width: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(_mode.cta),
        ),
        Gap.h8,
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
        const LegalLinks(),
      ],
    );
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
