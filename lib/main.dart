import 'package:flutter/widgets.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app.dart';
import 'app/bootstrap.dart';
import 'app/crash_reporting.dart';
import 'app/env.dart';
import 'app/theme.dart';
import 'features/account/sign_out_service.dart';
import 'app/provider_retry.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Optional env loading from assets.
  // We skip this on Flutter Web because missing assets surface as noisy console
  // errors (404 + rejected promise). On web prefer `--dart-define`.
  if (!kIsWeb) {
    try {
      await dotenv.load(fileName: 'assets/env');
    } catch (_) {
      // Intentionally ignore (local env file is git-ignored).
    }
  }

  await runWithCrashReporting(Env.fromSources().sentryDsn, _start);
}

Future<void> _start() async {
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    observers: [liveProviderTracker],
    retry: noProviderRetry,
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
    ],
  );
  await bootstrap(container);
  runApp(
      UncontrolledProviderScope(container: container, child: const AppRoot()),);
}
