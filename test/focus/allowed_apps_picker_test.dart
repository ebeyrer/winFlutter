import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:win_flutter/domain/focus/app_identifier.dart';
import 'package:win_flutter/features/focus/ui/allowed_apps_picker.dart';
import 'package:win_flutter/platform/restriction_engine/app_catalog.dart';

class _FakeCatalog implements AppCatalog {
  @override
  Future<List<InstalledApp>> listLaunchableApps() async => const [
        InstalledApp(
            id: 'com.android.dialer',
            displayName: 'Phone',
            alwaysAllowed: true),
        InstalledApp(id: 'com.spotify.music', displayName: 'Spotify'),
        InstalledApp(id: 'com.google.android.apps.maps', displayName: 'Maps'),
        InstalledApp(id: 'com.instagram.android', displayName: 'Instagram'),
      ];
}

void main() {
  Future<void> openPicker(
    WidgetTester tester, {
    List<AppIdentifier> initial = const [],
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appCatalogProvider.overrideWithValue(_FakeCatalog())],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () =>
                    showAllowedAppsPicker(context, initial: initial),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('shows always-open apps, selects and searches', (tester) async {
    await openPicker(tester);

    // Always-open apps show checked and cannot change.
    expect(find.text('Always open'), findsOneWidget);
    final phone = tester.widget<CheckboxListTile>(
      find.widgetWithText(CheckboxListTile, 'Phone'),
    );
    expect(phone.value, isTrue);
    expect(phone.onChanged, isNull);

    await tester.tap(find.text('Spotify'));
    await tester.tap(find.text('Maps'));
    await tester.pump();
    expect(find.text('Done (2 allowed)'), findsOneWidget);

    // Search filters the list.
    await tester.enterText(find.byType(TextField), 'insta');
    await tester.pump();
    expect(find.text('Spotify'), findsNothing);
    expect(find.text('Instagram'), findsOneWidget);

    await tester.tap(find.text('Done (2 allowed)'));
    await tester.pumpAndSettle();
    expect(find.text('Allowed apps'), findsNothing);
  });

  testWidgets('keeps the initial selection and can remove an app',
      (tester) async {
    List<AppIdentifier>? result;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appCatalogProvider.overrideWithValue(_FakeCatalog())],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await showAllowedAppsPicker(
                    context,
                    initial: const [
                      AppIdentifier(
                        platform: AppPlatform.android,
                        id: 'com.spotify.music',
                        displayName: 'Spotify',
                      ),
                      AppIdentifier(
                        platform: AppPlatform.android,
                        id: 'com.instagram.android',
                        displayName: 'Instagram',
                      ),
                    ],
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Done (2 allowed)'), findsOneWidget);
    await tester.tap(find.text('Instagram'));
    await tester.tap(find.text('Maps'));
    await tester.pump();
    await tester.tap(find.text('Done (2 allowed)'));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(
      result!.map((a) => a.displayName),
      ['Maps', 'Spotify'],
    );
    expect(result!.every((a) => a.platform == AppPlatform.android), isTrue);
  });

  testWidgets('closing without Done returns null', (tester) async {
    List<AppIdentifier>? result = const [];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appCatalogProvider.overrideWithValue(_FakeCatalog())],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result =
                      await showAllowedAppsPicker(context, initial: const []);
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Spotify'));
    await tester.pump();
    // Tap the barrier above the sheet.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(result, isNull);
  });
}
