import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/app/app.dart';
import 'package:win_flutter/app/auth.dart';
import 'package:win_flutter/app/env.dart';
import 'package:win_flutter/app/theme.dart';
import 'package:win_flutter/features/onboarding/onboarding_store.dart';
import 'package:win_flutter/platform/notifications/notification_service.dart';

class _FakeNotifications extends NotificationService {
  _FakeNotifications({required this.grant});

  final bool grant;
  int requests = 0;
  int scheduled = 0;

  @override
  Future<void> init({required void Function(String route) onDeepLink}) async {}

  @override
  Future<bool> requestPermission() async {
    requests++;
    return grant;
  }

  @override
  Future<bool> isPermitted() async => grant;

  @override
  Future<bool> scheduleDailyReminder({
    required int hour,
    required int minute,
  }) async {
    scheduled++;
    return true;
  }
}

Future<void> _pumpApp(
  WidgetTester tester, {
  required AuthState auth,
  NotificationService? notifications,
}) async {
  tester.view.physicalSize = const Size(1179, 2556);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        envProvider.overrideWithValue(
          Env(supabaseUrl: '', supabaseAnonKey: '', demoMode: false),
        ),
        authStateProvider.overrideWith((ref) => Stream.value(auth)),
        if (notifications != null)
          notificationServiceProvider.overrideWithValue(notifications),
      ],
      child: const AppRoot(),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('a signed-out user lands on the welcome screen', (tester) async {
    await _pumpApp(
      tester,
      auth: const AuthState.signedOut(needsSetup: false),
    );
    expect(find.text('Every day is a W or an L.'), findsOneWidget);
  });

  testWidgets('an account made before the onboarding goes to Today',
      (tester) async {
    await _pumpApp(
      tester,
      auth: AuthState.signedIn(
        isDemo: false,
        userId: 'old',
        accountCreatedAt: DateTime.utc(2026, 3, 1),
      ),
    );
    expect(find.text('How a day is won'), findsNothing);
    expect(find.text('Today'), findsWidgets);
  });

  testWidgets('the keyboard closes on a tap outside and on Skip',
      (tester) async {
    await _pumpApp(
      tester,
      auth: AuthState.signedIn(
        isDemo: false,
        userId: 'kb',
        accountCreatedAt: DateTime.utc(2026, 12, 9),
      ),
      notifications: _FakeNotifications(grant: false),
    );
    await tester.tap(find.text('Set up today'));
    await tester.pumpAndSettle();

    final field = find.widgetWithText(TextField, 'Must-Win 1');
    await tester.tap(field);
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);

    // A tap on the title (not a field) closes the keyboard.
    await tester.tap(find.text('What has to happen today?'));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);

    // "I will do this later" moves on and closes the keyboard.
    await tester.tap(field);
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.tap(find.text('I will do this later'));
    await tester.pumpAndSettle();
    expect(find.text('Add one daily habit'), findsOneWidget);
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('onboarding reopens at the step the user left', (tester) async {
    SharedPreferences.setMockInitialValues({'onboarding.step.back': 3});
    await _pumpApp(
      tester,
      auth: AuthState.signedIn(
        isDemo: false,
        userId: 'back',
        accountCreatedAt: DateTime.utc(2026, 12, 9),
      ),
      notifications: _FakeNotifications(grant: false),
    );
    expect(find.text('When do you plan your day?'), findsOneWidget);
    expect(find.text('4/5'), findsOneWidget);
  });

  testWidgets('Skip for now goes to Today and does not come back',
      (tester) async {
    await _pumpApp(
      tester,
      auth: AuthState.signedIn(
        isDemo: false,
        userId: 'skip',
        accountCreatedAt: DateTime.utc(2026, 12, 9),
      ),
      notifications: _FakeNotifications(grant: false),
    );
    expect(find.text('How a day is won'), findsOneWidget);
    await tester.tap(find.byKey(const Key('onboarding_skip')));
    await tester.pumpAndSettle();
    expect(find.text('How a day is won'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    final steps = prefs.getKeys().where((k) => k.startsWith('onboarding.'));
    expect(steps.where((k) => k.contains('.step.')), isEmpty);
  });

  testWidgets('a new account completes the onboarding once', (tester) async {
    final notifications = _FakeNotifications(grant: false);
    await _pumpApp(
      tester,
      auth: AuthState.signedIn(
        isDemo: false,
        userId: 'new',
        accountCreatedAt: DateTime.utc(2026, 12, 9),
      ),
      notifications: notifications,
    );

    // Step 1.
    expect(find.text('How a day is won'), findsOneWidget);
    expect(find.text('1/5'), findsOneWidget);
    await tester.tap(find.text('Set up today'));
    await tester.pumpAndSettle();

    // Step 2: the button stays off until a Must-Win has text.
    expect(find.text('What has to happen today?'), findsOneWidget);
    final add = find.widgetWithText(FilledButton, 'Add to today');
    expect(tester.widget<FilledButton>(add).onPressed, isNull);
    await tester.enterText(
      find.widgetWithText(TextField, 'Must-Win 1'),
      'Ship the launch build',
    );
    await tester.pump();
    await tester.tap(add);
    await tester.pumpAndSettle();

    // Step 3: a tap on a suggestion fills the habit; Add saves it.
    expect(find.text('Add one daily habit'), findsOneWidget);
    final addHabit = find.widgetWithText(FilledButton, 'Add habit');
    expect(tester.widget<FilledButton>(addHabit).onPressed, isNull);
    await tester.tap(find.text('Drink water'));
    await tester.pump();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('onboarding_habit_field')))
          .controller!
          .text,
      'Drink water',
    );
    await tester.tap(addHabit);
    await tester.pumpAndSettle();

    // Step 4: a denied prompt explains how to turn it on and moves on.
    expect(find.text('When do you plan your day?'), findsOneWidget);
    await tester.tap(find.textContaining('Remind me at'));
    await tester.pumpAndSettle();
    expect(notifications.requests, 1);
    expect(notifications.scheduled, 0);
    expect(find.textContaining('Notifications are off'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    // Step 5: the summary of what is set up. Skip is gone; the step has
    // its own button.
    expect(find.text('You’re set for today'), findsOneWidget);
    expect(find.text('1 Must-Win on today'), findsOneWidget);
    expect(find.text('Habit: Drink water'), findsOneWidget);
    expect(find.text('No planning reminder'), findsOneWidget);
    expect(find.byKey(const Key('onboarding_skip')), findsNothing);
    await tester.tap(find.text('Start today'));
    await tester.pumpAndSettle();

    expect(find.text('How a day is won'), findsNothing);
    expect(find.text('0 of 1 Must-Win done.'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Ship the launch build'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Ship the launch build'), findsWidgets);
  });

  testWidgets('a fresh demo install runs the first run once', (tester) async {
    tester.view.physicalSize = const Size(1179, 2556);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    Widget app() => ProviderScope(
          key: UniqueKey(),
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            envProvider.overrideWithValue(
              Env(supabaseUrl: '', supabaseAnonKey: '', demoMode: true),
            ),
            demoOnboardingEnabledProvider.overrideWithValue(true),
            notificationServiceProvider
                .overrideWithValue(_FakeNotifications(grant: false)),
          ],
          child: const AppRoot(),
        );

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.text('How a day is won'), findsOneWidget);
    await tester.tap(find.byKey(const Key('onboarding_skip')));
    await tester.pumpAndSettle();
    expect(find.text('How a day is won'), findsNothing);
    expect(prefs.getBool('onboarding.completed.$kDemoOnboardingUserId'), true);

    // A restart goes straight to Today.
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.text('How a day is won'), findsNothing);
  });
}
