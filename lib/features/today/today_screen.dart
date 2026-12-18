import 'dart:async';
import '../../ui/settings_avatar.dart';
import '../share/share_result.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../../app/env.dart';
import '../../app/errors.dart';
import '../../app/supabase.dart';
import '../../assistant/assistant_ai_consent.dart';
import '../../assistant/assistant_client.dart';
import '../../assistant/assistant_executor.dart';
import '../../data/tasks/task_details_providers.dart';
import '../../data/tasks/task_realtime_provider.dart';
import '../../ui/app_scaffold.dart';
import '../../ui/components/assistant_preview_sheet.dart';
import '../../ui/components/empty_state_card.dart';
import '../../ui/components/conversation_border.dart';
import '../../ui/components/primary_cta.dart';
import '../../ui/components/section_header.dart';
import '../../ui/components/task_details_sheet.dart';
import '../../ui/components/undo_snack_bar.dart';
import '../../ui/haptics.dart';
import '../../ui/spacing.dart';
import '../../domain/focus/focus_policy.dart';
import '../../domain/focus/focus_session.dart';
import '../../platform/restriction_engine/restriction_engine.dart'
    show NoBlockedAppsSelectedException, RestrictionPermissions;
import '../focus/dumb_phone_session_gate_controller.dart';
import '../focus/pomodoro_timer_controller.dart';
import '../focus/restriction_permissions_provider.dart';
import '../focus/focus_policy_controller.dart';
import '../focus/focus_session_controller.dart';
import '../focus/focus_ticker_provider.dart';
import '../focus/task_unlock/active_session_task_unlock_controller.dart';
import '../focus/ui/choose_blocked_apps_dialog.dart';
import '../focus/ui/focus_block_copy.dart';
import '../../app/theme.dart'
    show AppTokens, kMotionCurve, kMotionShort, sharedPreferencesProvider;
import '../score/day_score.dart' show DayState, DayTally;
import '../onboarding/year_grid.dart' show YearGrid;
import '../score/day_won_celebration.dart';
import '../score/score_providers.dart';
import 'dashboard/dashboard_layout_controller.dart';
import 'dashboard/dashboard_section_id.dart';
import 'reflection_field_sync.dart';
import 'controllers/today_tasks_controller.dart'
    show ComebackDay, PendingTaskDelete, todayTasksControllerProvider;
import 'today_controller.dart';
import 'today_models.dart';
import 'today_date_label.dart';
import 'widgets/completion_check.dart';
import 'widgets/inline_task_add.dart';
import 'widgets/next_must_win.dart';
import 'widgets/reflection_status_row.dart';
import 'widgets/task_list_progress.dart';
import 'widgets/starter_step_editor_sheet.dart';
import 'widgets/today_trackers_card.dart';

class TodayScreen extends ConsumerStatefulWidget {
  const TodayScreen({
    super.key,
    this.initialYmd,
  });

  /// Optional deep-link override (e.g., Focus wants to open the session’s start-day).
  ///
  /// Format: yyyy-MM-dd
  final String? initialYmd;

  /// How long a win must hold before it is celebrated. A quick double tap on
  /// the last Must-Win wins and un-wins the day within this time.
  static const celebrationSettle = Duration(milliseconds: 700);

  /// The clock for the day change. Tests move it past midnight.
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  @override
  ConsumerState<TodayScreen> createState() => _TodayScreenState();
}

enum _TodayView { plan, more, editor }

class _TodayScreenState extends ConsumerState<TodayScreen> {
  DateTime _date = _dateOnly(TodayScreen.clock());

  /// The calendar day the app last saw as today. When it changes (midnight
  /// with the app open, or a resume the next morning), a user who was on
  /// today moves to the new today, so quick add does not save to yesterday.
  DateTime _knownToday = _dateOnly(TodayScreen.clock());
  int _hour = TodayScreen.clock().hour;
  Timer? _dayChangeTimer;
  AppLifecycleListener? _lifecycle;

  void _scheduleDayChangeCheck() {
    _dayChangeTimer?.cancel();
    final now = TodayScreen.clock();
    final nextMidnight = DateTime(now.year, now.month, now.day + 1);
    // A second past midnight; a minute at most, in case the clock jumps.
    var wait = nextMidnight.difference(now) + const Duration(seconds: 1);
    if (wait > const Duration(minutes: 1)) wait = const Duration(minutes: 1);
    _dayChangeTimer = Timer(wait, () {
      checkDayChange();
      if (mounted) _scheduleDayChangeCheck();
    });
  }

  @visibleForTesting
  void checkDayChange() {
    if (!mounted) return;
    final now = TodayScreen.clock();
    final today = _dateOnly(now);
    if (_isSameDay(today, _knownToday) && _hour == now.hour) return;
    _hour = now.hour;
    final wasOnToday = _isSameDay(_date, _knownToday);
    setState(() {
      _knownToday = today;
      if (wasOnToday) _date = today;
    });
  }

  String? _loadedReflectionForYmd;
  final Set<String> _expandedTaskIds = {};
  String? _rolloverCheckForYmd;
  Future<ComebackDay?>? _comebackFuture;
  bool _rolloverInFlight = false;

  /// True while a focus session start from this screen is in progress.
  bool _sessionStartInFlight = false;
  final _quickAddController = TextEditingController();
  final _quickAddFocus = FocusNode();
  var _quickAddType = TodayTaskType.mustWin;

  /// "Added to Must-Wins" under the quick add field, for a few seconds. A
  /// snackbar would cover the field and the voice button.
  String? _quickAddStatus;
  Timer? _quickAddStatusTimer;

  /// Today's own messenger: its snackbars show in Today's scaffold, above
  /// the voice button, not in the shell scaffold under it.
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();

  ScaffoldMessengerState _messenger(BuildContext context) =>
      _messengerKey.currentState ?? ScaffoldMessenger.of(context);
  final _reflectionController = TextEditingController();
  final _reflectionFocus = FocusNode();
  ReflectionStatus _reflectionStatus = ReflectionStatus.idle;
  final _reflectionSync = ReflectionFieldSync();
  _TodayView _view = _TodayView.plan;
  final _habitAddController = TextEditingController();
  final _assistantController = TextEditingController();
  final _assistantFocus = FocusNode();
  bool _assistantLoading = false;

  /// True while the app interprets the heard words (server or local).

  bool _assistantThinking = false;
  bool _isCustomizingDashboard = false;

  final SpeechToText _speech = SpeechToText();
  bool _speechReady = false;
  bool _assistantListening = false;

  /// A running task can still be folded away.
  bool _focusCollapsed = false;
  final _expanded = <DashboardSectionId>{};

  String? _assistantSpeechError;

  static const _kSpeechPermissionMessage =
      'Allow microphone and speech access in Settings to use voice.';
  static const _kSpeechUnavailableMessage =
      'Voice input isn’t available on this device.';
  static const _kSpeechRetryMessage = 'Voice input stopped. Try again.';
  int _assistantListenSession = 0;
  double _assistantSoundLevel01 = 0.0;
  Future<void> Function()? _assistantFinishListeningAndRun;

  static DateTime _dateOnly(DateTime dt) => DateTime(dt.year, dt.month, dt.day);

  static const String _celebratedKeyPrefix = 'score.celebrated.';

  Timer? _celebrationTimer;

  /// Celebrates once the won state has held for
  /// [TodayScreen.celebrationSettle], with no
  /// task change in flight. The "celebrated" flag is saved only then, so a
  /// win that is undone at once leaves a later real win to celebrate.
  void _scheduleCelebration(String todayYmd) {
    _celebrationTimer?.cancel();
    _celebrationTimer = Timer(TodayScreen.celebrationSettle, () {
      if (!mounted) return;
      final day = ref.read(todayControllerProvider(todayYmd));
      if (day.updatingTaskIds.isNotEmpty) {
        _scheduleCelebration(todayYmd);
        return;
      }
      final summary = ref.read(scoreSummaryProvider(todayYmd));
      if (summary.tally.todayState != DayState.won) return;
      unawaited(_celebrateOnce(todayYmd, summary));
    });
  }

  /// Shows the day-won celebration, once for each date on this device.
  Future<void> _celebrateOnce(String ymd, ScoreSummary summary) async {
    final prefs = ref.read(sharedPreferencesProvider);
    // The key has the user id. Thus each user on the device sees it once.
    final uid = ref.read(supabaseProvider).client?.auth.currentUser?.id;
    final key = '$_celebratedKeyPrefix${uid ?? 'local'}.$ymd';
    if (prefs.getBool(key) == true) return;
    await prefs.setBool(key, true);
    if (!mounted) return;
    Haptics.medium();
    await showDayWonCelebration(
      context,
      date: summary.today,
      streak: summary.streak,
    );
  }

