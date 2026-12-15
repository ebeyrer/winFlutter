import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/auth.dart';
import '../../app/errors.dart';
import '../../platform/notifications/notification_service.dart';
import '../../ui/spacing.dart';
import '../../utils/ymd_utils.dart';
import '../auth/apple_sign_in.dart';
import '../score/share_results_tile.dart';
import '../today/controllers/today_tasks_controller.dart';
import '../today/today_models.dart';
import 'onboarding_store.dart';
import '../../ui/platform_copy.dart';

/// The first-run flow after a new account signs in.
///
/// The flow has four steps:
/// 1. How a day is won.
/// 2. The Must-Wins for today (real tasks).
/// 3. The daily planning reminder (the only notification prompt).
/// 4. Friends.
class OnboardingFlow extends ConsumerStatefulWidget {
  const OnboardingFlow({super.key});

  static const stepCount = 4;

  @override
  ConsumerState<OnboardingFlow> createState() => _OnboardingFlowState();
}

class _OnboardingFlowState extends ConsumerState<OnboardingFlow> {
  late final PageController _pages;
  var _step = 0;

  String? get _userId => ref.read(authStateProvider).valueOrNull?.userId;

  @override
  void initState() {
    super.initState();
    // Resume where the user left off (a reload used to restart at 1/4).
    final userId = _userId;
    if (userId != null) {
      _step = ref
          .read(onboardingStoreProvider)
          .savedStep(userId)
          .clamp(0, OnboardingFlow.stepCount - 1);
    }
    _pages = PageController(initialPage: _step);
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _goTo(int step) {
    // The next step has no text field. Close the keyboard of this step.
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _step = step);
    final userId = _userId;
    if (userId != null) {
      unawaited(ref.read(onboardingStoreProvider).saveStep(userId, step));
    }
    _pages.animateToPage(
      step,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  void _next() => _goTo(_step + 1);

  Future<void> _finish({required String then}) async {
    final userId = ref.read(authStateProvider).valueOrNull?.userId;
    if (userId != null) {
      await ref.read(onboardingStoreProvider).markCompleted(userId);
    }
    ref.read(onboardingVersionProvider.notifier).state++;
    if (!mounted) return;
    context.go(then);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _step > 0) _goTo(_step - 1);
      },
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpace.s8,
                      AppSpace.s8,
                      AppSpace.s8,
                      0,
                    ),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 48,
                          height: 48,
                          child: _step == 0
                              ? null
                              : IconButton(
                                  tooltip: 'Back',
                                  onPressed: () => _goTo(_step - 1),
                                  icon: const Icon(Icons.arrow_back),
                                ),
                        ),
                        Gap.w8,
                        Expanded(
                          child: Semantics(
                            label:
                                'Step ${_step + 1} of ${OnboardingFlow.stepCount}',
                            excludeSemantics: true,
                            child: Row(
                              children: [
                                Expanded(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(999),
                                    child: LinearProgressIndicator(
                                      value: (_step + 1) /
                                          OnboardingFlow.stepCount,
                                      minHeight: 4,
                                    ),
                                  ),
                                ),
                                Gap.w8,
                                Text(
                                  '${_step + 1}/${OnboardingFlow.stepCount}',
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        Gap.w8,
                        // The tabs stay closed until the onboarding ends.
                        // Let the user out at any step.
                        // A small phone or large text has room for "Skip"
                        // only; a screen reader still hears the full name.
                        TextButton(
                          key: const Key('onboarding_skip'),
                          onPressed: () => _finish(then: '/today'),
                          child: Semantics(
                            label: 'Skip for now',
                            excludeSemantics: true,
                            child: Text(
                              MediaQuery.sizeOf(context).width /
                                          MediaQuery.textScalerOf(context)
                                              .scale(1) <
                                      340
                                  ? 'Skip'
                                  : 'Skip for now',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: PageView(
                      controller: _pages,
                      physics: const NeverScrollableScrollPhysics(),
                      children: [
                        _HowItWorksStep(onNext: _next),
                        _MustWinsStep(onNext: _next),
                        _ReminderStep(onNext: _next),
                        _FriendsStep(
                          onUsername: () => _finish(then: '/social/username'),
                          onDone: () => _finish(then: '/today'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The layout that every step shares: a title, a body, and the actions at the
/// bottom.
class _StepLayout extends StatelessWidget {
  const _StepLayout({
    required this.title,
    required this.body,
    required this.primary,
    this.secondary,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final Widget body;
  final Widget primary;
  final Widget? secondary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.s24,
        AppSpace.s24,
        AppSpace.s24,
        AppSpace.s16,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: theme.textTheme.headlineMedium?.copyWith(
              fontWeight: FontWeight.w800,
              height: 1.15,
            ),
          ),
          if (subtitle != null) ...[
            Gap.h8,
            Text(
              subtitle!,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          Gap.h24,
          Expanded(child: body),
          Gap.h16,
          primary,
          if (secondary != null) ...[Gap.h8, secondary!],
        ],
      ),
    );
  }
}

ButtonStyle _primaryStyle() =>
    FilledButton.styleFrom(minimumSize: const Size.fromHeight(52));

ButtonStyle _secondaryStyle() =>
    TextButton.styleFrom(minimumSize: const Size.fromHeight(48));

class _HowItWorksStep extends StatelessWidget {
  const _HowItWorksStep({required this.onNext});

  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    return _StepLayout(
      title: 'How a day is won',
      body: ListView(
        padding: EdgeInsets.zero,
        children: const [
          _Rule(
            term: 'Must-Wins',
            text: 'One to three tasks that decide the day. Finish all of '
                'them and the day is a W.',
          ),
          Divider(height: AppSpace.s24 + AppSpace.s8),
          _Rule(
            term: 'Nice-to-Dos',
            text: 'Extra credit. They raise your score, but they never '
                'decide the day.',
          ),
          Divider(height: AppSpace.s24 + AppSpace.s8),
          _Rule(
            term: 'Focus',
            text: 'Lock the apps that pull you away. If you end a session '
                'early, you take a clown photo and your crew gets an alert.',
          ),
        ],
      ),
      primary: FilledButton(
        style: _primaryStyle(),
        onPressed: onNext,
        child: const Text('Set up today'),
      ),
    );
  }
}

class _Rule extends StatelessWidget {
  const _Rule({required this.term, required this.text});

  final String term;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          term,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        Gap.h4,
        Text(
          text,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _MustWinsStep extends ConsumerStatefulWidget {
  const _MustWinsStep({required this.onNext});

  final VoidCallback onNext;

  @override
  ConsumerState<_MustWinsStep> createState() => _MustWinsStepState();
}

class _MustWinsStepState extends ConsumerState<_MustWinsStep> {
  final _controllers = List.generate(3, (_) => TextEditingController());
  final _focusNodes = List.generate(3, (_) => FocusNode());
  var _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    for (final c in _controllers) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    for (final f in _focusNodes) {
      f.dispose();
    }
    super.dispose();
  }

  List<String> get _titles => _controllers
      .map((c) => c.text.trim())
      .where((t) => t.isNotEmpty)
      .toList();

  Future<void> _save() async {
    final titles = _titles;
    if (titles.isEmpty || _busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    final ymd = formatYmd(DateTime.now());
    final controller = ref.read(todayTasksControllerProvider(ymd).notifier);
    try {
      for (final title in titles) {
        await controller.addTask(title: title, type: TodayTaskType.mustWin);
      }
      // Clear the fields so a retry after a partial failure adds nothing
      // twice.
      for (final c in _controllers) {
        c.clear();
      }
      if (mounted) widget.onNext();
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _StepLayout(
      title: 'What has to happen today?',
      subtitle: 'Write the tasks that would make today a W. '
          'One is enough. Three is the limit.',
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          for (var i = 0; i < 3; i++) ...[
            TextField(
              controller: _controllers[i],
              focusNode: _focusNodes[i],
              enabled: !_busy,
              textCapitalization: TextCapitalization.sentences,
              textInputAction:
                  i < 2 ? TextInputAction.next : TextInputAction.done,
              maxLength: 120,
              buildCounter: (
                _, {
                required currentLength,
                required isFocused,
                maxLength,
              }) =>
                  null,
              decoration: InputDecoration(
                labelText: 'Must-Win ${i + 1}',
                hintText: switch (i) {
                  0 => 'Send the proposal to Dana',
                  1 => 'Run 3 miles',
                  _ => 'Optional',
                },
              ),
              onSubmitted: (_) {
                if (i < 2) {
                  _focusNodes[i + 1].requestFocus();
                } else {
                  _save();
                }
              },
            ),
            Gap.h12,
          ],
          if (_error != null)
            Text(
              _error!,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
        ],
      ),
      primary: FilledButton(
        style: _primaryStyle(),
        onPressed: _titles.isEmpty || _busy ? null : _save,
        child: _busy
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Text(
                _titles.length <= 1
                    ? 'Add to today'
                    : 'Add ${_titles.length} to today',
              ),
      ),
      secondary: TextButton(
        style: _secondaryStyle(),
        onPressed: _busy ? null : widget.onNext,
        child: const Text('I will do this later'),
      ),
    );
  }
}

class _ReminderStep extends ConsumerStatefulWidget {
  const _ReminderStep({required this.onNext});

  final VoidCallback onNext;

  @override
  ConsumerState<_ReminderStep> createState() => _ReminderStepState();
}

class _ReminderStepState extends ConsumerState<_ReminderStep> {
  late ReminderTime _time = ref.read(onboardingStoreProvider).reminderTime;
  var _busy = false;
  var _denied = false;

  Future<void> _enable() async {
    if (_busy) return;
    setState(() => _busy = true);
    final notifications = ref.read(notificationServiceProvider);
    final store = ref.read(onboardingStoreProvider);
    var granted = false;
    try {
      granted = await notifications.requestPermission();
      if (granted) {
        await notifications.scheduleDailyReminder(
          hour: _time.hour,
          minute: _time.minute,
        );
      }
    } catch (_) {
      granted = false;
    }
    await store.setReminder(enabled: granted, time: _time);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _denied = !granted;
    });
    if (granted) widget.onNext();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay(hour: _time.hour, minute: _time.minute),
    );
    return _StepLayout(
      title: 'When do you plan your day?',
      subtitle: 'We send one reminder at this time each day. '
          'Nothing else unless you turn it on.',
      body: Column(
        children: [
          SizedBox(
            height: 180,
            child: CupertinoDatePicker(
              mode: CupertinoDatePickerMode.time,
              minuteInterval: 5,
              initialDateTime: DateTime(2000, 1, 1, _time.hour, _time.minute),
              onDateTimeChanged: (d) => setState(
                () => _time = ReminderTime(hour: d.hour, minute: d.minute),
              ),
            ),
          ),
          if (_denied) ...[
            Gap.h12,
            Text(
              'Notifications are off for Win the Year. You can turn them on '
              '$notificationSettingsPlace at any time.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
      primary: FilledButton(
        style: _primaryStyle(),
        onPressed: _busy ? null : (_denied ? widget.onNext : _enable),
        child: Text(_denied ? 'Continue' : 'Remind me at $label'),
      ),
      secondary: _denied
          ? null
          : TextButton(
              style: _secondaryStyle(),
              onPressed: _busy ? null : widget.onNext,
              child: const Text('No reminder'),
            ),
    );
  }
}

/// The username copy for a user with an email address that friends know.
const String kFriendsStepUsernameText =
    'Pick a username so your friends can find you. You can also do '
    'this later from Settings.';

/// The username copy for a user with an Apple "Hide My Email" address.
///
/// The contact match cannot find this user. The copy does not promise it.
const String kFriendsStepRelayUsernameText =
    'You signed in with Hide My Email, so friends can’t find you from '
    'their contacts. A username is how they find you.';

/// The username copy of the friends step for the user with [email].
String friendsStepUsernameCopy(String? email) => isAppleRelayEmail(email)
    ? kFriendsStepRelayUsernameText
    : kFriendsStepUsernameText;

class _FriendsStep extends ConsumerWidget {
  const _FriendsStep({required this.onUsername, required this.onDone});

  final VoidCallback onUsername;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final usernameCopy = friendsStepUsernameCopy(
      ref.watch(authStateProvider).valueOrNull?.email,
    );
    final muted = theme.textTheme.bodyLarge?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return _StepLayout(
      title: 'Add the people who keep you honest',
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          Text(
            'Before a focus session, you pick a crew from your friends. '
            'If you end the session early, each person in the crew gets a '
            'push alert with your clown photo, and they can react to it.',
            style: muted,
          ),
          Gap.h16,
          const ShareResultsTile(
            key: Key('friends_step_share_switch'),
            subtitle: 'Off by default. If you turn it on, friends get an '
                'alert when a day ends with an open Must-Win. You can change '
                'this in Settings.',
          ),
          Gap.h16,
          Text(
            usernameCopy,
            key: const Key('friends_step_username_text'),
            style: muted,
          ),
        ],
      ),
      primary: FilledButton(
        style: _primaryStyle(),
        onPressed: onUsername,
        child: const Text('Choose a username'),
      ),
      secondary: TextButton(
        style: _secondaryStyle(),
        onPressed: onDone,
        child: const Text('Go to today'),
      ),
    );
  }
}
