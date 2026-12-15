import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/haptics.dart';
import '../core/lines.dart';
import '../models/stop_hold.dart';
import '../providers/day_plan_provider.dart';
import '../services/day_order_actions.dart';
import '../utils/trip_times.dart';
import 'app_toast.dart';

enum _HoldChoice { first, last, time, none }

/// "Hold in place" from a stop's Options (flow plan, step 4): first stop,
/// last stop or at a set time, or let it move again. Saved in the day's
/// plan for everyone on the trip; Optimize then arranges the other stops
/// around it. [routed]: the day is already a route, so the toast says the
/// hold applies at the next Optimize. [screen] = trip_page or map.
Future<void> showStopHoldSheet(
  BuildContext context,
  WidgetRef ref, {
  required String tripId,
  required DateTime day,
  required String locationId,
  required String placeName,
  required StopHold? current,
  required bool routed,
  required String screen,
}) async {
  final choice = await showModalBottomSheet<_HoldChoice>(
    context: context,
    useSafeArea: true,
    backgroundColor: LinesPalette.of(context).surface,
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
    builder: (_) => _StopHoldSheet(placeName: placeName, current: current),
  );
  if (choice == null || !context.mounted) return;
  await setStopHold(
    context,
    ref,
    tripId: tripId,
    day: day,
    locationId: locationId,
    placeName: placeName,
    current: current,
    routed: routed,
    screen: screen,
    kind: switch (choice) {
      _HoldChoice.first => HoldKind.first,
      _HoldChoice.last => HoldKind.last,
      _HoldChoice.time => HoldKind.time,
      _HoldChoice.none => null,
    },
  );
}

/// Holds a stop as [kind] (null: free to move again) and says so; a set
/// time asks for the time first. Used by the hold sheet above and by the
/// place sheet's FREE / FIRST / LAST / AT A TIME strip (board App-05).
Future<void> setStopHold(
  BuildContext context,
  WidgetRef ref, {
  required String tripId,
  required DateTime day,
  required String locationId,
  required String placeName,
  required StopHold? current,
  required bool routed,
  required String screen,
  required HoldKind? kind,
}) async {
  StopHold? hold;
  switch (kind) {
    case HoldKind.first:
      hold = const StopHold.first();
    case HoldKind.last:
      hold = const StopHold.last();
    case null:
      hold = null;
    case HoldKind.time:
      final start = current?.kind == HoldKind.time
          ? TimeOfDay(
              hour: current!.minute! ~/ 60, minute: current.minute! % 60)
          : const TimeOfDay(hour: 12, minute: 0);
      final picked = await showTimePicker(
        context: context,
        initialTime: start,
        helpText: 'Be at $placeName at',
      );
      if (picked == null || !context.mounted) return;
      hold = StopHold.at(picked.hour * 60 + picked.minute);
  }
  if (hold == current) return;

  AppHaptics.light();
  try {
    await saveStopHold(
      ref.read(dayPlanRepositoryProvider),
      tripId: tripId,
      day: day,
      locationId: locationId,
      hold: hold,
      screen: screen,
    );
  } catch (_) {
    if (context.mounted) {
      AppToast.error(context, 'Could not save that. Try again.');
    }
    return;
  }
  if (!context.mounted) return;
  final what = switch (hold?.kind) {
    HoldKind.first => '$placeName is held as the first stop.',
    HoldKind.last => '$placeName is held as the last stop.',
    HoldKind.time => '$placeName is held at '
        '${formatMinuteOfDay(context, hold!.minute!)}.',
    null => '$placeName can move again.',
  };
  AppToast.success(
    context,
    routed && hold != null ? '$what Re-optimize to put it there.' : what,
  );
}

class _StopHoldSheet extends StatelessWidget {
  const _StopHoldSheet({required this.placeName, required this.current});

  final String placeName;
  final StopHold? current;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    String clock(int m) => formatMinuteOfDay(context, m);
    Widget row(_HoldChoice choice, IconData icon, String title,
        {String? subtitle, bool selected = false}) {
      return InkWell(
        key: Key('hold-${choice.name}'),
        onTap: () => Navigator.of(context).pop(choice),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          child: Row(
            children: [
              Icon(icon, size: 22, color: p.ink),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: LinesType.body(p.ink,
                            size: 16, weight: FontWeight.w600)),
                    if (subtitle != null)
                      Text(subtitle, style: LinesType.body(p.quiet, size: 13)),
                  ],
                ),
              ),
              if (selected) Icon(Icons.check_rounded, size: 22, color: p.ink),
            ],
          ),
        ),
      );
    }

    final kind = current?.kind;
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              margin: const EdgeInsets.only(top: 10),
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                  color: p.rule, borderRadius: BorderRadius.circular(2)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
            child: Text('HOLD IN PLACE', style: LinesType.eyebrow(p.quiet)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: Text(placeName.toUpperCase(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: LinesType.heading(p.ink)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              'Optimize keeps it there and puts the other stops around it.',
              style: LinesType.body(p.quiet, size: 14),
            ),
          ),
          row(_HoldChoice.first, Icons.vertical_align_top_rounded, 'First stop',
              subtitle: 'Visited first, after where the day starts',
              selected: kind == HoldKind.first),
          row(_HoldChoice.last, Icons.vertical_align_bottom_rounded,
              'Last stop',
              subtitle: 'Visited last, before where the day ends',
              selected: kind == HoldKind.last),
          row(_HoldChoice.time, Icons.schedule_rounded, 'At a set time',
              subtitle: kind == HoldKind.time
                  ? 'At ${clock(current!.minute!)} · tap to change'
                  : 'A booked table, a timed ticket',
              selected: kind == HoldKind.time),
          if (current != null)
            row(_HoldChoice.none, Icons.open_with_rounded, 'Let it move',
                subtitle: 'Optimize places it freely again'),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}