  @override
  void didUpdateWidget(covariant TodayScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialYmd != oldWidget.initialYmd) {
      _date = _dateOnly(
        DateTime.tryParse(widget.initialYmd ?? '') ?? TodayScreen.clock(),
      );
    }
  }

  static bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  @override
  void initState() {
    super.initState();
    _scheduleDayChangeCheck();
    _lifecycle = AppLifecycleListener(onResume: checkDayChange);
    final raw = widget.initialYmd;
    if (raw != null && raw.trim().isNotEmpty) {
      final parsed = DateTime.tryParse(raw.trim());
      if (parsed != null) {
        _date = _dateOnly(parsed);
      }
    }
    _reflectionFocus.addListener(() {
      if (_reflectionFocus.hasFocus) {
        _reflectionSync.onFocusGained(_reflectionController.text);
        if (mounted) {
          setState(() => _reflectionStatus = ReflectionStatus.editing);
        }
        return;
      }
      if (mounted) setState(() => _reflectionStatus = ReflectionStatus.idle);
      final ymd = DateFormat('yyyy-MM-dd').format(_date);
      final today = ref.read(todayControllerProvider(ymd));
      final action = _reflectionSync.onBlur(
        fieldText: _reflectionController.text,
        latest: today.reflection,
      );
      switch (action) {
        case ReflectionKeep():
          break;
        case ReflectionShowLatest(:final text):
          // The user did not edit. Show the newer value, and do not save.
          _reflectionController.text = text;
        case ReflectionSave(:final text):
          ref.read(todayControllerProvider(ymd).notifier).setReflection(text);
          if (mounted) {
            // A quiet "Saved" under the field, not a snack bar over the
            // screen. Screen readers still hear it.
            setState(() => _reflectionStatus = ReflectionStatus.saved);
            unawaited(
              SemanticsService.sendAnnouncement(
                View.of(context),
                'Reflection saved',
                Directionality.of(context),
              ),
            );
          }
      }
    });
  }

  @override
  void dispose() {
    _quickAddController.dispose();
    _dayChangeTimer?.cancel();
    _lifecycle?.dispose();
    _quickAddStatusTimer?.cancel();
    _celebrationTimer?.cancel();
    _quickAddFocus.dispose();
    _reflectionController.dispose();
    _reflectionFocus.dispose();
    _habitAddController.dispose();
    _assistantController.dispose();
    _assistantFocus.dispose();
    try {
      _speech.cancel();
    } catch (_) {
      // Ignore.
    }
    super.dispose();
  }

  Future<bool> _ensureSpeechReady() async {
    if (_speechReady) return true;
    try {
      final ok = await _speech.initialize(
        onError: (e) {
          if (!mounted) return;
          final code = e.errorMsg.toLowerCase();
          setState(() {
            _assistantSpeechError = code.contains('permission')
                ? _kSpeechPermissionMessage
                : _kSpeechRetryMessage;
          });
        },
        onStatus: (status) {
          // speech_to_text v7 reports listen lifecycle statuses here.
          // For the auto-run interaction, treat "done"/"notListening" as the end
          // of speech and finish the session.
          if (!mounted) return;
          final finish = _assistantFinishListeningAndRun;
          if (finish == null) return;
          if (!_assistantListening) return;
          if (status == SpeechToText.doneStatus ||
              status == SpeechToText.notListeningStatus) {
            unawaited(finish());
          }
        },
      );
      final hasPerm = await _speech.hasPermission;
      if (!mounted) return false;
      setState(() {
        _speechReady = ok;
        if (ok) {
          _assistantSpeechError = null;
        } else if (hasPerm == false) {
          _assistantSpeechError = _kSpeechPermissionMessage;
        } else if (_speech.isAvailable == false) {
          _assistantSpeechError = _kSpeechUnavailableMessage;
        } else {
          _assistantSpeechError =
              _assistantSpeechError ?? _kSpeechUnavailableMessage;
        }
      });
      return ok;
    } catch (_) {
      if (!mounted) return false;
      setState(() {
        _assistantSpeechError = _kSpeechUnavailableMessage;
      });
      return false;
    }
  }

  void _setAssistantTranscript(String text) {
    _assistantController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  Future<void> _stopAssistantListening() async {
    if (!_assistantListening) return;
    _assistantFinishListeningAndRun = null;
    try {
      await _speech.stop();
    } catch (_) {
      // Ignore stop errors; we'll still reset UI state.
    }
    if (!mounted) return;
    // Safely handle haptic feedback (may not be supported on all platforms)
    try {
      await HapticFeedback.selectionClick();
    } catch (_) {
      // Ignore haptic feedback errors
    }
    setState(() {
      _assistantListening = false;
      _assistantSoundLevel01 = 0.0;
    });
  }

  Future<void> _startAssistantListeningAndAutoRun({
    required AssistantClient assistantClient,
    required DateTime baseDate,
  }) async {
    // Wrap entire function in try-catch to prevent crashes on macOS
    try {
      if (_assistantLoading) return;

      // If already listening, interpret a second tap as "stop + run now".
      if (_assistantListening) {
        await _stopAssistantListening();
        if (!mounted) return;
        await _runAssistant(
          assistantClient: assistantClient,
          baseDate: baseDate,
        );
        return;
      }

      final ok = await _ensureSpeechReady();
      if (!ok) {
        if (!mounted) return;
        _messenger(context).showSnackBar(
          SnackBar(
            content: Text(_assistantSpeechError ?? _kSpeechUnavailableMessage),
          ),
        );
        return;
      }

      final hasPerm = await _speech.hasPermission;
      if (hasPerm == false) {
        if (!mounted) return;
        setState(() {
          _assistantSpeechError = _kSpeechPermissionMessage;
        });
        _messenger(context).showSnackBar(
          SnackBar(content: Text(_assistantSpeechError!)),
        );
        return;
      }

      // End customize mode if active; voice input should feel immediate.
      if (_isCustomizingDashboard) {
        setState(() => _isCustomizingDashboard = false);
      }

      // Session token prevents double-run if callbacks race.
      final session = ++_assistantListenSession;
      var didAutoRun = false;

      Future<void> finishListeningAndRun() async {
        // Guard against duplicate stop+run from multiple callbacks (finalResult,
        // status changes, safety timeout).
        if (didAutoRun) return;
        if (!_assistantListening) return;
        didAutoRun = true;
        _assistantFinishListeningAndRun = null;

        // Keep the transcript card visible between "listen" and "run".
        if (mounted) setState(() => _assistantThinking = true);
        await _stopAssistantListening();

        // Give the speech plugin a beat to deliver any final transcript update.
        await Future<void>.delayed(const Duration(milliseconds: 120));

        if (!mounted) return;
        if (session != _assistantListenSession) return;
        await _runAssistant(
          assistantClient: assistantClient,
          baseDate: baseDate,
        );
      }

      // Safely handle haptic feedback (may not be supported on all platforms)
      try {
        await HapticFeedback.selectionClick();
      } catch (_) {
        // Ignore haptic feedback errors
      }

      if (!mounted || _view != _TodayView.editor) return;
      // Clear the old words. An empty attempt must not run the last command
      // again.
      _setAssistantTranscript('');
      setState(() {
        _assistantListening = true;
        _assistantSpeechError = null;
        _assistantSoundLevel01 = 0.0;
      });

      try {
        await _speech.listen(
          pauseFor: const Duration(seconds: 2),
          onSoundLevelChange: (level) {
            if (!mounted) return;
            if (session != _assistantListenSession) return;
            final next = ((level + 2) / 12).clamp(0.0, 1.0);
            final smooth = _assistantSoundLevel01 * 0.65 + next * 0.35;
            setState(() => _assistantSoundLevel01 = smooth);
          },
          listenOptions: SpeechListenOptions(
            listenMode: ListenMode.confirmation,
            partialResults: true,
          ),
          onResult: (result) async {
            if (!mounted) return;
            if (session != _assistantListenSession) return;

            final words = result.recognizedWords.trim();
            if (words.isNotEmpty) {
              _setAssistantTranscript(words);
            }

            // When the engine considers the result final, stop listening and run.
            if (result.finalResult) {
              await finishListeningAndRun();
            }
          },
        );
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _assistantListening = false;
          _assistantSoundLevel01 = 0.0;
          _assistantSpeechError =
              kIsWeb ? _kSpeechUnavailableMessage : _kSpeechRetryMessage;
        });
        _messenger(context).showSnackBar(
          SnackBar(content: Text(_assistantSpeechError!)),
        );
        return;
      }

      // After the engine starts, the status callback ("done") also ends the
      // session. Thus a silent attempt does not stay in "Listening" until
      // the safety net below.
      if (session == _assistantListenSession && _assistantListening) {
        _assistantFinishListeningAndRun = finishListeningAndRun;
      }

      // Safety net: if we never get a finalResult/status, stop + run eventually.
      // This should not normally trigger because `pauseFor` ends listening on silence.
      Future<void>.delayed(const Duration(seconds: 60), () async {
        if (!mounted) return;
        if (session != _assistantListenSession) return;
        if (!_assistantListening) return;
        await finishListeningAndRun();
      });
    } catch (e, stackTrace) {
      // Catch any unhandled exceptions to prevent crashes
      if (!mounted) return;
      setState(() {
        _assistantListening = false;
        _assistantSoundLevel01 = 0.0;
        _assistantSpeechError = _kSpeechUnavailableMessage;
      });
      _messenger(context).showSnackBar(
        SnackBar(
          content: Text(_assistantSpeechError!),
          duration: const Duration(seconds: 4),
        ),
      );
      // Log the error for debugging
      debugPrint('AI button error: $e');
      debugPrint('Stack trace: $stackTrace');
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() => _date = _dateOnly(picked));
  }

  @override
  Widget build(BuildContext context) {
    final now = _dateOnly(TodayScreen.clock());
    final ymd = DateFormat('yyyy-MM-dd').format(_date);
    final isToday = _isSameDay(_date, now);
    final todayYmd = DateFormat('yyyy-MM-dd').format(now);

    // Celebrate once each day when the last Must-Win of today is done.
    // Only a change from "open" counts. Thus a first load of a won day
    // shows nothing. A done task in the Focus tab also counts.
    ref.listen<ScoreSummary>(scoreSummaryProvider(todayYmd), (prev, next) {
      if (next.tally.todayState != DayState.won) {
        // Undone before it settled: no celebration.
        _celebrationTimer?.cancel();
        return;
      }
      if (prev == null) return;
      if (prev.tally.todayState != DayState.open) return;
      _scheduleCelebration(todayYmd);
    });

    // Listen for realtime task changes from other devices.
    // When a change is detected for this date, refresh the task list.
    ref.listen<AsyncValue<TaskChangeEvent?>>(
      taskRealtimeChangesProvider,
      (previous, next) {
        final event = next.value;
        if (event != null && taskChangeAffectsDate(event, ymd)) {
          debugPrint(
            '[TodayScreen] Refreshing tasks due to realtime event: $event',
          );
          ref.read(todayControllerProvider(ymd).notifier).refreshTasks();
        }
      },
    );

    // A new reflection can come from the server (for example, from another
    // device). Show it in the field only when the user does not edit the
    // field. If the field text is not the previous value, the user has a
    // draft, so keep the draft.
    ref.listen<String>(
      todayControllerProvider(ymd).select((d) => d.reflection),
      (previous, next) {
        if (_reflectionFocus.hasFocus) return;
        if (_reflectionController.text == next) return;
        if (_reflectionController.text != (previous ?? '')) return;
        _reflectionController.text = next;
      },
    );

    final today = ref.watch(todayControllerProvider(ymd));
    final showReview =
        isToday && (DayTally.of(today.tasks).allDone || _hour >= 18);
    final controller = ref.read(todayControllerProvider(ymd).notifier);
    final activeSessionAsync = ref.watch(activeFocusSessionProvider);
    final activeSession = activeSessionAsync.value;
    final hasActiveSession = activeSession != null && activeSession.isActive;
    final env = ref.watch(envProvider);
    final supabaseState = ref.watch(supabaseProvider);
    final assistantClient = AssistantClient(
      supabase: supabaseState.client,
      enableRemote: !env.demoMode && supabaseState.isInitialized,
    );
    final taskDetailsRepo = ref.watch(taskDetailsRepositoryProvider);

    // Keep reflection controller in sync when switching dates.
    if (_loadedReflectionForYmd != ymd) {
      _loadedReflectionForYmd = ymd;
      _reflectionStatus = ReflectionStatus.idle;
      _reflectionController.text = today.reflection;
      _expandedTaskIds.clear();
      _rolloverCheckForYmd = null;
      _comebackFuture = null;
      _rolloverInFlight = false;
    }

    // On the device a delete is soft (so Undo can restore it): leave those
    // tasks out of the lists.
    final liveTasks = today.tasks.where((t) => !t.isDeleted);
    final mustWins =
        liveTasks.where((t) => t.type == TodayTaskType.mustWin).toList();
    final niceTodos =
        liveTasks.where((t) => t.type == TodayTaskType.niceToDo).toList();
    TodayTask? focusTask;
    if (today.focusTaskId != null) {
      for (final t in today.tasks) {
        if (t.id == today.focusTaskId) {
          focusTask = t;
          break;
        }
      }
    }
    if (focusTask == null) {
      for (final t in mustWins) {
        if (!t.completed) {
          focusTask = t;
          break;
        }
      }
    }

    final dashboardOrder = ref.watch(dashboardLayoutControllerProvider);
    final dashboardController =
        ref.read(dashboardLayoutControllerProvider.notifier);

    final taskState = ref.watch(todayTasksControllerProvider(ymd));
    if (taskState.loadError || taskState.isLoading) {
      return Scaffold(
        appBar: AppBar(
          title: Text(todayHeaderLabel(_date, TodayScreen.clock())),
          actions: [
            IconButton(
              onPressed: _pickDate,
              tooltip: 'Choose date',
              icon: const Icon(Icons.calendar_month),
            ),
          ],
        ),
        body: taskState.isLoading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                children: [
                  ListTile(
                    title: const Text('Couldn’t load tasks'),
                    trailing: TextButton(
                      onPressed: controller.refreshTasks,
                      child: const Text('Retry'),
                    ),
                  ),
                  if (liveTasks.isNotEmpty)
                    const ListTile(title: Text('Last known tasks · read only')),
                  for (final task in liveTasks)
                    ListTile(
                      title: Text(task.title),
                      leading: Icon(
                        task.completed
                            ? Icons.check_circle
                            : Icons.circle_outlined,
                      ),
                    ),
                ],
              ),
      );
    }
    Future<void> toggle(String id) async {
      final ok = await controller.toggleTaskCompleted(id);
      if (!ok && context.mounted) {
        _messenger(context).showSnackBar(
          const SnackBar(content: Text('Couldn’t save task. Try again.')),
        );
      }
    }

    final shouldOfferRollover =
        isToday && mustWins.isEmpty && niceTodos.isEmpty && !_rolloverInFlight;
    if (shouldOfferRollover && _rolloverCheckForYmd != ymd) {
      _rolloverCheckForYmd = ymd;
      _comebackFuture = controller.findComebackDay();
    }

    /// The comeback card: the open tasks of the last active day.
    ///
    /// After 2+ days away ([ComebackDay.isReturning]) it shows at the top,
    /// above the score card, as a welcome back. Else it shows in Must-Wins.
    Widget buildComebackCard({required bool returning}) {
      if (!(isToday && mustWins.isEmpty && niceTodos.isEmpty)) {
        return const SizedBox.shrink();
      }
      return FutureBuilder<ComebackDay?>(
        future: _comebackFuture,
        builder: (context, snap) {
          final day = snap.data;
          if (snap.connectionState != ConnectionState.done ||
              day == null ||
              day.openTasks.isEmpty ||
              day.isReturning != returning) {
            return const SizedBox.shrink();
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (returning) Gap.h8,
              RolloverCard(
                day: day,
                today: now,
                loading: _rolloverInFlight,
                onPressed: _rolloverInFlight
                    ? null
                    : () async {
                        setState(() => _rolloverInFlight = true);
                        try {
                          final moved =
                              await controller.rolloverTasksFrom(day.ymd);
                          if (!context.mounted) return;
                          _messenger(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                moved == 0
                                    ? 'No tasks to bring over'
                                    : 'Brought over $moved task${moved == 1 ? '' : 's'}',
                              ),
                            ),
                          );
                        } catch (e) {
                          if (!context.mounted) return;
                          _messenger(context).showSnackBar(
                            SnackBar(content: Text(friendlyError(e))),
                          );
                        } finally {
                          if (mounted) {
                            setState(() {
                              _rolloverInFlight = false;
                              _rolloverCheckForYmd = null;
                              _comebackFuture = null;
                            });
                          }
                        }
                      },
              ),
              if (!returning) Gap.h12,
            ],
          );
        },
      );
    }

    Widget buildHeader(
      String title, {
      required bool editing,
      required int index,
      Widget? trailing,
      Widget? progress,
    }) {
      if (progress != null) {
        return _ListSectionHeader(
          title: title,
          progress: progress,
          trailing: editing ? _DashboardDragHandle(index: index) : null,
        );
      }
      Widget? nextTrailing = trailing;
      if (editing) {
        final handle = _DashboardDragHandle(index: index);
        nextTrailing = nextTrailing == null
            ? handle
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  nextTrailing,
                  Gap.w12,
                  handle,
                ],
              );
      }
      return SectionHeader(title: title, trailing: nextTrailing);
    }

    Widget buildSection(
      DashboardSectionId id, {
      required bool editing,
      required int index,
    }) {
      final sectionKey = ValueKey(id.name);

      Widget wrap(Widget child) {
        return RepaintBoundary(
          key: sectionKey,
          child: Padding(
            // 12px vertical rhythm between sections
            padding: const EdgeInsets.only(bottom: AppSpace.s12),
            child: child,
          ),
        );
      }

      Widget fold(String title, String count, Widget child) {
        final open = _expanded.contains(id) ||
            (id == DashboardSectionId.focus &&
                today.focusModeEnabled &&
                !_focusCollapsed);
        void toggle() {
          if (id == DashboardSectionId.reflection && open) {
            _reflectionFocus.unfocus();
          }
          setState(() {
            if (id == DashboardSectionId.focus) _focusCollapsed = open;
            if (open) {
              _expanded.remove(id);
            } else {
              _expanded.add(id);
            }
          });
        }

        return wrap(
          Column(
            children: [
              if (id == DashboardSectionId.reflection && !editing)
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor:
                        Theme.of(context).colorScheme.onSurfaceVariant,
                    textStyle: Theme.of(context).textTheme.bodySmall,
                  ),
                  onPressed: toggle,
                  child: Text(title),
                )
              else
                Card(
                  child: ListTile(
                    title: Text(title),
                    subtitle: MediaQuery.textScalerOf(context).scale(14) > 19
                        ? Text(count)
                        : null,
                    trailing: editing
                        ? _DashboardDragHandle(index: index)
                        : Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (MediaQuery.textScalerOf(context).scale(14) <=
                                  19)
                                Text(count),
                              Icon(
                                open ? Icons.expand_more : Icons.chevron_right,
                              ),
                            ],
                          ),
                    onTap: toggle,
                  ),
                ),
              if (open) child,
            ],
          ),
        );
      }

      switch (id) {
        case DashboardSectionId.date:
          if (editing) {
            return wrap(buildHeader('Day', editing: true, index: index));
          }
          return isToday && mustWins.isEmpty
              ? wrap(buildComebackCard(returning: true))
              : SizedBox.shrink(key: sectionKey);
        case DashboardSectionId.focus:
          // With no Must-Wins, this card has nothing to offer, and the
          // Must-Wins empty state already asks for one. Keep the card while
          // a focus session runs, and in customize mode so the user can
          // move it.
          if (mustWins.isEmpty && !hasActiveSession && !editing) {
            return SizedBox.shrink(key: sectionKey);
          }
          return fold(
            'Next step',
            '',
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Header with compact switch
                SectionHeader(
                  title: 'One thing now',
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Transform.scale(
                        scale: 0.85,
                        child: Switch.adaptive(
                          value: today.focusModeEnabled,
                          onChanged: (v) => controller.setFocusModeEnabled(v),
                        ),
                      ),
                      if (editing) ...[
                        Gap.w8,
                        _DashboardDragHandle(index: index),
                      ],
                    ],
                  ),
                ),
                // The app-blocking focus session (when one runs). This is
                // the same session as the Focus tab, not a separate timer.
                if (hasActiveSession) ...[
                  _ActiveFocusSessionCard(
                    session: activeSession,
                    taskTitle: focusTask?.title,
                  ),
                  Gap.h12,
                ],
                // Content based on focus mode state
                if (!today.focusModeEnabled) ...[
                  // Helper text (muted)
                  Text(
                    'Stuck? Pick one small step for a Must-Win.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                  Gap.h12,
                  // Primary CTA: pick the next step for a Must-Win.
                  PrimaryCTA(
                    label: 'Get started',
                    icon: Icons.play_arrow,
                    onPressed: mustWins.isEmpty
                        ? null
                        : () => controller.setFocusModeEnabled(true),
                  ),
                  if (mustWins.isEmpty) ...[
                    Gap.h4,
                    Text(
                      'Add a Must-Win to get started.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                    ),
                    Gap.h8,
                    // Secondary: Add a Must-Win. Show it only when the day
                    // has no Must-Wins.
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () => _openEditor(TodayTaskType.mustWin),
                        icon: const Icon(Icons.add),
                        label: const Text('Add a Must-Win'),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(double.infinity, 48),
                        ),
                      ),
                    ),
                  ],
                ] else
                  _FocusActionLane(
                    focusTask: focusTask,
                    taskDetailsRepoPresent: taskDetailsRepo != null,
                    ymd: ymd,
                    mustWins: mustWins,
                    onSwitchTask: mustWins.isEmpty
                        ? null
                        : () async {
                            final picked =
                                await _pickFocusTask(context, mustWins);
                            if (!context.mounted) return;
                            if (picked == null) return;
                            await controller.setFocusTaskId(picked);
                          },
                    onExitFocus: () async {
                      await controller.setFocusTaskId(null);
                      await controller.setFocusModeEnabled(false);
                    },
                    onEditStarterStep: (taskId, taskTitle) async {
                      final saved = await showModalBottomSheet<bool>(
                        context: context,
                        showDragHandle: true,
                        isScrollControlled: true,
                        builder: (context) => StarterStepEditorSheet(
                          taskId: taskId,
                          ymd: ymd,
                          taskTitle: taskTitle,
                        ),
                      );
                      if (saved == true && context.mounted) return;
                    },
                    onStartSessionMinutes:
                        hasActiveSession || activeSessionAsync.isLoading
                            ? null
                            : (minutes) => _startFocusSession(
                                  context,
                                  minutes,
                                  taskTitle: focusTask?.title,
                                ),
                    onImStuck: focusTask == null
                        ? null
                        : () {
                            final ft = focusTask;
                            if (ft == null) return;
                            _showImStuckSheet(
                              context,
                              taskId: ft.id,
                              taskTitle: ft.title,
                              onMakeItSmaller: () async {
                                Navigator.of(context).pop();
                                final saved = await showModalBottomSheet<bool>(
                                  context: context,
                                  showDragHandle: true,
                                  isScrollControlled: true,
                                  builder: (context) => StarterStepEditorSheet(
                                    taskId: ft.id,
                                    ymd: ymd,
                                    taskTitle: ft.title,
                                  ),
                                );
                                if (saved == true && context.mounted) {
                                  return;
                                }
                              },
                              onSwitchTask: mustWins.isEmpty
                                  ? null
                                  : () async {
                                      Navigator.of(context).pop();
                                      final picked = await _pickFocusTask(
                                        context,
                                        mustWins,
                                      );
                                      if (!context.mounted) return;
                                      if (picked == null) return;
                                      await controller.setFocusTaskId(picked);
                                    },
                              onExitFocus: () async {
                                Navigator.of(context).pop();
                                await controller.setFocusTaskId(null);
                                await controller.setFocusModeEnabled(false);
                              },
                            );
                          },
                  ),
              ],
            ),
          );

        case DashboardSectionId.quickAdd:
          return wrap(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpace.s16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _quickAddController,
                                focusNode: _quickAddFocus,
                                textInputAction: TextInputAction.done,
                                onSubmitted: (_) => _submitQuickAdd(controller),
                                // Keep the field and the keyboard after an
                                // add, so the next task can be typed at once.
                                // (Disabling it in flight dropped the focus,
                                // and the next typed task was lost.)
                                onEditingComplete: () {},
                                decoration: const InputDecoration(
                                  labelText: 'What’s the task?',
                                  hintText: 'e.g. Send the invoice',
                                ),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(AppSpace.s4),
                              // Always ready: a task typed while another
                              // saves is its own add.
                              child: IconButton.filled(
                                tooltip: 'Add task',
                                onPressed: () => _submitQuickAdd(controller),
                                icon: const Icon(Icons.arrow_upward),
                              ),
                            ),
                          ],
                        ),
                        TextField(
                          controller: _assistantController,
                          focusNode: _assistantFocus,
                          decoration: InputDecoration(
                            labelText: 'Assistant',
                            suffixIcon: ConversationBorder(
                              active: _assistantListening,
                              level: _assistantSoundLevel01,
                              child: IconButton(
                                tooltip: _assistantListening
                                    ? 'Stop listening'
                                    : 'Voice command',
                                icon: Icon(
                                  _assistantListening
                                      ? Icons.mic
                                      : Icons.mic_none,
                                ),
                                onPressed: () =>
                                    _startAssistantListeningAndAutoRun(
                                  assistantClient: assistantClient,
                                  baseDate: _date,
                                ),
                              ),
                            ),
                          ),
                        ),
                        Wrap(
                          children: [
                            TextButton(
                              onPressed: () => showVoiceCommandHelp(context),
                              child: const Text('Examples'),
                            ),
                            TextButton(
                              onPressed: _assistantThinking
                                  ? null
                                  : () => _runAssistant(
                                        assistantClient: assistantClient,
                                        baseDate: _date,
                                      ),
                              child: const Text('Run command'),
                            ),
                          ],
                        ),
                        if (_quickAddStatus != null) ...[
                          Gap.h4,
                          Row(
                            key: const Key('quick_add_status'),
                            children: [
                              Icon(
                                Icons.check,
                                size: 16,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                              Gap.w4,
                              Text(
                                _quickAddStatus!,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ],
                        Gap.h12,
                        Wrap(
                          spacing: AppSpace.s8,
                          runSpacing: AppSpace.s8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            SegmentedButton<TodayTaskType>(
                              showSelectedIcon: false,
                              segments: const [
                                ButtonSegment(
                                  value: TodayTaskType.mustWin,
                                  label: Text('Must-Win'),
                                ),
                                ButtonSegment(
                                  value: TodayTaskType.niceToDo,
                                  label: Text('Nice-to-Do'),
                                ),
                              ],
                              selected: {_quickAddType},
                              onSelectionChanged: (s) {
                                Haptics.selection();
                                setState(() => _quickAddType = s.first);
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );

        case DashboardSectionId.assistant:
          return const SizedBox.shrink();
        case DashboardSectionId.habits:
          return fold(
            'Habits',
            '${today.habits.where((h) => h.completed).length} of ${today.habits.length}',
            Column(
              children: [
                for (final h in today.habits)
                  CheckboxListTile(
                    title: Text(h.name),
                    value: h.completed,
                    onChanged: (value) => controller.setHabitCompleted(
                      habitId: h.id,
                      completed: value!,
                    ),
                  ),
                TextField(
                  controller: _habitAddController,
                  decoration: InputDecoration(
                    labelText: 'New habit',
                    suffixIcon: IconButton(
                      tooltip: 'Add habit',
                      icon: const Icon(Icons.add),
                      onPressed: () async {
                        final name = _habitAddController.text.trim();
                        if (name.isNotEmpty &&
                            await controller.addHabit(name: name) &&
                            mounted) {
                          _habitAddController.clear();
                        }
                      },
                    ),
                  ),
                ),
              ],
            ),
          );

        case DashboardSectionId.trackers:
          return fold(
            'Trackers',
            '',
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TodayTrackersCard(ymd: todayYmd),
              ],
            ),
          );

        case DashboardSectionId.mustWins:
          void addMustWin() => _openEditor(TodayTaskType.mustWin);
          return wrap(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                buildHeader(
                  'Must-Wins',
                  editing: editing,
                  index: index,
                  progress: mustWins.isEmpty
                      ? null
                      : TaskListProgress(
                          done: mustWins.where((t) => t.completed).length,
                          total: mustWins.length,
                          emphasized: true,
                        ),
                ),
                if (mustWins.isEmpty)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      buildComebackCard(returning: false),
                      EmptyStateCard(
                        icon: Icons.flag_outlined,
                        title: 'Pick 1–3 Must-Wins',
                        description: isToday
                            ? 'Must-Wins are the few things that make today a win. Keep it small.'
                            : 'Must-Wins are the few things that make a day a win. Keep it small.',
                        // Three empty slots show the shape of a good day.
                        preview: GhostSlots(onTap: addMustWin),
                        ctaLabel: 'Add a Must-Win',
                        onCtaPressed: addMustWin,
                      ),
                    ],
                  )
                else
                  _TasksCard(
                    onEditor: (draft) => _openEditor(
                      TodayTaskType.mustWin,
                      draft: draft,
                      assistant: true,
                    ),
                    tasks: mustWins,
                    ymd: ymd,
                    // On today, set apart the first Must-Win not done yet.
                    nextTaskId: isToday ? nextMustWinId(mustWins) : null,
                    mustWins: true,
                    addLabel: 'Add a Must-Win',
                    onAdd: (title) => _addInline(
                      context,
                      controller,
                      title,
                      TodayTaskType.mustWin,
                    ),
                    onToggle: toggle,
                    onSetInProgress: controller.setTaskInProgress,
                    onEdit: (id, current) => _editTask(
                      context,
                      id: id,
                      current: current,
                      onSave: controller.updateTaskTitle,
                    ),
                    onDelete: controller.deleteTaskWithUndo,
                    onMove: (id) =>
                        controller.moveTaskType(id, TodayTaskType.niceToDo),
                    onEditStarterStep: (t) async {
                      final saved = await showModalBottomSheet<bool>(
                        context: context,
                        showDragHandle: true,
                        isScrollControlled: true,
                        builder: (context) => StarterStepEditorSheet(
                          taskId: t.id,
                          ymd: ymd,
                          taskTitle: t.title,
                        ),
                      );
                      if (saved == true && context.mounted) return;
                    },
                    expandedTaskIds: _expandedTaskIds,
                    onToggleExpanded: _toggleExpandedTask,
                    onEditDetails: (t) => _openTaskDetailsSheet(
                      context,
                      controller: controller,
                      task: t,
                    ),
                  ),
                Gap.h12,
                if ((isToday || ymd.compareTo(todayYmd) < 0) &&
                    DayTally.of(today.tasks).allDone)
                  PrimaryCTA(
                    onPressed: () => showShareResult(context, _date),
                    icon: Icons.ios_share,
                    label: 'Share your W',
                  )
                else if (showReview)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Close the day',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          Gap.h8,
                          const Text(
                            'Decide what to carry over, pick tomorrow’s Must-Wins and add a reflection.',
                          ),
                          Gap.h12,
                          PrimaryCTA(
                            label: 'Review & finish',
                            onPressed: () => context.push('/today/close'),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  PrimaryCTA(
                    label: hasActiveSession ? 'Resume Focus' : 'Start Focus',
                    icon: Icons.play_arrow,
                    onPressed: () => context.push('/focus'),
                  ),
              ],
            ),
          );

        case DashboardSectionId.niceToDo:
          return fold(
            'Nice-to-Dos',
            '${niceTodos.where((t) => t.completed).length} of ${niceTodos.length}',
            Column(
              children: [
                if (niceTodos.isEmpty)
                  EmptyStateCard(
                    icon: Icons.playlist_add_check_circle_outlined,
                    title: 'Optional wins live here',
                    description:
                        'If you have extra energy, add a few Nice-to-Dos. No guilt if they wait.',
                    ctaLabel: 'Add a Nice-to-Do',
                    // Must-Wins hold the one primary action of the screen.
                    emphasis: mustWins.isEmpty
                        ? EmptyStateEmphasis.secondary
                        : EmptyStateEmphasis.primary,
                    onCtaPressed: () => _openEditor(TodayTaskType.niceToDo),
                  )
                else
                  _TasksCard(
                    onEditor: (draft) => _openEditor(
                      TodayTaskType.niceToDo,
                      draft: draft,
                      assistant: true,
                    ),
                    tasks: niceTodos,
                    ymd: ymd,
                    addLabel: 'Add a Nice-to-Do',
                    onAdd: (title) => _addInline(
                      context,
                      controller,
                      title,
                      TodayTaskType.niceToDo,
                    ),
                    onToggle: toggle,
                    onSetInProgress: controller.setTaskInProgress,
                    onEdit: (id, current) => _editTask(
                      context,
                      id: id,
                      current: current,
                      onSave: controller.updateTaskTitle,
                    ),
                    onDelete: controller.deleteTaskWithUndo,
                    onMove: (id) =>
                        controller.moveTaskType(id, TodayTaskType.mustWin),
                    onEditStarterStep: (t) async {
                      final saved = await showModalBottomSheet<bool>(
                        context: context,
                        showDragHandle: true,
                        isScrollControlled: true,
                        builder: (context) => StarterStepEditorSheet(
                          taskId: t.id,
                          ymd: ymd,
                          taskTitle: t.title,
                        ),
                      );
                      if (saved == true && context.mounted) return;
                    },
                    expandedTaskIds: _expandedTaskIds,
                    onToggleExpanded: _toggleExpandedTask,
                    onEditDetails: (t) => _openTaskDetailsSheet(
                      context,
                      controller: controller,
                      task: t,
                    ),
                  ),
              ],
            ),
          );

        case DashboardSectionId.reflection:
          return fold(
            today.reflection.isEmpty ? 'Add a reflection' : 'Reflection',
            '',
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpace.s16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          controller: _reflectionController,
                          focusNode: _reflectionFocus,
                          minLines: 3,
                          maxLines: 8,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: const InputDecoration(
                            labelText: 'Brain dump (optional)',
                            hintText:
                                'What happened today? What’s one small improvement for tomorrow?',
                            alignLabelWithHint: true,
                          ),
                        ),
                        Gap.h8,
                        TextButton(
                          onPressed: () {
                            if (_reflectionFocus.hasFocus) {
                              _reflectionFocus.unfocus();
                            } else {
                              controller
                                  .setReflection(_reflectionController.text);
                            }
                          },
                          child: const Text('Save reflection'),
                        ),
                        ReflectionStatusRow(
                          status: _reflectionStatus,
                          onDone: () =>
                              FocusManager.instance.primaryFocus?.unfocus(),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
      }
    }

    final tally = DayTally.of(today.tasks);
    final past = ymd.compareTo(todayYmd) < 0;
    final status = tally.allDone
        ? 'W · Won'
        : !tally.hasPlan
            ? 'No plan'
            : past
                ? 'L'
                : '${tally.total - tally.done} left to win';
    final color = tally.allDone
        ? AppTokens.of(context).win
        : past && tally.hasPlan
            ? AppTokens.of(context).loss
            : Theme.of(context).colorScheme.primary;
    if (_view != _TodayView.plan) {
      final editor = _view == _TodayView.editor;
      void back() {
        FocusManager.instance.primaryFocus?.unfocus();
        if (_assistantListening) {
          _assistantListenSession++;
          unawaited(_stopAssistantListening());
        }
        setState(() => _view = _TodayView.plan);
      }

      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) back();
        },
        child: ScaffoldMessenger(
          key: _messengerKey,
          child: AppScaffold(
            title: editor ? 'Add task · $ymd' : 'More',
            leading: BackButton(onPressed: back),
            children: [
              if (editor)
                buildSection(
                  DashboardSectionId.quickAdd,
                  editing: false,
                  index: 0,
                )
              else ...[
                buildSection(
                  DashboardSectionId.focus,
                  editing: false,
                  index: 0,
                ),
                buildSection(
                  DashboardSectionId.trackers,
                  editing: false,
                  index: 1,
                ),
                TextButton(
                  onPressed: () =>
                      _openEditor(TodayTaskType.niceToDo, assistant: true),
                  child: const Text('Assistant'),
                ),
                Wrap(
                  children: [
                    TextButton(
                      onPressed: () => context.push('/all-tasks'),
                      child: const Text('All tasks'),
                    ),
                    if (showReview || past && tally.allDone)
                      TextButton(
                        onPressed: () => context.push('/focus'),
                        child: Text(
                          hasActiveSession ? 'Resume Focus' : 'Start Focus',
                        ),
                      ),
                    if (isToday && tally.allDone)
                      TextButton(
                        onPressed: () => context.push('/today/close'),
                        child: const Text('Review day'),
                      ),
                    TextButton(
                      onPressed: () => setState(() {
                        _view = _TodayView.plan;
                        _isCustomizingDashboard = true;
                      }),
                      child: const Text('Customize dashboard'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      );
    }
    return ScaffoldMessenger(
      key: _messengerKey,
      child: AppScaffold(
        title: 'Today',
        titleWidget: Row(
          children: [
            Expanded(
              child: PopupMenuButton<String>(
                tooltip: 'Change date',
                onSelected: (value) {
                  if (value == 'calendar') {
                    _pickDate();
                    return;
                  }
                  setState(
                    () => _date = value == 'today'
                        ? _dateOnly(now)
                        : shiftCalendarDays(_date, value == 'prev' ? -1 : 1),
                  );
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    enabled: false,
                    child: Text(DateFormat.yMMMMd().format(_date)),
                  ),
                  const PopupMenuItem(
                    value: 'prev',
                    child: Text('Previous day'),
                  ),
                  const PopupMenuItem(
                    value: 'next',
                    child: Text('Next day'),
                  ),
                  const PopupMenuItem(
                    value: 'calendar',
                    child: Text('Pick date'),
                  ),
                  const PopupMenuItem(
                    value: 'today',
                    child: Text('Go to today'),
                  ),
                ],
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '${DateFormat.E().format(_date)} · Day ${YearGrid.dayOfYear(_date)}',
                      maxLines: 3,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ),
              ),
            ),
            Flexible(
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  status,
                  maxLines: 3,
                  style: Theme.of(context)
                      .textTheme
                      .labelLarge
                      ?.copyWith(color: color),
                ),
              ),
            ),
          ],
        ),
        actions: [
          if (_isCustomizingDashboard) ...[
            IconButton(
              tooltip: 'Reset to default order',
              onPressed: dashboardController.resetToDefault,
              icon: const Icon(Icons.restore),
            ),
            TextButton(
              onPressed: () => setState(() => _isCustomizingDashboard = false),
              child: const Text('Done'),
            ),
          ] else
            SettingsAvatar(
              onMore: () => setState(() => _view = _TodayView.more),
            ),
        ],
        body: _isCustomizingDashboard
            ? ReorderableListView.builder(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.s16,
                  AppSpace.s16,
                  AppSpace.s16,
                  AppScaffold.fabClearance,
                ),
                buildDefaultDragHandles: false,
                itemCount: dashboardOrder.length,
                onReorder: dashboardController.onReorder,
                itemBuilder: (context, index) => buildSection(
                  dashboardOrder[index],
                  editing: true,
                  index: index,
                ),
              )
            : null,
        children: _isCustomizingDashboard
            ? const []
            : [
                for (var i = 0; i < dashboardOrder.length; i++)
                  buildSection(dashboardOrder[i], editing: false, index: i),
              ],
      ),
    );
  }

  Future<void> _runAssistant({
    required AssistantClient assistantClient,
    required DateTime baseDate,
  }) async {
    if (_assistantListening) {
      await _stopAssistantListening();
    }
    final transcript = _assistantController.text.trim();
    if (_assistantLoading) return;
    if (transcript.isEmpty) {
      if (!mounted) return;
      setState(() => _assistantThinking = false);
      _messenger(context).showSnackBar(
        _assistantHintSnackBar('No words heard. Tap the mic and try again.'),
      );
      return;
    }

    // Before the first command that can go to the AI, ask for consent.
    // Without consent, the client uses only the parser on the device.
    var client = assistantClient;
    if (client.enableRemote) {
      final allowed = await resolveAssistantAiConsent(
        controller: ref.read(assistantAiConsentProvider.notifier),
        ask: () => showAssistantAiConsentDialog(context),
      );
      if (allowed == null || !mounted) {
        if (mounted) setState(() => _assistantThinking = false);
        return;
      }
      if (!allowed) {
        client =
            AssistantClient(supabase: client.supabase, enableRemote: false);
      }
    }

    setState(() {
      _assistantLoading = true;
      _assistantThinking = true;
    });

    final baseYmd = DateFormat('yyyy-MM-dd').format(baseDate);

    try {
      final translation = await client.translate(
        transcript: transcript,
        baseDateYmd: baseYmd,
      );

      if (!mounted) return;
      setState(() => _assistantThinking = false);

      final hasAction = translation.commands.any(
        (c) => c.kind != 'date.shift' && c.kind != 'date.set',
      );

      // No command: show the reply (for example the "Try: ..." hint), so
      // the user knows what happened.
      if (translation.commands.isEmpty) {
        final say = translation.say.trim();
        _messenger(context).showSnackBar(
          _assistantHintSnackBar(
            '“$transcript”: ${say.isEmpty ? 'No command found.' : say}',
          ),
        );
        return;
      }

      // Preview before executing (builds trust and avoids surprises).
      if (hasAction) {
        final run = await showModalBottomSheet<bool>(
          context: context,
          showDragHandle: true,
          isScrollControlled: true,
          builder: (context) => AssistantPreviewSheet(
            baseDate: baseDate,
            say: translation.say,
            commands: translation.commands,
            transcript: transcript,
            tasksForYmd: (ymd) => ref.read(todayControllerProvider(ymd)).tasks,
            habitsForYmd: (ymd) =>
                ref.read(todayControllerProvider(ymd)).habits,
          ),
        ).then((v) => v == true);
        if (!run) return;
      }

      if (!mounted) return;

      const executor = AssistantExecutor();
      final result = await executor.execute(
        context: context,
        ref: ref,
        baseDate: baseDate,
        onSelectDate: (next) => setState(() => _date = _dateOnly(next)),
        commands: translation.commands,
        confirm: (title, message) => showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(title),
            content: Text(message),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Run'),
              ),
            ],
          ),
        ).then((v) => v == true),
        alreadyPreviewed: hasAction,
      );

      if (!mounted) return;

      // Tell the user when the command moved the shown date.
      final dateMoved = !_isSameDay(_date, baseDate);
      final label = todayHeaderLabel(_date, DateTime.now());
      final relative = const {'Today', 'Tomorrow', 'Yesterday'}.contains(label);
      final dateNote =
          dateMoved ? 'Showing ${relative ? label.toLowerCase() : label}.' : '';

      final parts = <String>[
        if (result.executedCount > 0) 'Done (${result.executedCount}).',
        if (result.errors.isNotEmpty) result.errors.first,
        if (dateNote.isNotEmpty) dateNote,
      ];
      final deletes = result.pendingDeletes;
      if (deletes.isNotEmpty) {
        final what = deletes.length == 1
            ? 'Deleted "${deletes.single.task.title}".'
            : 'Deleted ${deletes.length} tasks.';
        showUndoSnackBar(
          _messenger(context),
          message: [what, ...parts.skip(1)].join(' '),
          onUndo: () {
            for (final d in deletes) {
              unawaited(d.undo());
            }
          },
          commit: () async {
            // Try every delete, then report the first failure.
            Object? failure;
            for (final d in deletes) {
              try {
                await d.commit();
              } catch (e) {
                failure ??= e;
              }
            }
            if (failure != null) throw failure;
          },
          onCommitError: (e) {
            if (!mounted) return;
            _messenger(context).showSnackBar(
              SnackBar(content: Text(friendlyError(e))),
            );
          },
        );
      } else if (parts.isNotEmpty) {
        _messenger(context).showSnackBar(
          SnackBar(content: Text(parts.join(' '))),
        );
      }
    } finally {
      if (mounted) {
        // Clear the words after each run, so the next attempt starts empty.
        _setAssistantTranscript('');
        setState(() {
          _assistantLoading = false;
          _assistantThinking = false;
        });
      }
    }
  }

  SnackBar _assistantHintSnackBar(String message) {
    return SnackBar(
      content: Text(message),
      duration: const Duration(seconds: 6),
      action: SnackBarAction(
        label: 'Examples',
        onPressed: () {
          if (mounted) showVoiceCommandHelp(context);
        },
      ),
    );
  }

  void _openEditor(
    TodayTaskType type, {
    String draft = '',
    bool assistant = false,
  }) {
    if (draft.isNotEmpty) _quickAddController.text = draft;
    setState(() {
      _quickAddType = type;
      _view = _TodayView.editor;
    });
    (assistant ? _assistantFocus : _quickAddFocus).requestFocus();
  }

  /// Adds a task from the add row at the end of a list. Returns whether it
  /// was added.
  Future<bool> _addInline(
    BuildContext context,
    TodayController controller,
    String title,
    TodayTaskType type,
  ) async {
    try {
      final ok = await controller.addTask(title: title, type: type);
      if (ok) Haptics.selection();
      return ok;
    } catch (e) {
      if (context.mounted) {
        _messenger(context).showSnackBar(
          SnackBar(content: Text(friendlyError(e))),
        );
      }
      return false;
    }
  }

  Future<void> _submitQuickAdd(TodayController controller) async {
    // No in-flight guard: the field clears before the save starts, so a
    // second Enter or tap finds it empty and does nothing. A new task typed
    // meanwhile is its own add, not dropped.
    final title = _quickAddController.text;
    if (title.trim().isEmpty) return;
    final type = _quickAddType;
    if (type == TodayTaskType.mustWin &&
        DayTally.of(
              ref
                  .read(
                    todayControllerProvider(
                      DateFormat('yyyy-MM-dd').format(_date),
                    ),
                  )
                  .tasks,
            ).total >=
            3) {
      _messenger(context).showSnackBar(
        const SnackBar(
          content: Text('Three Must-Wins selected. Add a Nice-to-Do instead.'),
        ),
      );
      return;
    }

    // Clear at once and keep the focus: the user can type the next task
    // while this one saves.
    _quickAddController.clear();
    _quickAddFocus.requestFocus();
    try {
      final ok = await controller.addTask(title: title, type: type);
      if (!ok) {
        // Give the text back, unless the user typed something new.
        if (_quickAddController.text.isEmpty) _quickAddController.text = title;
        return;
      }
      if (!mounted) return;
      final message = type == TodayTaskType.mustWin
          ? 'Added to Must-Wins'
          : 'Added to Nice-to-Do';
      _quickAddStatusTimer?.cancel();
      setState(() => _quickAddStatus = message);
      _quickAddStatusTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _quickAddStatus = null);
      });
      unawaited(
        SemanticsService.sendAnnouncement(
          View.of(context),
          message,
          Directionality.of(context),
        ),
      );
    } catch (e) {
      if (_quickAddController.text.isEmpty) _quickAddController.text = title;
      if (!mounted) return;
      _messenger(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e))),
      );
    } finally {
      if (mounted && !_quickAddFocus.hasFocus) _quickAddFocus.requestFocus();
    }
  }

  /// Starts the app-blocking focus session (the same one as the Focus tab)
  /// for [minutes], with the first block list and its default friction.
  Future<void> _startFocusSession(
    BuildContext context,
    int minutes, {
    String? taskTitle,
  }) async {
    if (_sessionStartInFlight) return;
    _sessionStartInFlight = true;
    try {
      final messenger = _messenger(context);
      // The shell's messenger: its snackbars stay visible on the Focus tab.
      final rootMessenger = ScaffoldMessenger.of(context);

      // With no app blocking here (web, desktop), the minutes start the
      // Pomodoro timer on the Focus tab, for the same task.
      final perms = await ref
          .read(restrictionPermissionsProvider.future)
          .then<RestrictionPermissions?>((p) => p, onError: (_) => null);
      if (!context.mounted) return;
      if (perms != null && !perms.isSupported) {
        final started = await ref
            .read(pomodoroTimerControllerProvider.notifier)
            .startFocusFor(minutes: minutes, taskTitle: taskTitle);
        if (!context.mounted) return;
        context.go('/focus');
        rootMessenger.showSnackBar(
          SnackBar(
            content: Text(
              started
                  ? 'Focus timer started ($minutes min)'
                  : 'A focus timer is already running',
            ),
          ),
        );
        return;
      }

      final List<FocusPolicy> policies;
      try {
        policies = await ref.read(focusPolicyListProvider.future);
      } catch (_) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Could not load your block list.')),
        );
        return;
      }
      if (!context.mounted) return;
      if (policies.isEmpty) {
        rootMessenger.showSnackBar(
          const SnackBar(
            content: Text('Choose which apps to block in Focus first.'),
          ),
        );
        context.go('/focus');
        return;
      }
      final policy = policies.first;
      final endsAt = DateTime.now().add(Duration(minutes: minutes));

      final ok = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text('Start a $minutes-minute focus session?'),
              content: Text(
                '${FocusBlockCopy.whatIsBlocked} Block list: ${policy.name}. '
                'The block stays on until ${DateFormat.jm().format(endsAt)}. '
                'To end early, open Focus.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: const Text('Start'),
                ),
              ],
            ),
          ) ??
          false;
      if (!ok || !context.mounted) return;

      final started = await ref
          .read(dumbPhoneSessionGateControllerProvider.notifier)
          .startSession(
            context: context,
            policyId: policy.id,
            duration: Duration(minutes: minutes),
          );
      if (!context.mounted) return;
      if (!started) {
        final error = ref.read(focusStartErrorProvider);
        if (error is NoBlockedAppsSelectedException) {
          await showChooseBlockedAppsDialog(context, ref);
        } else {
          messenger.showSnackBar(
            const SnackBar(content: Text('Could not start the focus session.')),
          );
        }
        return;
      }
      // A session from here has no task-unlock rule, like a Focus tab
      // session with the "0" preset.
      await ref
          .read(activeSessionTaskUnlockControllerProvider.notifier)
          .clear();
      messenger.showSnackBar(
        SnackBar(content: Text('Focus session started ($minutes min)')),
      );
    } finally {
      _sessionStartInFlight = false;
    }
  }

  Future<String?> _pickFocusTask(
    BuildContext context,
    List<TodayTask> mustWins,
  ) async {
    return showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) {
        return SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(AppSpace.s16),
            children: [
              Text(
                'Pick a focus task',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              Gap.h12,
              for (final t in mustWins)
                ListTile(
                  leading: Icon(
                    t.completed
                        ? Icons.check_circle
                        : Icons.radio_button_unchecked,
                  ),
                  title: Text(t.title),
                  onTap: () => Navigator.of(context).pop(t.id),
                ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _voiceEditor() async {
    setState(() => _view = _TodayView.editor);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final client = ref.read(supabaseProvider);
    await _startAssistantListeningAndAutoRun(
      assistantClient: AssistantClient(
        supabase: client.client,
        enableRemote: !ref.read(envProvider).demoMode && client.isInitialized,
      ),
      baseDate: _date,
    );
  }

  Future<void> _editTask(
    BuildContext context, {
    required String id,
    required String current,
    required Future<void> Function(String taskId, String title) onSave,
  }) async {
    var title = current;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Edit task'),
        content: TextFormField(
          initialValue: current,
          onChanged: (value) => title = value,
          autofocus: true,
          decoration: InputDecoration(
            labelText: 'Title',
            suffixIcon: IconButton(
              tooltip: 'Voice command',
              icon: const Icon(Icons.mic_none),
              onPressed: () {
                Navigator.pop(context, false);
                _voiceEditor();
              },
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (saved == true) await onSave(id, title);
  }

  void _toggleExpandedTask(String taskId) {
    setState(() {
      if (_expandedTaskIds.contains(taskId)) {
        _expandedTaskIds.remove(taskId);
      } else {
        _expandedTaskIds.add(taskId);
      }
    });
  }

  Future<void> _openTaskDetailsSheet(
    BuildContext context, {
    required TodayController controller,
    required TodayTask task,
  }) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => TaskDetailsSheet(
        title: task.title,
        initialDetails: task.details ?? '',
        maxLength: TodayController.maxTaskDetailsChars,
        onSave: (next) => controller.updateTaskDetailsText(
          taskId: task.id,
          details: next,
        ),
      ),
    );
    if (saved == true && context.mounted) {
      _messenger(context).showSnackBar(
        const SnackBar(content: Text('Saved')),
      );
    }
  }

  void _showImStuckSheet(
    BuildContext context, {
    required String taskId,
    required String taskTitle,
    required VoidCallback onMakeItSmaller,
    required VoidCallback? onSwitchTask,
    required VoidCallback onExitFocus,
  }) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(AppSpace.s16),
          children: [
            Text(
              'I’m stuck',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
            Gap.h4,
            Text(
              taskTitle,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            Gap.h12,
            ListTile(
              leading: const Icon(Icons.compress),
              title: const Text('Make it smaller'),
              subtitle: const Text('Set a “next 2 minutes” starter step.'),
              onTap: onMakeItSmaller,
            ),
            ListTile(
              leading: const Icon(Icons.swap_horiz),
              title: const Text('Switch task'),
              subtitle: const Text('Pick a different Must-Win.'),
              onTap: onSwitchTask,
            ),
            ListTile(
              leading: const Icon(Icons.exit_to_app),
              title: const Text('Close'),
              onTap: onExitFocus,
            ),
            Gap.h8,
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
          ],
        ),
      ),
    );
  }
}

class _TasksCard extends StatelessWidget {
  const _TasksCard({
    required this.tasks,
    required this.ymd,
    required this.onToggle,
    required this.onSetInProgress,
    required this.onEdit,
    required this.onDelete,
    required this.onMove,
    required this.onEditStarterStep,
    required this.expandedTaskIds,
    required this.onToggleExpanded,
    required this.onEditDetails,
    required this.addLabel,
    required this.onEditor,
    required this.onAdd,
    this.mustWins = false,
    this.nextTaskId,
  });

  final List<TodayTask> tasks;
  final String ymd;
  final Future<void> Function(String taskId) onToggle;
  final Future<void> Function(String taskId, bool inProgress) onSetInProgress;
  final Future<void> Function(String taskId, String currentTitle) onEdit;
  final Future<PendingTaskDelete?> Function(String taskId) onDelete;
  final Future<void> Function(String taskId) onMove;
  final void Function(TodayTask task) onEditStarterStep;
  final Set<String> expandedTaskIds;
  final void Function(String taskId) onToggleExpanded;
  final void Function(TodayTask task) onEditDetails;

  /// The label of the add row at the end of the list.
  final String addLabel;
  final ValueChanged<String> onEditor;
  final Future<bool> Function(String title) onAdd;

  /// The Must-Wins list: accent rings, and a stronger haptic for the last one.
  final bool mustWins;

  /// The task to set apart as the one to do next, if any.
  final String? nextTaskId;

  @override
  Widget build(BuildContext context) {
    final openCount = tasks.where((t) => !t.completed).length;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpace.s4),
        child: Column(
          children: [
            for (final (i, t) in tasks.indexed) ...[
              if (i > 0) const Divider(indent: 64),
              NextMustWinHighlight(
                active: t.id == nextTaskId,
                child: _TaskRow(
                  key: ValueKey('task-row-${t.id}'),
                  task: t,
                  ymd: ymd,
                  isNext: t.id == nextTaskId,
                  emphasized: mustWins,
                  completesList: mustWins && !t.completed && openCount == 1,
                  expanded: expandedTaskIds.contains(t.id),
                  onToggle: onToggle,
                  onSetInProgress: onSetInProgress,
                  onEdit: onEdit,
                  onDelete: onDelete,
                  onMove: onMove,
                  onEditStarterStep: onEditStarterStep,
                  onToggleExpanded: onToggleExpanded,
                  onEditDetails: onEditDetails,
                ),
              ),
            ],
            if (!mustWins || tasks.length < 3) ...[
              const Divider(indent: 64),
              InlineTaskAdd(label: addLabel, onAdd: onAdd, onEditor: onEditor),
            ],
          ],
        ),
      ),
    );
  }
}

