import 'package:flutter/material.dart';

import '../core/haptics.dart';
import '../core/lines.dart';
import '../core/theme.dart';
import '../utils/passport.dart';
import '../utils/trip_progress.dart';
import 'share_trip_sheets.dart';
import 'trip_states_row.dart';

/// What the trip-ready moment's doors lead to.
enum TripReadyDoor { sharePlan, planTogether, export }

/// The trip-ready moment (flow plan, section 5, "Trip ready"): shown once
/// per trip when every day with places is in order. The four states, all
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
