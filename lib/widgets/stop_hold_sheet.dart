import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/haptics.dart';
import '../core/lines.dart';
import '../models/stop_hold.dart';
import '../providers/day_plan_provider.dart';
import '../services/day_order_actions.dart';
import '../utils/trip_times.dart';
import 'app_toast.dart';
import 'lines_time_picker.dart';

enum _HoldChoice { free, first, last, time }

/// Hold this stop (flow plan, step 4; board UX-5c): free, first stop,
/// last stop or at a set time, opened from the place sheet's Hold row and
/// from a stop's Options. Saved in the day's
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
      _HoldChoice.free => null,
    },
  );
}

/// Holds a stop as [kind] (null: free to move again) and says so; a set
/// time asks for the time first. Used by the hold sheet above.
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
      final picked = await showLinesTimePicker(
        context,
        initial: start,
        eyebrow: placeName,
        title: 'Be there at',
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
    final kind = current?.kind;
    Widget row(_HoldChoice choice, String title, String subtitle,
        {required bool selected, bool more = false}) {
      return Semantics(
        selected: selected,
        button: true,
        child: InkWell(
          key: Key('hold-${choice.name}'),
          onTap: () => Navigator.of(context).pop(choice),
          child: Container(
            constraints: const BoxConstraints(minHeight: 58),
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: p.rule))),
            child: Row(
              children: [
                _Radio(on: selected),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title.toUpperCase(),
                          style: LinesType.heading(p.ink, size: 19)),
                      Text(subtitle,
                          style: LinesType.body(p.quiet, size: 14)
                              .copyWith(height: 18 / 14)),
                    ],
                  ),
                ),
                if (more)
                  Icon(Icons.chevron_right_rounded, size: 22, color: p.quiet),
              ],
            ),
          ),
        ),
      );
    }

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 10, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 8, bottom: 8),
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                    color: p.rule, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(placeName.toUpperCase(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: LinesType.eyebrow(p.action, size: 12)),
                      const SizedBox(height: 2),
                      Text('HOLD THIS STOP',
                          key: const Key('hold-sheet-title'),
                          style: LinesType.title(p.ink, size: 26)),
                    ],
                  ),
                ),
                IconButton(
                  key: const Key('hold-sheet-close'),
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: Icon(Icons.close_rounded, color: p.ink, size: 24),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 6, 10, 8),
              child: Text(
                'Optimize keeps a held stop where you put it and fits the '
                'rest around it.',
                style: LinesType.body(p.quiet, size: 14),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: Column(
                children: [
                  row(_HoldChoice.free, 'Free',
                      'Optimize puts it where it fits best.',
                      selected: kind == null),
                  row(_HoldChoice.first, 'First', 'It starts the day.',
                      selected: kind == HoldKind.first),
                  row(_HoldChoice.last, 'Last', 'It ends the day.',
                      selected: kind == HoldKind.last),
                  row(
                    _HoldChoice.time,
                    kind == HoldKind.time
                        ? 'At ${formatMinuteOfDay(context, current!.minute!)}'
                        : 'At a time',
                    kind == HoldKind.time
                        ? 'Tap to pick another time.'
                        : 'You pick when you arrive.',
                    selected: kind == HoldKind.time,
                    more: true,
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

class _Radio extends StatelessWidget {
  const _Radio({required this.on});

  final bool on;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Container(
      width: 22,
      height: 22,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: on ? p.action : p.quiet, width: 2),
      ),
      child: on
          ? Container(
              width: 12,
              height: 12,
              decoration:
                  BoxDecoration(shape: BoxShape.circle, color: p.action))
          : null,
    );
  }
}