/// Offers to bring the open tasks of the last active day to today.
///
/// After 2+ days away it reads as a welcome back, with no word about the
/// days in between.
@visibleForTesting
class RolloverCard extends StatelessWidget {
  const RolloverCard({
    super.key,
    required this.day,
    required this.today,
    required this.loading,
    required this.onPressed,
  });

  final ComebackDay day;
  final DateTime today;
  final bool loading;
  final VoidCallback? onPressed;

  static String title(ComebackDay day) => day.isReturning
      ? 'Welcome back. Here’s what’s still open.'
      : 'Pick up where you left off?';

  static String body(ComebackDay day, DateTime today) {
    final count = day.openTasks.length;
    final label = count == 1 ? '1 open task' : '$count open tasks';
    if (!day.isReturning) return 'You have $label from yesterday.';
    final from = DateTime.tryParse(day.ymd);
    if (from == null) return 'You have $label from your last day.';
    final when = day.daysAgo < 7
        ? DateFormat.EEEE().format(from)
        : DateFormat.MMMd().format(from);
    return 'You have $label from $when. Bring them over, or start fresh.';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title(day),
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            Gap.h8,
            Text(
              body(day, today),
              style: theme.textTheme.bodyMedium,
            ),
            Gap.h16,
            FilledButton.icon(
              onPressed: onPressed,
              icon: loading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.call_made),
              label: Text(loading ? 'Bringing…' : 'Bring to today'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shows the words that the app heard, above the voice button.
///
/// The card shows while the app listens and while it interprets the
/// command. Thus the user can see a mishearing before anything changes.
class _ListSectionHeader extends StatelessWidget {
  const _ListSectionHeader({
    required this.title,
    required this.progress,
    this.trailing,
  });

  final String title;
  final Widget progress;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.s8),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: AppSpace.s12,
              runSpacing: AppSpace.s4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Semantics(
                  container: true,
                  header: true,
                  child: Text(
                    title,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.2,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
                Semantics(container: true, child: progress),
              ],
            ),
          ),
          if (trailing != null) ...[Gap.w8, trailing!],
        ],
      ),
    );
  }
}

