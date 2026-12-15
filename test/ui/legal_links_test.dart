import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/app/env.dart';
import 'package:win_flutter/ui/components/legal_links.dart';

Future<void> _pump(WidgetTester tester, Env env, {String? agreement}) {
  return tester.pumpWidget(
    ProviderScope(
      overrides: [envProvider.overrideWithValue(env)],
      child: MaterialApp(
        home: Scaffold(body: LegalLinks(agreement: agreement)),
      ),
    ),
  );
}

void main() {
  testWidgets('shows the agreement above both links', (tester) async {
    await _pump(
      tester,
      Env(
        supabaseUrl: '',
        supabaseAnonKey: '',
        demoMode: true,
        privacyPolicyUrl: 'https://example.test/privacy/',
        termsUrl: 'https://example.test/terms/',
      ),
      agreement: 'By continuing, you agree.',
    );
    expect(find.text('By continuing, you agree.'), findsOneWidget);
    expect(find.byKey(const Key('legal_privacy_link')), findsOneWidget);
    expect(find.byKey(const Key('legal_terms_link')), findsOneWidget);
  });

  testWidgets('shows no agreement when there is nothing to link',
      (tester) async {
    await _pump(
      tester,
      Env(
        supabaseUrl: '',
        supabaseAnonKey: '',
        demoMode: true,
        termsUrl: '',
      ),
      agreement: 'By continuing, you agree.',
    );
    expect(find.text('By continuing, you agree.'), findsNothing);
  });
}
