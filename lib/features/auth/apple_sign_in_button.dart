import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import '../../app/theme.dart';
import '../../ui/components/info_banner.dart';
import '../../ui/spacing.dart';
import 'apple_sign_in.dart';

/// The height of the primary buttons on the sign-in screens.
const double kAuthButtonHeight = 52;

/// "Sign in with Apple", with the error banner below it.
///
/// The widget shows nothing if [appleSignInAvailableProvider] is false
/// (not iOS, demo mode, or no backend). The button uses the official style
/// of Apple: black in light mode and white in dark mode.
///
/// When the sign-in completes, the auth state changes and the router opens
/// the next screen. A cancel shows nothing.
class AppleSignInSection extends ConsumerStatefulWidget {
  const AppleSignInSection({
    super.key,
    this.enabled = true,
    this.onBusyChanged,
    this.gapAfter = 0,
  });

  /// False while another sign-in method runs.
  final bool enabled;

  /// Tells the parent screen when the Apple sign-in starts and stops.
  final ValueChanged<bool>? onBusyChanged;

  /// The space below the section. The space shows only with the button.
  final double gapAfter;

  @override
  ConsumerState<AppleSignInSection> createState() => _AppleSignInSectionState();
}

class _AppleSignInSectionState extends ConsumerState<AppleSignInSection> {
  var _busy = false;
  String? _error;

  void _setBusy(bool value) {
    if (!mounted) return;
    setState(() => _busy = value);
    widget.onBusyChanged?.call(value);
  }

  Future<void> _signIn() async {
    final service = ref.read(appleSignInServiceProvider);
    if (service == null || _busy || !widget.enabled) return;
    setState(() => _error = null);
    _setBusy(true);
    try {
      await service.signIn();
    } on AppleSignInFailure catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = kAppleSignInFailedMessage);
    } finally {
      _setBusy(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(appleSignInAvailableProvider)) {
      return const SizedBox.shrink();
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    const radius = BorderRadius.all(Radius.circular(kRadiusSmall));

    final Widget button;
    if (_busy) {
      // Keep the size and the colors of the Apple button while it waits.
      button = Semantics(
        label: 'Signing in with Apple',
        child: Container(
          key: const Key('apple_sign_in_busy'),
          height: kAuthButtonHeight,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: dark ? Colors.white : Colors.black,
            borderRadius: radius,
          ),
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: dark ? Colors.black : Colors.white,
            ),
          ),
        ),
      );
    } else {
      button = Opacity(
        opacity: widget.enabled ? 1 : 0.5,
        child: SignInWithAppleButton(
          key: const Key('apple_sign_in_button'),
          height: kAuthButtonHeight,
          borderRadius: radius,
          style: dark
              ? SignInWithAppleButtonStyle.white
              : SignInWithAppleButtonStyle.black,
          onPressed: widget.enabled ? _signIn : null,
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        button,
        if (_error != null) ...[
          Gap.h12,
          InfoBanner(
            title: 'Couldn’t sign you in',
            tone: InfoBannerTone.error,
            message: _error,
          ),
        ],
        if (widget.gapAfter > 0) SizedBox(height: widget.gapAfter),
      ],
    );
  }
}