class _DashboardDragHandle extends StatelessWidget {
  const _DashboardDragHandle({required this.index});

  final int index;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ReorderableDragStartListener(
      index: index,
      child: Semantics(
        button: true,
        label: 'Drag to reorder section',
        child: Container(
          width: 44,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: scheme.surfaceContainerHighest.withOpacity(0.25),
            border: Border.all(color: Theme.of(context).dividerColor),
          ),
          child: Icon(
            Icons.drag_handle,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({
    super.key,
    required this.task,
    required this.ymd,
    required this.expanded,
    required this.onToggle,
    required this.onSetInProgress,
    required this.onEdit,
    required this.onDelete,
    required this.onMove,
    required this.onEditStarterStep,
    required this.onToggleExpanded,
    required this.onEditDetails,
    this.isNext = false,
    this.emphasized = false,
    this.completesList = false,
  });

  final TodayTask task;
  final String ymd;
  final bool expanded;

  /// Whether this row is the next Must-Win. It then shows a "Next" label.
  final bool isNext;

  /// A Must-Win row: the check ring is in the accent colour.
  final bool emphasized;

  /// Checking this row finishes every Must-Win of the day.
  final bool completesList;
  final Future<void> Function(String taskId) onToggle;
  final Future<void> Function(String taskId, bool inProgress) onSetInProgress;
  final Future<void> Function(String taskId, String currentTitle) onEdit;
  final Future<PendingTaskDelete?> Function(String taskId) onDelete;
  final Future<void> Function(String taskId) onMove;
  final void Function(TodayTask task) onEditStarterStep;
  final void Function(String taskId) onToggleExpanded;
  final void Function(TodayTask task) onEditDetails;

  bool get _hasDetails => (task.details ?? '').trim().isNotEmpty;

  void _toggle() {
    if (!task.completed) {
      // The last Must-Win wins the day: a stronger tap.
      completesList ? Haptics.medium() : Haptics.light();
    } else {
      Haptics.selection();
    }
    onToggle(task.id);
  }

  /// Deletes the task at once and offers Undo for a few seconds.
  Future<void> _deleteWithUndo(BuildContext context) async {
    // The row leaves the tree with the delete, so take the messenger first.
    final messenger = ScaffoldMessenger.of(context);
    try {
      final pending = await onDelete(task.id);
      if (pending == null) return;
      showUndoSnackBar(
        messenger,
        message: 'Deleted “${task.title}”',
        onUndo: () => unawaited(pending.undo()),
        commit: pending.commit,
        onCommitError: (e) => messenger.showSnackBar(
          SnackBar(content: Text(friendlyError(e))),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppTokens.of(context);
    final showInProgress = task.inProgress && !task.completed;
    final goalYmd = (task.goalYmd ?? '').trim();
    final hasGoal = goalYmd.isNotEmpty;

    String goalLabel() {
      try {
        final dt = DateTime.parse(goalYmd);
        return DateFormat('MMM d').format(dt);
      } catch (_) {
        return goalYmd;
      }
    }

    bool isOverdue() {
      if (!hasGoal || task.completed) return false;
      try {
        final goal = DateTime.parse(goalYmd);
        final day = DateTime.parse(ymd);
        final goalDate = DateTime(goal.year, goal.month, goal.day);
        final dayDate = DateTime(day.year, day.month, day.day);
        return goalDate.isBefore(dayDate);
      } catch (_) {
        return false;
      }
    }

    final overdue = isOverdue();
    final dueColor =
        overdue ? theme.colorScheme.error : theme.colorScheme.onSurfaceVariant;
    final metaStyle = theme.textTheme.bodySmall;

    Widget meta(IconData icon, String text, Color color, {bool bold = false}) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          Gap.w4,
          Flexible(
            child: Text(
              text,
              style: metaStyle?.copyWith(
                color: color,
                fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ],
      );
    }

    final hasMeta =
        isNext || showInProgress || hasGoal || (_hasDetails && !task.completed);

    Future<void> edit() async {
      final value = await showModalBottomSheet<String>(
        context: context,
        builder: (context) => SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  title: Text(task.title),
                  subtitle: const Text('Task details'),
                  onTap: () => Navigator.pop(context, 'task'),
                ),
                for (final (action, label) in [
                  ('edit', 'Edit'),
                  ('details', _hasDetails ? 'Edit note' : 'Add note'),
                  if (_hasDetails)
                    ('note', expanded ? 'Hide note' : 'Show note'),
                  (
                    'move',
                    task.type == TodayTaskType.mustWin
                        ? 'Move to Nice-to-Do'
                        : 'Move to Must-Win'
                  ),
                  (
                    'progress',
                    task.inProgress ? 'Clear in progress' : 'Mark in progress'
                  ),
                  ('starterStep', 'Starter step'),
                  ('delete', 'Delete'),
                ])
                  ListTile(
                    title: Text(label),
                    onTap: () => Navigator.pop(context, action),
                  ),
              ],
            ),
          ),
        ),
      );
      if (!context.mounted || value == null) return;
      if (value == 'task') {
        await context.push('/today/task/${task.id}?ymd=$ymd');
        return;
      }
      if (value == 'note') {
        onToggleExpanded(task.id);
        return;
      }
      // Run a menu action. If it fails, show a friendly message
      // instead of an unhandled error.
      Future<bool> runOrShowError(
        Future<void> Function() action,
      ) async {
        try {
          await action();
          return true;
        } catch (e) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(friendlyError(e))),
            );
          }
          return false;
        }
      }

      switch (value) {
        case 'progress':
          final next = !task.inProgress;
          try {
            await onSetInProgress(task.id, next);
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    next ? 'Marked in progress' : 'Cleared in progress',
                  ),
                ),
              );
            }
          } catch (e) {
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(friendlyError(e))),
              );
            }
          }
          break;
        case 'starterStep':
          onEditStarterStep(task);
          break;
        case 'details':
          onEditDetails(task);
          break;
        case 'edit':
          await runOrShowError(() => onEdit(task.id, task.title));
          break;
        case 'move':
          await runOrShowError(() => onMove(task.id));
          break;
        case 'delete':
          if (context.mounted) await _deleteWithUndo(context);
          break;
      }
    }

    final row = Semantics(
      container: true,
      checked: task.completed,
      label: 'Complete ${task.title}',
      onTap: _toggle,
      onLongPress: edit,
      customSemanticsActions: {
        const CustomSemanticsAction(label: 'Edit task'): edit,
        const CustomSemanticsAction(label: 'Delete task'): () =>
            _deleteWithUndo(context),
      },
      child: Column(
        children: [
          ListTile(
            contentPadding: const EdgeInsets.only(
              left: AppSpace.s8,
              right: AppSpace.s4,
            ),
            minVerticalPadding: AppSpace.s12,
            horizontalTitleGap: AppSpace.s12,
            leading: ExcludeSemantics(
              child: IgnorePointer(
                child: CompletionCheck(
                  value: task.completed,
                  emphasized: emphasized,
                  // A name per row: "Complete Send the invoice".
                  semanticLabel: 'Complete ${task.title}',
                  onChanged: (_) => _toggle(),
                ),
              ),
            ),
            title: AnimatedDefaultTextStyle(
              duration: kMotionShort,
              curve: kMotionCurve,
              style: task.completed
                  ? theme.textTheme.bodyLarge!.copyWith(
                      decoration: TextDecoration.lineThrough,
                      decorationColor: tokens.muted,
                      color: tokens.muted,
                    )
                  : theme.textTheme.bodyLarge!.copyWith(
                      fontWeight: emphasized ? FontWeight.w600 : null,
                    ),
              child: Text(task.title),
            ),
            subtitle: hasMeta
                ? Padding(
                    padding: const EdgeInsets.only(top: AppSpace.s4),
                    child: Wrap(
                      spacing: AppSpace.s12,
                      runSpacing: AppSpace.s4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (isNext) const NextMustWinLabel(),
                        if (showInProgress)
                          meta(
                            Icons.timelapse,
                            'In progress',
                            theme.colorScheme.primary,
                            bold: true,
                          ),
                        if (hasGoal)
                          meta(
                            Icons.event,
                            'Due ${goalLabel()}',
                            dueColor,
                            bold: overdue,
                          ),
                        if (_hasDetails && !task.completed)
                          meta(
                            Icons.sticky_note_2_outlined,
                            'Note',
                            theme.colorScheme.onSurfaceVariant,
                          ),
                      ],
                    ),
                  )
                : null,
            onTap: _toggle,
            onLongPress: edit,
          ),
          if (expanded && _hasDetails)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                64,
                0,
                AppSpace.s16,
                AppSpace.s12,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    task.details!.trim(),
                    maxLines: 6,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  Gap.h8,
                  Row(
                    children: [
                      TextButton(
                        onPressed: () => onEditDetails(task),
                        child: const Text('Edit note'),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () => onToggleExpanded(task.id),
                        child: const Text('Hide'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );

    // Swipe right for editing, left for delete with Undo.
    // A long press opens the same options without a swipe.
    return Dismissible(
      key: ValueKey('swipe-${task.id}'),
      dismissThresholds: const {
        DismissDirection.startToEnd: 0.3,
        DismissDirection.endToStart: 0.4,
      },
      background: _SwipeBackground(
        alignment: Alignment.centerLeft,
        color: task.completed ? tokens.muted : tokens.win,
        foreground: task.completed ? theme.colorScheme.surface : tokens.onWin,
        icon: Icons.edit_outlined,
        label: 'Edit',
      ),
      secondaryBackground: _SwipeBackground(
        alignment: Alignment.centerRight,
        color: theme.colorScheme.error,
        foreground: theme.colorScheme.onError,
        icon: Icons.delete_outline,
        label: 'Delete',
      ),
      confirmDismiss: (direction) async {
        if (direction == DismissDirection.startToEnd) {
          await edit();
          // The row stays; only its state changes.
          return false;
        }
        return true;
      },
      onDismissed: (_) => _deleteWithUndo(context),
      child: row,
    );
  }
}

/// What shows behind a task row while it is swiped.
class _SwipeBackground extends StatelessWidget {
  const _SwipeBackground({
    required this.alignment,
    required this.color,
    required this.foreground,
    required this.icon,
    required this.label,
  });

  final Alignment alignment;
  final Color color;
  final Color foreground;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context)
        .textTheme
        .labelLarge
        ?.copyWith(color: foreground, fontWeight: FontWeight.w700);
    return ColoredBox(
      color: color,
      child: Align(
        alignment: alignment,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.s24),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: foreground),
              Gap.w8,
              Text(label, style: style),
            ],
          ),
        ),
      ),
    );
  }
}

