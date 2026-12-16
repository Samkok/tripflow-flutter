import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/location_model.dart';
import '../providers/map_ui_state_provider.dart';
import '../providers/trip_provider.dart';
import '../providers/trip_simulation_provider.dart';
import 'timing_simulation.dart';

/// The fixes for a stop whose timing fails, shared by the timing sheet and
/// the card after Optimize (board App-08): start the day at another time,
/// or move the stop to the next day. Both optimize the day again from the
/// same start and end.

/// A mid-day "not open yet" with a short wait (under 45 min): a fact to
/// show, not a problem to fix. The day's first stop is fixed by starting
/// later instead.
bool isInfoOnlyTiming(StopTiming stop, {required bool isFirstStop}) {
  final w = stop.warnings.first;
  return w.kind == WarningKind.notOpenYet &&
      !isFirstStop &&
      (w.wait ?? Duration.zero) < const Duration(minutes: 45);
}

/// The day start that fixes [stop]'s timing, from [currentStart]; null when
/// no start between 05:00 and 22:00 would (or the place is closed all day).
DateTime? startThatFixes(StopTiming stop,
    {required DateTime currentStart, required bool isFirstStop}) {
  final w = stop.warnings.first;
  DateTime? t;
  switch (w.kind) {
    case WarningKind.notOpenYet:
      // Only the day's first stop: arrive right as the doors open.
      if (isFirstStop && w.wait != null) t = currentStart.add(w.wait!);
    case WarningKind.willOverrunClose:
      if (w.overrun != null) t = currentStart.subtract(w.overrun!);
    case WarningKind.closedOnArrival:
      // Gap past close (carried in overrun) + a 45-min real visit.
      if (w.overrun != null) {
        t = currentStart.subtract(w.overrun! + const Duration(minutes: 45));
      }
    case WarningKind.closedAllDay:
      t = null; // No start time can open a closed day — move only.
    case WarningKind.missesSetTime:
      // Start as much earlier as the stop is late for its set time.
      if (w.overrun != null) t = currentStart.subtract(w.overrun!);
  }
  if (t == null) return null;
  if (t.hour < 5 || t.hour >= 22) return null;
  return t;
}

/// Starts the selected day at [t] and optimizes it again from the same
/// start and end.
Future<void> restartDayAt(WidgetRef ref, TimeOfDay t) async {
  final state = ref.read(tripProvider);
  final startId = state.startLocationId;
  final finalId = state.finalLocationId;
  ref.read(tripStartTimeOverrideProvider.notifier).state = t;
  await ref.read(tripProvider.notifier).generateOptimizedRoute(
        selectedDate: ref.read(selectedDateProvider),
        startLocationId: startId.isEmpty ? null : startId,
        finalLocationId: finalId.isEmpty ? null : finalId,
      );
}

/// The day after [place]'s.
DateTime nextDayOf(LocationModel place) {
  final cur = place.scheduledDate ?? DateTime.now();
  return DateTime(cur.year, cur.month, cur.day).add(const Duration(days: 1));
}

/// Moves [place] to the day after its own and optimizes the selected day
/// again from the same start and end.
Future<void> moveToNextDayAndOptimize(
    WidgetRef ref, LocationModel place) async {
  final state = ref.read(tripProvider);
  final startId = state.startLocationId;
  final finalId = state.finalLocationId;
  final notifier = ref.read(tripProvider.notifier);
  await notifier
      .updateMultipleLocationsScheduledDate({place.id}, nextDayOf(place));
  await notifier.generateOptimizedRoute(
    selectedDate: ref.read(selectedDateProvider),
    startLocationId: startId.isEmpty || startId == place.id ? null : startId,
    finalLocationId: finalId.isEmpty || finalId == place.id ? null : finalId,
  );
}
