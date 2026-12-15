/// Standalone entry point for the coach debug screen (screenshots).
///
/// ```sh
/// flutter run -t lib/coach/debug/main_coach_debug.dart \
///   --dart-define=COACH_PERSONA=busy_calendar --dart-define=COACH_DARK=true
/// ```
///
/// It needs no Supabase and no network. A release build shows nothing.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart';
import 'coach_debug_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (kReleaseMode) {
    runApp(const SizedBox.shrink());
    return;
  }
  const persona = String.fromEnvironment('COACH_PERSONA');
  const dark = bool.fromEnvironment('COACH_DARK');
  final prefs = await SharedPreferences.getInstance();
  runApp(
    ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: themeFor(AppThemeMode.slate, Brightness.light),
        darkTheme: themeFor(AppThemeMode.slate, Brightness.dark),
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        home: CoachDebugPage(
          initialPersonaKey: persona.isEmpty ? null : persona,
        ),
      ),
    ),
  );
}