class _FocusActionLane extends ConsumerWidget {
  const _FocusActionLane({
    required this.focusTask,
    required this.taskDetailsRepoPresent,
    required this.ymd,
    required this.mustWins,
    required this.onSwitchTask,
    required this.onExitFocus,
    required this.onEditStarterStep,
    required this.onStartSessionMinutes,
    required this.onImStuck,
  });

  final TodayTask? focusTask;
  final bool taskDetailsRepoPresent;
  final String ymd;
  final List<TodayTask> mustWins;

  final VoidCallback? onSwitchTask;
  final Future<void> Function() onExitFocus;
  final Future<void> Function(String taskId, String taskTitle)
      onEditStarterStep;

  /// Starts the app-blocking focus session. Null while one runs.
  final void Function(int minutes)? onStartSessionMinutes;
  final VoidCallback? onImStuck;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final task = focusTask;
    final theme = Theme.of(context);
    final blocksApps =
        ref.watch(restrictionPermissionsProvider).value?.isSupported ?? !kIsWeb;

    if (task == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            mustWins.isEmpty
                ? 'Add a Must-Win first.'
                : 'No Must-Wins left. Nice work.',
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          Gap.h12,
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onSwitchTask,
                  icon: const Icon(Icons.swap_horiz),
                  label: const Text('Switch task'),
                ),
              ),
              Gap.w8,
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => onExitFocus(),
                  icon: const Icon(Icons.close),
                  label: const Text('Close'),
                ),
              ),
            ],
          ),
        ],
      );
    }

    String starterStep = task.starterStep ?? '';
    if (taskDetailsRepoPresent) {
      final detailsAsync = ref.watch(taskDetailsProvider(task.id));
      starterStep = detailsAsync.value?.nextStep ?? '';
    }
    final hasStarterStep = starterStep.trim().isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(AppSpace.s12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: theme.colorScheme.primaryContainer.withOpacity(0.35),
            border: Border.all(color: theme.dividerColor.withOpacity(0.4)),
          ),
          child: SelectionArea(
            child: Text(
              task.title,
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ),
        Gap.h12,
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(AppSpace.s12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: theme.dividerColor.withOpacity(0.5)),
            color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Starter step (next 2 minutes)',
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              Gap.h8,
              if (hasStarterStep)
                Text(
                  starterStep.trim(),
                  style: theme.textTheme.bodyMedium,
                )
              else
                Text(
                  'Add a tiny next step so it’s obvious what to do.',
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              Gap.h8,
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: () => onEditStarterStep(task.id, task.title),
                  icon: Icon(hasStarterStep ? Icons.edit : Icons.add),
                  label: Text(
                    hasStarterStep ? 'Edit starter step' : 'Add starter step',
                  ),
                ),
              ),
            ],
          ),
        ),
        Gap.h12,
        // Action lane: one row of focus-session lengths (hidden while a
        // session runs, since the card above shows it), then one row of
        // secondary actions. Equal widths keep both rows even.
        if (onStartSessionMinutes != null) ...[
          Text(
            // On web and desktop the minutes start a timer: nothing is
            // blocked there.
            blocksApps
                ? 'Start a focus session (minutes, blocks apps)'
                : 'Start a focus timer (minutes)',
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          Gap.h8,
          Row(
            children: [
              for (final (i, m) in const [15, 25, 45, 60].indexed) ...[
                if (i > 0) Gap.w8,
                Expanded(
                  // 25 minutes is the usual session, so it is the primary
                  // button.
                  child: m == 25
                      ? FilledButton(
                          style: _kTimerPresetStyle,
                          onPressed: () => onStartSessionMinutes!(m),
                          child: Text('$m'),
                        )
                      : OutlinedButton(
                          style: _kTimerPresetStyle,
                          onPressed: () => onStartSessionMinutes!(m),
                          child: Text('$m'),
                        ),
                ),
              ],
            ],
          ),
          Gap.h8,
        ],
        Row(
          children: [
            Expanded(
              child: _FocusLaneAction(
                icon: Icons.help_outline,
                label: 'I’m stuck',
                onPressed: onImStuck,
              ),
            ),
            Expanded(
              child: _FocusLaneAction(
                icon: Icons.swap_horiz,
                label: 'Switch task',
                onPressed: onSwitchTask,
              ),
            ),
            Expanded(
              child: _FocusLaneAction(
                icon: Icons.close,
                label: 'Close',
                onPressed: () => onExitFocus(),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

const ButtonStyle _kTimerPresetStyle = ButtonStyle(
  padding: WidgetStatePropertyAll(EdgeInsets.zero),
  minimumSize: WidgetStatePropertyAll(Size(0, 44)),
);

/// A compact secondary action: an icon above a short label. Three of these
/// share one row with equal widths.
class _FocusLaneAction extends StatelessWidget {
  const _FocusLaneAction({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: AppSpace.s8),
        minimumSize: const Size(0, 56),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 20),
          Gap.h4,
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ],
      ),
    );
  }
}

/// Shows the running app-blocking focus session: time left, the task, and
/// a link to the Focus tab, where the session can end early (with its
/// friction rules).
class _ActiveFocusSessionCard extends ConsumerStatefulWidget {
  const _ActiveFocusSessionCard({
    required this.session,
    this.taskTitle,
  });

  final FocusSession session;
  final String? taskTitle;

  @override
  ConsumerState<_ActiveFocusSessionCard> createState() =>
      _ActiveFocusSessionCardState();
}

class _ActiveFocusSessionCardState
    extends ConsumerState<_ActiveFocusSessionCard> {
  String? _didReconcileForSessionId;

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final now = ref.watch(nowTickerProvider).value ?? DateTime.now();
    final remainingRaw = session.plannedEndAt.difference(now);
    final remaining = remainingRaw.isNegative ? Duration.zero : remainingRaw;
    final totalSeconds =
        session.plannedEndAt.difference(session.startedAt).inSeconds;
    final elapsedSeconds = now.difference(session.startedAt).inSeconds;
    final progress = totalSeconds > 0
        ? (elapsedSeconds / totalSeconds).clamp(0.0, 1.0)
        : 0.0;

    // End the session when its time is up, as the Focus tab does.
    if (remaining == Duration.zero && _didReconcileForSessionId != session.id) {
      _didReconcileForSessionId = session.id;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.read(activeFocusSessionProvider.notifier).reconcileIfExpired();
      });
    }

    final theme = Theme.of(context);
    final title = (widget.taskTitle ?? '').trim();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.s12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: theme.colorScheme.primaryContainer.withOpacity(0.35),
        border: Border.all(color: theme.dividerColor.withOpacity(0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.lock_outline, color: theme.colorScheme.primary),
              Gap.w8,
              Expanded(
                child: Text(
                  'Focus session',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                'Apps blocked',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
          Gap.h8,
          Center(
            child: Text(
              _formatRemaining(remaining),
              style: theme.textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          if (title.isNotEmpty) ...[
            Gap.h4,
            Center(
              child: Text(
                title,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ],
          Gap.h8,
          LinearProgressIndicator(value: progress),
          Gap.h8,
          Row(
            children: [
              Expanded(
                child: Text(
                  'Ends at ${DateFormat.jm().format(session.plannedEndAt)}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => context.go('/focus'),
                child: const Text('Open Focus'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _formatRemaining(Duration d) {
    final total = d.inSeconds.clamp(0, 48 * 60 * 60);
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    final ss = s.toString().padLeft(2, '0');
    if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:$ss';
    return '$m:$ss';
  }
}
