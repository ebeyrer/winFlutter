import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../ui/app_scaffold.dart';
import '../../ui/components/info_banner.dart';

/// Shown when the build has no backend configuration.
///
/// A release build must always have the configuration. If one does not, the
/// user sees a plain message and never the developer steps.
class SetupScreen extends StatelessWidget {
  const SetupScreen({super.key});

  @override
  Widget build(BuildContext context) {
    if (!kDebugMode) {
      return const AppScaffold(
        title: '',
        children: [
          InfoBanner(
            title: 'Win the Year can’t start',
            tone: InfoBannerTone.warning,
            message: 'Update the app from the App Store, then open it again.',
          ),
        ],
      );
    }
    return const AppScaffold(
      title: 'Setup required',
      children: [
        InfoBanner(
          title: 'Supabase isn’t configured yet',
          tone: InfoBannerTone.warning,
          message: 'To use real auth/data:\n'
              '- copy `assets/env.example` → `assets/env`\n'
              '- set `SUPABASE_URL` + `SUPABASE_ANON_KEY`',
        ),
      ],
    );
  }
}
