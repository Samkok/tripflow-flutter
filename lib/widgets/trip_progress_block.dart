import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/lines.dart';
import '../models/day_plan.dart';
import '../models/saved_location.dart';
import '../models/trip.dart';
import '../providers/day_plan_provider.dart';
import '../providers/location_provider.dart';
import '../utils/next_stop.dart';
import '../utils/trip_progress.dart';
import 'trip_states_row.dart';

/// The progress part of a trip card (flow plan 4.2 and section 5): the
/// four states, one line saying what comes next, and one button for it.
/// A finished trip shows "Finished · 21 of 24 visited" and Recap instead;
/// during the trip, the next stop of today with Go.
class TripProgressBlock extends ConsumerWidget {
  final Trip trip;

  /// Owners and editors; view-only members get "Open on map" only.
  final bool canEdit;

  final VoidCallback onAddPlace;
  final VoidCallback onSortIntoDays;
  final void Function(DateTime day) onOptimizeDay;
  final VoidCallback onOpenMap;
  final void Function(SavedLocation stop) onGo;
  final VoidCallback? onRecap;

  /// Beside the main button (the owner's Go public / Go private).
  final Widget? trailing;

  /// For tests: the clock.
  final DateTime? now;

  const TripProgressBlock({
    super.key,
    required this.trip,
    required this.canEdit,
    required this.onAddPlace,
    required this.onSortIntoDays,
    required this.onOptimizeDay,
    required this.onOpenMap,
    required this.onGo,
    this.onRecap,
    this.trailing,
    this.now,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lines = LinesPalette.of(context);
    final at = now ?? DateTime.now();
    final places = ref.watch(savedLocationsProvider).valueOrNull ??
        const <SavedLocation>[];
    final plans = ref.watch(dayPlansProvider(trip.id)).valueOrNull ??
        const <String, DayPlan>{};
    final p = tripProgressOf(trip, places, plans, at);

    if (p.next == TripNextStep.finished) {
      return Row(
        children: [
          Expanded(
            child: Text(
              p.finishedLine,
              key: const ValueKey('trip-finished-line'),
              style: LinesType.body(lines.quiet, size: 14),
            ),
          ),
          if (onRecap != null)
            OutlinedButton(
              key: const ValueKey('trip-recap-button'),
              onPressed: onRecap,
              child: const Text('RECAP'),
            ),
        ],
      );
    }

    final next = _nextStopToday(trip, places, plans, at);
    final String label;
    final VoidCallback action;
    // OPTIMIZE DAY n is drawn in that day's colour, like its route.
    Color? dayColor;
    String? line = p.nextLine;
    if (next != null) {
      line = 'Next: ${next.name}';
      label = 'GO';
      action = () => onGo(next);
    } else if (!canEdit) {
      label = 'OPEN ON MAP';
      action = onOpenMap;
      line = p.ready ? line : null;
    } else {
      switch (p.next) {
        case TripNextStep.addPlace:
          label = 'ADD A PLACE';
          action = onAddPlace;
        case TripNextStep.sortIntoDays:
          label = 'SORT INTO DAYS';
          action = onSortIntoDays;
        case TripNextStep.optimizeDay:
          final d = p.firstUnordered!;
          final n = p.dayNumbers[d] ?? 1;
          label = 'OPTIMIZE DAY $n';
          action = () => onOptimizeDay(d);
          dayColor = lines.day(n - 1);
        case TripNextStep.ready:
        case TripNextStep.today:
        case TripNextStep.finished:
          label = 'OPEN ON MAP';
          action = onOpenMap;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TripStatesRow(progress: p),
        if (line != null) ...[
          const SizedBox(height: 10),
          Text(
            line,
            key: const ValueKey('trip-next-line'),
            style: LinesType.body(lines.ink, size: 14),
          ),
        ],
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 44,
                child: FilledButton(
                  key: const ValueKey('trip-next-button'),
                  onPressed: action,
                  style: dayColor == null
                      ? null
                      : FilledButton.styleFrom(backgroundColor: dayColor),
                  child: Text(label,
                      style: LinesType.button(dayColor == null
                          ? lines.onAction
                          : lines.onDay(dayColor))),
                ),
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 8), trailing!],
          ],
        ),
      ],
    );
  }
}

/// Today's next stop on [trip] (the first of today's places, in the
/// day's saved order, neither done nor skipped), or null when the trip is
/// not on today or today is finished.
SavedLocation? _nextStopToday(Trip trip, List<SavedLocation> places,
    Map<String, DayPlan> plans, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final todays = [
    for (final l in places)
      if (l.tripId == trip.id &&
          !l.isAccommodation &&
          l.scheduledDate != null &&
          DateTime(l.scheduledDate!.year, l.scheduledDate!.month,
                  l.scheduledDate!.day) ==
              today)
        l
  ];
  if (todays.isEmpty) return null;
  final ordered = orderByPlan(todays,
      id: (l) => l.id,
      addedAt: (l) => l.createdAt,
      plan: plans[dayPlanKey(today)]);
  final id = nextStopIdOn(ordered,
      day: today,
      now: now,
      id: (l) => l.id,
      done: (l) => l.isDone,
      skipped: (l) => l.isSkipped);
  if (id == null) return null;
  return ordered.firstWhere((l) => l.id == id);
}
