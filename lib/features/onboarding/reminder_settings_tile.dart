import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../platform/notifications/notification_service.dart';
import '../../ui/spacing.dart';
import 'onboarding_store.dart';

/// The Settings row for the daily planning reminder.
class ReminderSettingsTile extends ConsumerStatefulWidget {
  const ReminderSettingsTile({super.key});

  @override
  ConsumerState<ReminderSettingsTile> createState() =>
      _ReminderSettingsTileState();
}

class _ReminderSettingsTileState extends ConsumerState<ReminderSettingsTile> {
  @override
  Widget build(BuildContext context) {
    final store = ref.watch(onboardingStoreProvider);
    final time = store.reminderTime;
    final label = MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay(hour: time.hour, minute: time.minute),
    );
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Daily reminder'),
      subtitle: Text(store.reminderEnabled ? 'Every day at $label' : 'Off'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () async {
        await showModalBottomSheet<void>(
          context: context,
          showDragHandle: true,
          builder: (_) => const _ReminderSheet(),
        );
        if (mounted) setState(() {});
      },
    );
  }
}

class _ReminderSheet extends ConsumerStatefulWidget {
  const _ReminderSheet();

  @override
  ConsumerState<_ReminderSheet> createState() => _ReminderSheetState();
}

class _ReminderSheetState extends ConsumerState<_ReminderSheet> {
  late final OnboardingStore _store = ref.read(onboardingStoreProvider);
  late bool _enabled = _store.reminderEnabled;
  late ReminderTime _time = _store.reminderTime;
  var _busy = false;
  String? _message;
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _onTimeChanged(ReminderTime time) {
    setState(() => _time = time);
    _debounce?.cancel();
    // The picker reports each step of a scroll. Schedule once it stops.
    _debounce = Timer(const Duration(milliseconds: 500), () {
      unawaited(_apply(enabled: true, time: time));
    });
  }

  Future<void> _apply({required bool enabled, required ReminderTime time}) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    final notifications = ref.read(notificationServiceProvider);
    var on = enabled;
    try {
      if (on) {
        final granted = await notifications.requestPermission();
        if (granted) {
          await notifications.scheduleDailyReminder(
            hour: time.hour,
            minute: time.minute,
          );
        } else {
          on = false;
          _message = 'Notifications are off for Win the Year. Turn them on '
              'in the iOS Settings app, then try again.';
        }
      } else {
        await notifications.cancelDailyReminder();
      }
    } catch (_) {
      on = false;
      _message = 'Couldn’t set the reminder. Try again.';
    }
    await _store.setReminder(enabled: on, time: time);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _enabled = on;
      _time = time;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpace.s16,
          0,
          AppSpace.s16,
          AppSpace.s16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Daily reminder'),
              subtitle: const Text('One notification to plan your day'),
              value: _enabled,
              onChanged:
                  _busy ? null : (v) => _apply(enabled: v, time: _time),
            ),
            if (_enabled)
              SizedBox(
                height: 180,
                child: CupertinoDatePicker(
                  mode: CupertinoDatePickerMode.time,
                  minuteInterval: 5,
                  initialDateTime:
                      DateTime(2000, 1, 1, _time.hour, _time.minute),
                  onDateTimeChanged: (d) => _onTimeChanged(
                    ReminderTime(hour: d.hour, minute: d.minute),
                  ),
                ),
              ),
            if (_message != null) ...[
              Gap.h8,
              Text(
                _message!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
