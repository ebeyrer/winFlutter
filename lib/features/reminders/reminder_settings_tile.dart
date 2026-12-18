import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../app/theme.dart';
import '../../platform/notifications/notification_service.dart';
import '../../platform/push/push_notification_service.dart';
import '../../ui/spacing.dart';
import '../../ui/platform_copy.dart';
import '../onboarding/onboarding_store.dart';
import 'planner.dart';
import 'reminders.dart';

class ReminderSettingsTile extends ConsumerStatefulWidget {
  const ReminderSettingsTile({super.key});
  @override
  ConsumerState<ReminderSettingsTile> createState() => _SettingsState();
}

class _SettingsState extends ConsumerState<ReminderSettingsTile> {
  late final AppLifecycleListener _life;
  bool _busy = false, _denied = false;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(
      onResume: () {
        ref.invalidate(notificationAuthStatusProvider);
        setState(() => _denied = false);
      },
    );
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  Future<void> _save(Reminder kind, Slot slot, {bool request = false}) async {
    final prefs = ref.read(sharedPreferencesProvider);
    final store = ref.read(onboardingStoreProvider);
    setState(() => _busy = true);
    try {
      if (request) {
        final granted =
            await ref.read(notificationServiceProvider).requestPermission();
        if (!mounted) return;
        ref.invalidate(notificationAuthStatusProvider);
        _denied = !granted;
        if (!granted) return;
      }
      if (kind == Reminder.morning) {
        await store.setReminder(
          enabled: slot.enabled,
          time: ReminderTime(
            hour: slot.minutes ~/ 60,
            minute: slot.minutes % 60,
          ),
        );
      } else {
        await prefs.setInt('reminder.${kind.name}.minutes', slot.minutes);
        await prefs.setBool('reminder.${kind.name}.enabled', slot.enabled);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Couldn’t save the reminder. Try again.'),
          ),
        );
      }
    } finally {
      if (mounted) {
        ref.invalidate(reminderSettingsProvider);
        setState(() => _busy = false);
      }
    }
  }

  Widget _row(Reminder kind, Slot slot, bool blocked) {
    final (label, detail, icon) = switch (kind) {
      Reminder.morning => (
          'Morning',
          'Pick your Must-Wins if none are set',
          Icons.wb_twilight_outlined
        ),
      Reminder.afternoon => (
          'Afternoon',
          'Only if you still have Must-Wins left',
          Icons.wb_sunny_outlined
        ),
      Reminder.evening => (
          'Evening',
          'Close the day and reflect',
          Icons.nights_stay_outlined
        ),
    };
    final time = TimeOfDay(hour: slot.minutes ~/ 60, minute: slot.minutes % 60);
    final formatted = time.format(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile.adaptive(
          key: Key('reminder_${kind.name}'),
          contentPadding: EdgeInsets.zero,
          title: Text(label, style: theme.textTheme.titleMedium),
          subtitle: Text(detail),
          value: slot.enabled,
          onChanged: _busy
              ? null
              : (v) =>
                  _save(kind, (enabled: v, minutes: slot.minutes), request: v),
        ),
        Semantics(
          label: '$label reminder time',
          child: TextButton.icon(
            icon: Icon(icon, size: 20),
            label: Text(
              slot.enabled &&
                      !blocked &&
                      ref.watch(reminderSettingsProvider).quiet.isEmpty
                  ? 'Every day at $formatted'
                  : formatted,
            ),
            onPressed: _busy
                ? null
                : () async {
                    final picked = await showTimePicker(
                      context: context,
                      initialTime: time,
                      helpText: '$label reminder',
                    );
                    if (picked != null && mounted) {
                      await _save(
                        kind,
                        (
                          enabled: slot.enabled,
                          minutes: picked.hour * 60 + picked.minute
                        ),
                      );
                    }
                  },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(reminderSettingsProvider);
    final blocked = _denied ||
        settings.slots.values.any((s) => s.enabled) &&
            ref.watch(notificationAuthStatusProvider).value ==
                NotificationAuthStatus.denied;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (blocked) ...[
          Text(
            _denied
                ? 'Notifications are off for Win the Year.'
                : 'Off in iOS Settings',
          ),
          OutlinedButton(
            key: const Key('reminder_open_settings'),
            onPressed: () async {
              final opened = await ref
                  .read(pushNotificationServiceProvider)
                  .openNotificationSettings();
              if (!opened && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      'Allow Win the Year notifications $notificationSettingsPlace.',
                    ),
                  ),
                );
              }
            },
            child: const Text('Open Settings'),
          ),
        ],
        for (final kind in Reminder.values) ...[
          _row(kind, settings.slots[kind]!, blocked),
          const Divider(),
        ],
        Gap.h8,
        Text('Quiet days', style: Theme.of(context).textTheme.titleMedium),
        Gap.h8,
        Wrap(
          spacing: AppSpace.s4,
          runSpacing: AppSpace.s8,
          children: [
            for (int day = 1; day <= 7; day++)
              FilterChip(
                showCheckmark: false,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                labelPadding: EdgeInsets.zero,
                label: Text(
                  DateFormat.E()
                      .format(DateTime(2024, 1, day))
                      .characters
                      .first,
                  semanticsLabel:
                      DateFormat.EEEE().format(DateTime(2024, 1, day)),
                ),
                selected: settings.quiet.contains(day),
                onSelected: (selected) {
                  final days = {...settings.quiet};
                  if (selected) {
                    days.add(day);
                  } else {
                    days.remove(day);
                  }
                  ref.read(sharedPreferencesProvider).setStringList(
                        'reminder.quiet',
                        days.map((d) => '$d').toList(),
                      );
                  ref.invalidate(reminderSettingsProvider);
                },
              ),
          ],
        ),
        Gap.h8,
        Text(
          'No reminders on selected days or during Focus.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        Gap.h8,
      ],
    );
  }
}
