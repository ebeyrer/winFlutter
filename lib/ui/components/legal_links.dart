import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/env.dart';

/// "Privacy policy · Terms of use" links (App Review guideline 5.1.1).
///
/// Shown on the sign-in screens. A link with no URL is left out.
///
/// [agreement] is a sentence shown above the links, such as "By continuing,
/// you agree to the Terms of use." It is left out when there are no links.
class LegalLinks extends ConsumerWidget {
  const LegalLinks({super.key, this.agreement});

  final String? agreement;

  Future<void> _open(BuildContext context, String url) async {
    final uri = Uri.tryParse(url);
    final opened = uri != null &&
        await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Couldn’t open the page. Try again.')),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final env = ref.watch(envProvider);
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final links = <Widget>[
      if (env.privacyPolicyUrl.trim().isNotEmpty)
        TextButton(
          key: const Key('legal_privacy_link'),
          onPressed: () => _open(context, env.privacyPolicyUrl.trim()),
          child: Text('Privacy policy', style: style),
        ),
      if (env.termsUrl.trim().isNotEmpty)
        TextButton(
          key: const Key('legal_terms_link'),
          onPressed: () => _open(context, env.termsUrl.trim()),
          child: Text('Terms of use', style: style),
        ),
    ];
    if (links.isEmpty) return const SizedBox.shrink();
    final wrap = Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (var i = 0; i < links.length; i++) ...[
          if (i > 0) Text('·', style: style),
          links[i],
        ],
      ],
    );
    final text = agreement;
    if (text == null) return wrap;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(text, style: style, textAlign: TextAlign.center),
        wrap,
      ],
    );
  }
}
