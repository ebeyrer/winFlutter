import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/user_settings.dart';
import '../../../platform/restriction_engine/restriction_engine.dart';
import '../../../ui/components/info_banner.dart';
import '../../../ui/components/pinned_action_bar.dart';
import '../../../ui/spacing.dart';
import '../focus_policy_controller.dart';
import '../focus_providers.dart';
import '../restriction_permissions_provider.dart';
import 'focus_block_copy.dart';

/// A modern step-by-step onboarding wizard for Dumb Phone Mode.
///
/// Uses progressive disclosure and contextual education to guide new users
/// through setup without overwhelming them.
class DumbPhoneOnboardingFlow extends ConsumerStatefulWidget {
  const DumbPhoneOnboardingFlow({
    super.key,
    required this.initialPermissions,
    this.showAppPickerStep,
  });

  final RestrictionPermissions initialPermissions;

  /// Shows the "Choose apps" step. Null means: show it on iOS only.
  final bool? showAppPickerStep;

  @override
  ConsumerState<DumbPhoneOnboardingFlow> createState() =>
      _DumbPhoneOnboardingFlowState();
}

class _DumbPhoneOnboardingFlowState
    extends ConsumerState<DumbPhoneOnboardingFlow> {
  late final PageController _pageController;
  int _currentStep = 0;

  // Track completion of optional steps
  bool _permissionsGranted = false;
  bool _appsChosen = false;

  /// iOS blocks only the apps that the user picks in the Screen Time
  /// picker. With no apps picked, a session cannot start. So iOS gets a
  /// step for the picker.
  bool get _needsAppPicker =>
      widget.showAppPickerStep ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);

  int get _totalSteps => _needsAppPicker ? 4 : 3;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    _permissionsGranted = widget.initialPermissions.isAuthorized;
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _goToStep(int step) {
    if (step < 0 || step >= _totalSteps) return;
    setState(() => _currentStep = step);
    _pageController.animateToPage(
      step,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeInOutCubic,
    );
  }

  void _nextStep() {
    if (_currentStep < _totalSteps - 1) {
      _goToStep(_currentStep + 1);
    }
  }

  void _prevStep() {
    if (_currentStep > 0) {
      _goToStep(_currentStep - 1);
    }
  }

  Future<void> _completeOnboarding() async {
    // Mark onboarding as complete
    await ref
        .read(userSettingsControllerProvider.notifier)
        .setDumbPhoneOnboardingComplete(true);

    // Refresh permissions state
    ref.invalidate(restrictionPermissionsProvider);

    if (!mounted) return;
    // Navigate to the dashboard
    context.go('/focus');
  }

  @override
  Widget build(BuildContext context) {
    final perms = ref.watch(restrictionPermissionsProvider).value ??
        widget.initialPermissions;

    // Update permission state if it changes
    if (perms.isAuthorized && !_permissionsGranted) {
      _permissionsGranted = true;
    }

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            // Progress indicator
            _OnboardingProgress(
              currentStep: _currentStep,
              totalSteps: _totalSteps,
            ),
            // Page content
            Expanded(
              child: PageView(
                controller: _pageController,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  _IntroStep(onNext: _nextStep),
                  _PermissionsStep(
                    permissions: perms,
                    onGranted: () {
                      setState(() => _permissionsGranted = true);
                      _nextStep();
                    },
                    onBack: _prevStep,
                  ),
                  if (_needsAppPicker)
                    _ChooseAppsStep(
                      appsChosen: _appsChosen,
                      onChosen: () => setState(() => _appsChosen = true),
                      onNext: _nextStep,
                      onBack: _prevStep,
                    ),
                  _ReadyStep(
                    permissionsGranted: _permissionsGranted,
                    showAppsChosen: _needsAppPicker,
                    appsChosen: _appsChosen,
                    onComplete: _completeOnboarding,
                    onBack: _prevStep,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Progress indicator showing current step.
class _OnboardingProgress extends StatelessWidget {
  const _OnboardingProgress({
    required this.currentStep,
    required this.totalSteps,
  });

  final int currentStep;
  final int totalSteps;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.s16,
        AppSpace.s16,
        AppSpace.s16,
        AppSpace.s8,
      ),
      child: Column(
        children: [
          Row(
            children: [
              if (GoRouter.maybeOf(context) != null)
                BackButton(onPressed: () {
                  if (context.canPop()) {
                    context.pop();
                  } else {
                    context.go('/today');
                  }
                }),
              Text(
                'Setup',
                style: theme.textTheme.titleSmall,
              ),
              const Spacer(),
              Text(
                '${currentStep + 1} of $totalSteps',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          Gap.h8,
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: (currentStep + 1) / totalSteps,
              minHeight: 4,
            ),
          ),
        ],
      ),
    );
  }
}

/// Step 1: Introduction - What is Dumb Phone Mode?
class _IntroStep extends StatelessWidget {
  const _IntroStep({required this.onNext});

  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return _StepContainer(
      primary: FilledButton.icon(
        onPressed: onNext,
        icon: const Icon(Icons.arrow_forward),
        label: const Text('Get started'),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Focus', style: theme.textTheme.titleLarge),
          Gap.h8,
          Text(
            'Focus without distractions',
            style: theme.textTheme.bodyLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          Gap.h24,
          const _BenefitRow(
            number: 1,
            title: 'Block distracting apps',
            description:
                'Temporarily block apps so you can focus on what matters.',
          ),
          Gap.h16,
          const _BenefitRow(
            number: 2,
            title: 'Set your focus time',
            description:
                'Choose how long you want to focus—from 5 minutes to 3 hours.',
          ),
          Gap.h16,
          const _BenefitRow(
            number: 3,
            title: 'Built-in friction',
            description:
                'Make ending early intentionally harder to build better habits.',
          ),
        ],
      ),
    );
  }
}

/// Step 2: Grant required permissions
class _PermissionsStep extends ConsumerWidget {
  const _PermissionsStep({
    required this.permissions,
    required this.onGranted,
    required this.onBack,
  });

  final RestrictionPermissions permissions;
  final VoidCallback onGranted;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final engine = ref.read(restrictionEngineProvider);
    final isIOS = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    final isAndroid =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

    final isGranted = permissions.isAuthorized;

    final Widget primary = isGranted
        ? FilledButton.icon(
            onPressed: onGranted,
            icon: const Icon(Icons.arrow_forward),
            label: const Text('Continue'),
          )
        : FilledButton.icon(
            onPressed: () async {
              await engine.requestPermissions();
              ref.invalidate(restrictionPermissionsProvider);
            },
            icon: const Icon(Icons.lock_open),
            label: const Text('Grant permission'),
          );

    return _StepContainer(
      primary: primary,
      secondary: Row(
        children: [
          Expanded(
            child: TextButton.icon(
              onPressed: onBack,
              icon: const Icon(Icons.arrow_back),
              label: const Text('Back'),
            ),
          ),
          if (!isGranted)
            Expanded(
              child: TextButton(
                onPressed: () async {
                  // Re-check permissions (user might have granted via settings)
                  ref.invalidate(restrictionPermissionsProvider);
                },
                child: const Text('I already did this'),
              ),
            ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isGranted ? Icons.check_circle : Icons.security,
                size: 24,
                color: isGranted
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
              ),
              Gap.w8,
              Expanded(
                child: Text(
                  isGranted ? 'Permissions granted' : 'Permission required',
                  style: theme.textTheme.titleMedium,
                ),
              ),
            ],
          ),
          Gap.h16,
          Text('Why we need this', style: theme.textTheme.titleLarge),
          Gap.h12,
          Text(
            isIOS
                ? 'We use Screen Time to temporarily shield distracting apps during your focus session.'
                : isAndroid
                    ? 'We use an Accessibility Service to find which app is open. During a session, all apps show a blocking screen except Win the Year, your allowed apps, the home screen, the phone app and the keyboard.'
                    : 'This platform may have limited app blocking support.',
            style: theme.textTheme.bodyMedium,
          ),
          Gap.h16,
          InfoBanner(
            tone: InfoBannerTone.neutral,
            title: 'Your privacy is protected',
            message: isIOS
                ? 'We never see which apps you use. Apple handles all Screen Time enforcement privately on your device.'
                : 'The app only checks which app is in the foreground. No data leaves your device.',
          ),
          if (!isGranted) ...[
            Gap.h16,
            Card(
              margin: EdgeInsets.zero,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(AppSpace.s16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('What to do', style: theme.textTheme.titleSmall),
                    Gap.h8,
                    Text(
                      isIOS
                          ? '1. Tap "Grant permission" below\n2. Allow Screen Time access when prompted'
                          : '1. Tap "Grant permission" below\n2. Find "Win the Year Focus Service" in the list\n3. Toggle it ON\n4. Tap the back button to return here',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Step 3 (iOS): choose the apps to block.
class _ChooseAppsStep extends ConsumerWidget {
  const _ChooseAppsStep({
    required this.appsChosen,
    required this.onChosen,
    required this.onNext,
    required this.onBack,
  });

  final bool appsChosen;
  final VoidCallback onChosen;
  final VoidCallback onNext;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);

    Future<void> openPicker() async {
      await ref.read(restrictionEngineProvider).configureApps();
      onChosen();
    }

    final Widget primary = appsChosen
        ? FilledButton.icon(
            onPressed: onNext,
            icon: const Icon(Icons.arrow_forward),
            label: const Text('Continue'),
          )
        : FilledButton.icon(
            onPressed: openPicker,
            icon: const Icon(Icons.apps),
            label: const Text('Choose apps to block'),
          );

    return _StepContainer(
      primary: primary,
      secondary: Row(
        children: [
          Expanded(
            child: TextButton.icon(
              onPressed: onBack,
              icon: const Icon(Icons.arrow_back),
              label: const Text('Back'),
            ),
          ),
          Expanded(
            child: appsChosen
                ? TextButton(
                    onPressed: openPicker,
                    child: const Text('Change apps'),
                  )
                : TextButton(
                    onPressed: onNext,
                    child: const Text('Skip for now'),
                  ),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Choose apps to block', style: theme.textTheme.titleLarge),
          Gap.h8,
          Text(
            'Focus blocks only the apps that you choose. '
            'This choice applies to all your policies.',
            style: theme.textTheme.bodyLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          Gap.h24,
          const _BenefitRow(
            number: 1,
            title: 'Open the picker',
            description: 'Tap "Choose apps to block".',
          ),
          Gap.h16,
          const _BenefitRow(
            number: 2,
            title: 'Select apps or categories',
            description:
                'For example, select Social and Games, or single apps.',
          ),
          Gap.h16,
          const _BenefitRow(
            number: 3,
            title: 'Tap Done',
            description: 'You can change the list later in Focus policies.',
          ),
          if (!appsChosen) ...[
            Gap.h16,
            const InfoBanner(
              tone: InfoBannerTone.neutral,
              title: 'This step is necessary',
              message:
                  'If you skip it, a session cannot start until you choose apps.',
            ),
          ],
        ],
      ),
    );
  }
}

/// Last step: Ready to go!
class _ReadyStep extends ConsumerStatefulWidget {
  const _ReadyStep({
    required this.permissionsGranted,
    required this.showAppsChosen,
    required this.appsChosen,
    required this.onComplete,
    required this.onBack,
  });

  final bool permissionsGranted;
  final bool showAppsChosen;
  final bool appsChosen;
  final VoidCallback onComplete;
  final VoidCallback onBack;

  @override
  ConsumerState<_ReadyStep> createState() => _ReadyStepState();
}

class _ReadyStepState extends ConsumerState<_ReadyStep> {
  bool _creatingPolicy = false;

  Future<void> _ensureDefaultPolicy() async {
    final policies = ref.read(focusPolicyListProvider).value ?? [];
    if (policies.isNotEmpty) return;

    setState(() => _creatingPolicy = true);

    try {
      await ref.read(focusPolicyListProvider.notifier).createDefaultPolicy();
    } finally {
      if (mounted) {
        setState(() => _creatingPolicy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return _StepContainer(
      primary: FilledButton.icon(
        onPressed: _creatingPolicy
            ? null
            : () async {
                await _ensureDefaultPolicy();
                widget.onComplete();
              },
        icon: _creatingPolicy
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.play_arrow),
        label: Text(_creatingPolicy ? 'Setting up...' : 'Start focusing'),
      ),
      secondary: TextButton.icon(
        onPressed: widget.onBack,
        icon: const Icon(Icons.arrow_back),
        label: const Text('Back'),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text("You're set up.", style: theme.textTheme.titleLarge),
          Gap.h8,
          Text(
            'Setup complete',
            style: theme.textTheme.bodyLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          Gap.h24,
          _ChecklistItem(
            isComplete: widget.permissionsGranted,
            title: 'Permissions granted',
            subtitle: widget.permissionsGranted
                ? 'App blocking is ready'
                : 'Limited functionality without permissions',
          ),
          if (widget.showAppsChosen) ...[
            Gap.h12,
            _ChecklistItem(
              isComplete: widget.appsChosen,
              title: 'Apps to block chosen',
              subtitle: widget.appsChosen
                  ? 'These apps lock during a session'
                  : 'Choose apps before you start a session',
            ),
          ],
          Gap.h24,
          Card(
            margin: EdgeInsets.zero,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(AppSpace.s16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Tip', style: theme.textTheme.titleSmall),
                  Gap.h8,
                  Text(
                    'Start with a short 15-25 minute session to see how it feels. You can adjust friction settings later.',
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
          ),
          Gap.h16,
          Text(
            widget.showAppsChosen
                ? 'You can change the apps to block at any time in Focus → Policies.'
                : 'Tap "Start focusing" to create your default focus policy. '
                    '${FocusBlockCopy.whatIsBlocked}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// The layout of each step: the content scrolls, and the actions stay
/// pinned at the bottom, so that the primary action shows without a scroll
/// on a small phone.
class _StepContainer extends StatelessWidget {
  const _StepContainer({
    required this.child,
    required this.primary,
    this.secondary,
  });

  final Widget child;
  final Widget primary;
  final Widget? secondary;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              AppSpace.s16,
              AppSpace.s16,
              AppSpace.s16,
              AppSpace.s24,
            ),
            child: child,
          ),
        ),
        PinnedActionBar(secondary: secondary, child: primary),
      ],
    );
  }
}

/// A numbered benefit: the step number, a title and a description.
class _BenefitRow extends StatelessWidget {
  const _BenefitRow({
    required this.number,
    required this.title,
    required this.description,
  });

  final int number;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 28,
          child: Text(
            '$number',
            style: theme.textTheme.titleMedium?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w800,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: theme.textTheme.titleMedium),
              Gap.h4,
              Text(
                description,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A checklist item showing completion status.
class _ChecklistItem extends StatelessWidget {
  const _ChecklistItem({
    required this.isComplete,
    required this.title,
    required this.subtitle,
  });

  final bool isComplete;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          isComplete ? Icons.check_circle : Icons.circle_outlined,
          size: 24,
          color: isComplete
              ? theme.colorScheme.primary
              : theme.colorScheme.onSurfaceVariant,
        ),
        Gap.w12,
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: theme.textTheme.titleSmall),
              Text(
                subtitle,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
