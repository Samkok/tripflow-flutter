import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/day_route_summary.dart' show dayStartMinute;
import '../models/stop_hold.dart';
import '../services/timing_simulation.dart';
import '../utils/trip_times.dart';
import 'day_plan_provider.dart';
import 'map_ui_state_provider.dart';
import 'trip_listener_provider.dart';
import 'trip_provider.dart';
import 'trip_day_labeler_provider.dart';

/// User-supplied "Start at" time for the optimized plan. `null` means
/// "use the computed default for the selected date" — see
/// [effectiveTripStartTimeProvider]. Set this when the user picks a time
/// from the optimize dialog; the simulation reacts automatically.
///
/// MVP scope: not persisted across app launches. The override is reset
/// implicitly when the app restarts. Persistence-per-trip is a follow-up.
final tripStartTimeOverrideProvider = StateProvider<TimeOfDay?>((ref) => null);

/// Wall-clock start time for the simulation. Combines the selected date
/// with either the user override or — by default — the device's current
/// time of day, EXACTLY as on the clock (owner call: the default is "now",
/// not a rounded now). If they want a different anchor they pick one
/// explicitly (writes [tripStartTimeOverrideProvider]); the Start-at card's
/// "Reset to now" clears the override back to this default.
///
/// A day's saved start (its plan's start_minute, flow plan step 3) comes
/// between the two: an editor's pick is saved there, so it is remembered
/// and shared; the session override is what a view-only member picks.
final effectiveTripStartTimeProvider = Provider<DateTime>((ref) {
  final selectedDate = ref.watch(selectedDateProvider);
  final override = ref.watch(tripStartTimeOverrideProvider);
  final saved =
      ref.watch(selectedDayPlanProvider.select((p) => p?.startMinute));

  // The same start the day's heading and the trip page use: a future day
  // starts when Auto-plan would start it, not at the current clock time.
  final minute = dayStartMinute(
    planStart: saved,
    sessionStart:
        override == null ? null : override.hour * 60 + override.minute,
    now: DateTime.now(),
    day: selectedDate,
    arrivalStart: arrivalDayStart(
        ref.watch(realtimeActiveTripProvider).valueOrNull, selectedDate),
  );

  return DateTime(
    selectedDate.year,
    selectedDate.month,
    selectedDate.day,
    minute ~/ 60,
    minute % 60,
  );
});

/// Closing-time-aware simulation of the currently-optimized plan. Returns
/// `null` until there's an optimized route to evaluate so consumers can
/// distinguish "not run yet" from "ran, no warnings."
///
/// Skipped/done locations are filtered out before simulating — the optimizer
/// already excludes them from the route, so the leg-vs-stop indices stay
/// aligned with [TripState.legDetails].
final tripSimulationProvider = Provider<TimingSimulationResult?>((ref) {
  // Past dates are read-only and the day's hours no longer matter.
  // Skip the simulation entirely so warnings/badges/sheets don't appear
  // for trips the user is just reviewing.
  final selectedDate = ref.watch(selectedDateProvider);
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final selectedDay =
      DateTime(selectedDate.year, selectedDate.month, selectedDate.day);
  if (selectedDay.isBefore(today)) return null;

  // No dates yet → no weekday → opening-hours warnings would be guesses.
  // Stops held at a set time (flow plan, step 4) are still checked: a
  // clock time needs no weekday.
  final setTimes = ref.watch(daySetTimesProvider);
  final tbd = ref.watch(activeTripDayLabelerProvider).tbd;
  if (tbd && setTimes.isEmpty) return null;

  // Point-to-point previews ("route from A to B") aren't a plan for the
  // day — timing warnings there are noise, so no simulation runs at all.
  if (ref.watch(tripProvider.select((s) => s.isRoutePreview))) return null;

  final ordered = ref
      .watch(tripProvider.select((s) => s.optimizedLocationsForSelectedDate));
  if (ordered.isEmpty) return null;

  final routable = ordered.where((s) => !s.isSkipped && !s.isDone).toList();
  if (routable.isEmpty) return null;

  final legDetails = ref.watch(tripProvider.select((s) => s.legDetails));
  final startWall = ref.watch(effectiveTripStartTimeProvider);

  return simulateTrip(
    startWallTime: startWall,
    orderedStops: routable,
    legDetails: legDetails,
    setTimes: setTimes,
    checkHours: !tbd,
  );
});

/// The map day's stops held at a set time: minutes after midnight by
/// location id (flow plan, step 4).
final daySetTimesProvider = Provider<Map<String, int>>((ref) {
  final holds = holdsOf(ref.watch(selectedDayPlanProvider));
  if (holds.isEmpty) return const {};
  return {
    for (final e in holds.entries)
      if (e.value.kind == HoldKind.time) e.key: e.value.minute!,
  };
});

/// Stop IDs whose timing warning the user has explicitly accepted via
/// "Go anyway" in [TimingWarningsSheet]. The sheet-trigger listener
/// filters these out before deciding whether to re-open the sheet —
/// without this filter the re-optimize call inside `_confirm` would
/// land with the same warnings still present and the sheet would
/// re-open immediately, looping. Cleared when the user manually taps
/// the Optimize button (a fresh planning attempt should start with no
/// prior acknowledgements).
final acknowledgedTimingWarningsProvider =
    StateProvider<Set<String>>((ref) => const {});

/// Per-stop warnings indexed by `locationId` for cheap O(1) lookup from
/// [OptimizedLocationCard]'s badge. Empty map when no simulation has run
/// or every stop is feasible.
final stopWarningsProvider = Provider<Map<String, List<TimingWarning>>>((ref) {
  final result = ref.watch(tripSimulationProvider);
  if (result == null) return const {};
  return {
    for (final s in result.stops)
      if (s.warnings.isNotEmpty) s.locationId: s.warnings,
  };
});
