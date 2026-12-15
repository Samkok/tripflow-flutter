import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/haptics.dart';
import '../core/lines.dart';
import '../core/theme.dart';
import '../models/trip.dart';
import '../services/analytics_service.dart';
import '../services/notification_service.dart';
import '../services/trip_reminders.dart';
import 'app_toast.dart';

/// "Remind me on the morning of each day?" (flow plan 4.3, "Account,
/// prompts and paywall", point 4): offered once per dated trip, after a
/// route, when nothing else was asked. [preview] is the trip's first
/// reminder, shown as it will arrive. True for "Remind me".
Future<bool?> showRemindersOfferSheet(
  BuildContext context, {
  required Trip trip,
  TripReminder? preview,
}) {
  AppHaptics.tick();
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppTheme.sheetBarrierColor(context),
    builder: (_) => RemindersOfferSheet(trip: trip, preview: preview),
  );
}

class RemindersOfferSheet extends StatelessWidget {
  const RemindersOfferSheet({super.key, required this.trip, this.preview});

  final Trip trip;
  final TripReminder? preview;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final preview = this.preview;
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppTheme.sheetBorderColor(context)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: p.rule,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Text('REMINDERS', style: LinesType.eyebrow(p.quiet)),
            const SizedBox(height: 4),
            Text(
              'Remind me on the morning of each day?',
              key: const ValueKey('reminders-title'),
              style: LinesType.heading(p.ink),
            ),
            const SizedBox(height: 6),
            Text(
              'At 8:00 on each day of ${trip.name.trim()}, a note with that '
              "day's stops. Tap it to open the day.",
              style: LinesType.body(p.quiet),
            ),
            if (preview != null) ...[
              const SizedBox(height: 14),
              Container(
                key: const ValueKey('reminders-preview'),
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                decoration: BoxDecoration(
                  border: Border.all(color: p.rule, width: 1.5),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Icon(Icons.notifications_none_rounded,
                          size: 18, color: p.ink),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            preview.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style:
                                LinesType.body(p.ink, weight: FontWeight.w600),
                          ),
                          const SizedBox(height: 2),
                          Text(preview.body, style: LinesType.body(p.quiet)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _morningLabel(preview.at),
                      style: LinesType.body(p.quiet, size: 12),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const ValueKey('reminders-yes'),
                onPressed: () => Navigator.of(context).pop(true),
                icon: const Icon(Icons.notifications_active_outlined, size: 18),
                label: const Text('Remind me'),
              ),
            ),
            const SizedBox(height: 4),
            SizedBox(
              width: double.infinity,
              child: TextButton(
                key: const ValueKey('reminders-no'),
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Not now'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "16 Dec, 8:00".
String _morningLabel(DateTime at) {
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${at.day} ${months[at.month - 1]}, $tripReminderHour:00';
}

/// Turns [trip]'s morning reminders on, asking the phone for notifications
/// first (the same as switching them on in Settings). True when they are
/// on. [source] = offer or menu.
Future<bool> turnOnTripReminders(
  BuildContext context,
  WidgetRef ref,
  Trip trip, {
  required String source,
}) async {
  final reminders = ref.read(tripRemindersProvider.notifier);
  final granted = await NotificationService().enableNotifications();
  if (!granted) {
    AnalyticsService.instance
        .remindersAnswered(answer: 'blocked', source: source);
    if (context.mounted) {
      AppToast.info(
        context,
        "VoyZa's notifications are off in your phone's Settings, so "
        "reminders can't come. Turn them on there first.",
      );
    }
    return false;
  }
  await reminders.setOn(trip.id, true);
  AnalyticsService.instance.remindersAnswered(answer: 'on', source: source);
  await syncTripReminders(ref, force: true);
  AppHaptics.success();
  if (context.mounted) {
    AppToast.success(
        context, 'Reminders on: 8:00 each morning of ${trip.name.trim()}.');
  }
  return true;
}

/// Turns [trip]'s morning reminders off and takes away the ones waiting.
Future<void> turnOffTripReminders(
  BuildContext context,
  WidgetRef ref,
  Trip trip,
) async {
  await ref.read(tripRemindersProvider.notifier).setOn(trip.id, false);
  AnalyticsService.instance.remindersAnswered(answer: 'off', source: 'menu');
  await syncTripReminders(ref, clear: true);
  if (context.mounted) {
    AppToast.success(context, 'Reminders off for ${trip.name.trim()}.');
  }
}
