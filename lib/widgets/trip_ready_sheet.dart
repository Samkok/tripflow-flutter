import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../core/haptics.dart';
import '../core/lines.dart';
import '../core/theme.dart';
import '../utils/passport.dart';
import '../utils/trip_progress.dart';
import 'share_trip_sheets.dart';
import 'trip_states_row.dart';

/// What the trip-ready moment's doors lead to.
enum TripReadyDoor { sharePlan, planTogether, export }

/// The trip-ready moment (flow plan, section 5, "Trip ready"; board
/// UX-1b): shown once per trip when its tracker has all four done
/// ([tripReadyMomentOf]), so the title and the tracker always agree. The four states, all
/// done, and three doors: share a picture of the plan, plan together,
/// export. Null when closed. Replaces the plan card dialog.
Future<TripReadyDoor?> showTripReadySheet(
  BuildContext context, {
  required String tripName,
  required TripProgress progress,
  required Duration saved,
}) {
  AppHaptics.success();
  return showModalBottomSheet<TripReadyDoor>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppTheme.sheetBarrierColor(context),
    builder: (_) =>
        TripReadySheet(tripName: tripName, progress: progress, saved: saved),
  );
}

/// "Kyoto is ready: every day is in order." for a quiet trip-ready moment
/// (Celebrations off).
String tripReadyToast(String tripName) {
  final name = tripName.trim();
  return name.isEmpty
      ? 'Your trip is ready: every day is in order.'
      : '$name is ready: every day is in order.';
}

class TripReadySheet extends StatelessWidget {
  const TripReadySheet({
    super.key,
    required this.tripName,
    required this.progress,
    required this.saved,
  });

  final String tripName;
  final TripProgress progress;
  final Duration saved;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final name = tripName.trim();
    final days = progress.days.length;
    final facts = [
      if (days > 0) '$days day${days == 1 ? '' : 's'}',
      '${progress.places} place${progress.places == 1 ? '' : 's'}',
      if (saved >= const Duration(minutes: 1))
        '${Passport.savedLabel(saved)} saved',
    ].join(' · ');
    return LinesSheetFrame(
      children: [
        Text('TRIP READY', style: LinesType.eyebrow(p.quiet, size: 12)),
        const SizedBox(height: 4),
        Text(
          name.isEmpty
              ? 'YOUR TRIP IS READY'
              : '${name.toUpperCase()} IS READY',
          key: const ValueKey('trip-ready-title'),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: LinesType.title(p.ink, size: 30),
        ),
        const SizedBox(height: 4),
        Text(
          facts,
          key: const ValueKey('trip-ready-facts'),
          style: LinesType.body(p.quiet, size: 14),
        ),
        const SizedBox(height: 16),
        TripStatesRow(progress: progress),
        const SizedBox(height: 18),
        ShareDoorRow(
          key: const ValueKey('ready-share-plan'),
          icon: Icons.image_outlined,
          title: 'Share the plan',
          line: 'A picture of your route to send anywhere.',
          onTap: () => Navigator.of(context).pop(TripReadyDoor.sharePlan),
        ),
        const SizedBox(height: 10),
        ShareDoorRow(
          key: const ValueKey('ready-plan-together'),
          icon: Icons.people_alt_outlined,
          title: 'Plan together',
          line: 'Invite buddies to the same plan.',
          onTap: () => Navigator.of(context).pop(TripReadyDoor.planTogether),
        ),
        const SizedBox(height: 10),
        ShareDoorRow(
          key: const ValueKey('ready-export'),
          icon: Icons.description_outlined,
          title: 'Export',
          line: 'PDF, spreadsheet or a route card for each day.',
          onTap: () => Navigator.of(context).pop(TripReadyDoor.export),
        ),
        const SizedBox(height: 16),
        LinesCloseButton(onPressed: () => Navigator.of(context).pop()),
      ],
    );
  }
}

/// "Almost ready" (board UX-1c): after an Optimize that leaves exactly one
/// day out of order. Names the day and why, with one button to put it in
/// order; the ready sheet's doors wait for the real moment. True when the
/// button was tapped.
Future<bool> showTripAlmostReadySheet(
  BuildContext context, {
  required TripProgress progress,
  required DateTime day,
  required bool addedSince,
  required bool dated,
  required Duration saved,
}) async {
  final go = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppTheme.sheetBarrierColor(context),
    builder: (_) => TripAlmostReadySheet(
      progress: progress,
      day: day,
      addedSince: addedSince,
      dated: dated,
      saved: saved,
    ),
  );
  return go ?? false;
}

/// The quiet "Almost ready" (Celebrations off): one line for a toast.
String tripAlmostReadyToast(int dayNumber) =>
    'One day to go: put Day $dayNumber in order and your trip is ready.';

/// Why [day] is the one left: a place joined after it was put in order,
/// or it was never put in order.
String almostReadyReason({required bool addedSince}) => addedSince
    ? 'A place was added after it was put in order.'
    : 'Its places are still in the order they were added.';

class TripAlmostReadySheet extends StatelessWidget {
  const TripAlmostReadySheet({
    super.key,
    required this.progress,
    required this.day,
    required this.addedSince,
    required this.dated,
    required this.saved,
  });

  final TripProgress progress;
  final DateTime day;
  final bool addedSince;

  /// The trip has real dates: the day is named by its weekday too.
  final bool dated;
  final Duration saved;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final n = progress.dayNumbers[day] ?? 1;
    final dayColor = p.day(n - 1);
    final total = progress.days.length;
    final facts = [
      '${progress.daysInOrder.length} of $total days in order',
      if (saved >= const Duration(minutes: 1))
        '${Passport.savedLabel(saved)} saved so far',
    ].join(' · ');
    final dayName =
        dated ? 'Day $n · ${DateFormat('EEEE').format(day)}' : 'Day $n';
    return LinesSheetFrame(
      children: [
        Text('ALMOST READY', style: LinesType.eyebrow(p.action, size: 12)),
        const SizedBox(height: 4),
        Text(
          'ONE DAY TO GO',
          key: const ValueKey('trip-almost-title'),
          style: LinesType.title(p.ink, size: 30),
        ),
        const SizedBox(height: 4),
        Text(
          facts,
          key: const ValueKey('trip-almost-facts'),
          style: LinesType.body(p.quiet, size: 14),
        ),
        const SizedBox(height: 16),
        TripStatesRow(progress: progress),
        const SizedBox(height: 18),
        Container(
          key: const ValueKey('trip-almost-day'),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            color: p.dayTint(n - 1),
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: dayColor, width: 2),
          ),
          child: Row(
            children: [
              Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: dayColor,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text('$n',
                    style: LinesType.heading(p.onDay(dayColor), size: 20)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(dayName.toUpperCase(),
                        style: LinesType.heading(p.ink, size: 18)),
                    const SizedBox(height: 2),
                    Text(almostReadyReason(addedSince: addedSince),
                        style: LinesType.body(p.quiet, size: 13)),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          height: 52,
          child: FilledButton.icon(
            key: const ValueKey('trip-almost-go'),
            onPressed: () {
              AppHaptics.medium();
              Navigator.of(context).pop(true);
            },
            icon: const Icon(Icons.swap_vert_rounded, size: 22),
            label: Text('PUT DAY $n IN ORDER',
                style: LinesType.button(p.onAction, size: 18)),
          ),
        ),
        const SizedBox(height: 6),
        Center(
          child: TextButton(
            key: const ValueKey('trip-almost-later'),
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(
              'LATER',
              style: LinesType.heading(p.ink, size: 17).copyWith(
                decoration: TextDecoration.underline,
                decorationColor: p.ink,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
