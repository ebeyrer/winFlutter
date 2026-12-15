// Shared harness for the UI audit tests.
//
// The harness renders the full app (demo mode) on the iPhone sizes we ship
// to. It records layout overflows and, if UI_AUDIT_OUT is set, writes PNG
// screenshots with real fonts and icons.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/app/app.dart';
import 'package:win_flutter/app/env.dart';
import 'package:win_flutter/app/theme.dart';
import 'package:win_flutter/app/provider_retry.dart';

/// One iPhone screen size, in logical points.
class AuditDevice {
  const AuditDevice(this.name, this.size, this.top, this.bottom);

  final String name;
  final Size size;

  /// Safe area at the top (status bar or Dynamic Island).
  final double top;

  /// Safe area at the bottom (home indicator).
  final double bottom;
}

const iphoneSe = AuditDevice('se', Size(375, 667), 20, 0);
const iphoneProMax = AuditDevice('promax', Size(440, 956), 62, 34);

/// The output folder for screenshots, or null for no screenshots.
final String? auditOut = Platform.environment['UI_AUDIT_OUT'];

bool _fontsLoaded = false;

/// Loads system fonts so screenshots show real text, not test boxes.
Future<void> loadAuditFonts() async {
  if (_fontsLoaded || auditOut == null) return;
  _fontsLoaded = true;
  final home = Platform.environment['HOME']!;
  Future<void> load(String family, List<String> paths) async {
    final loader = FontLoader(family);
    var any = false;
    for (final p in paths) {
      final f = File(p);
      if (!f.existsSync()) continue;
      any = true;
      final bytes = f.readAsBytesSync();
      loader.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    if (any) await loader.load();
  }

  const sf = '/System/Library/Fonts/SFNS.ttf';
  for (final family in [
    'CupertinoSystemText',
    'CupertinoSystemDisplay',
    '.SF UI Text',
    '.SF UI Display',
    '.SF Pro Text',
    '.SF Pro Display',
    'Roboto',
    'FlutterTest',
    'Ahem',
  ]) {
    await load(family, [sf]);
  }
  // The Flutter SDK can live in fvm or in ~/development/flutter. The
  // loader skips the paths that do not exist.
  await load('MaterialIcons', [
    for (final root in [
      Platform.environment['FLUTTER_ROOT'],
      '$home/fvm/default',
      '$home/development/flutter',
    ])
      if (root != null)
        '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  ]);
  final pub = Directory('$home/.pub-cache/hosted/pub.dev');
  final cupertino = pub
      .listSync()
      .whereType<Directory>()
      .where((d) => d.path.contains('cupertino_icons-'))
      .map((d) => '${d.path}/assets/CupertinoIcons.ttf')
      .toList()
    ..sort();
  if (cupertino.isNotEmpty) {
    await load('packages/cupertino_icons/CupertinoIcons', [cupertino.last]);
  }
}

final _shotKey = GlobalKey();

/// Configures the test view for [device] at [textScale].
void useDevice(
  WidgetTester tester,
  AuditDevice device, {
  double textScale = 1.0,
  double keyboard = 0,
}) {
  const dpr = 2.0;
  tester.view.devicePixelRatio = dpr;
  tester.view.physicalSize = device.size * dpr;
  final pad = FakeViewPadding(
    top: device.top * dpr,
    bottom: device.bottom * dpr,
  );
  tester.view.padding =
      keyboard > 0 ? FakeViewPadding(top: device.top * dpr) : pad;
  tester.view.viewPadding = pad;
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard * dpr);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(() {
    tester.view.reset();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
}

/// Wraps [child] in the screenshot boundary and app-level providers.
Future<ProviderScope> auditScope({
  Widget? child,
  bool dark = false,
  Map<String, Object> prefs = const {},
  List<Override> overrides = const [],
  Env? env,
}) async {
  SharedPreferences.setMockInitialValues({
    'app_theme_brightness': dark ? 'dark' : 'light',
    ...prefs,
  });
  final p = await SharedPreferences.getInstance();
  return ProviderScope(
    key: UniqueKey(),
    retry: noProviderRetry,
    overrides: [
      sharedPreferencesProvider.overrideWithValue(p),
      // Riverpod 3 refuses two overrides of one provider, so a caller sets
      // the env with [env], not with [overrides].
      envProvider.overrideWithValue(
        env ?? Env(supabaseUrl: '', supabaseAnonKey: '', demoMode: true),
      ),
      ...overrides,
    ],
    child: RepaintBoundary(key: _shotKey, child: child ?? const AppRoot()),
  );
}

/// Wraps a single screen in a themed MaterialApp for direct renders.
Widget themedScreen(Widget screen, {bool dark = false}) {
  return MaterialApp(
    theme: themeFor(AppThemeMode.slate, Brightness.light),
    darkTheme: themeFor(AppThemeMode.slate, Brightness.dark),
    themeMode: dark ? ThemeMode.dark : ThemeMode.light,
    home: screen,
  );
}

/// Goes to [location] with the app router.
Future<void> goTo(WidgetTester tester, String location) async {
  final ctx = tester.element(find.byType(Navigator).first);
  GoRouter.of(ctx).go(location);
  await settle(tester);
}

/// Pumps frames without a hang on endless animations.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Collects every layout overflow and other Flutter error in [body].
Future<List<String>> collectErrors(Future<void> Function() body) async {
  final errors = <String>[];
  final old = FlutterError.onError;
  FlutterError.onError = (details) {
    final text = details.exceptionAsString();
    errors.add(text.split('\n').take(3).join(' / '));
  };
  try {
    await body();
  } catch (e) {
    errors.add('THROWN: $e');
  } finally {
    FlutterError.onError = old;
  }
  return errors;
}

/// Writes a PNG of the screen to UI_AUDIT_OUT/[name].png.
Future<void> shot(WidgetTester tester, String name) async {
  final out = auditOut;
  if (out == null) return;
  final boundary =
      _shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('$out/$name.png');
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(data!.buffer.asUint8List());
  });
}

/// Scrolls the main vertical scrollable on screen to its end.
Future<bool> scrollToEnd(WidgetTester tester) async {
  final candidates = tester
      .stateList<ScrollableState>(find.byType(Scrollable))
      .where(
        (s) =>
            s.axisDirection == AxisDirection.down &&
            s.position.maxScrollExtent > 0,
      )
      .toList();
  if (candidates.isEmpty) return false;
  // The tallest viewport is the page body, not a text field.
  candidates.sort(
    (a, b) =>
        b.position.viewportDimension.compareTo(a.position.viewportDimension),
  );
  final pos = candidates.first.position;
  for (var i = 0; i < 5; i++) {
    pos.jumpTo(pos.maxScrollExtent);
    await tester.pump(const Duration(milliseconds: 50));
  }
  await settle(tester);
  return true;
}
