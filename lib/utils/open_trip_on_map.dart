import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/trip.dart';
import '../providers/all_days_route_provider.dart';
import '../providers/local_active_trip_provider.dart';
import '../providers/location_provider.dart';
import '../providers/map_ui_state_provider.dart';
import '../providers/onboarding_checklist_provider.dart';
import '../providers/onboarding_provider.dart';
import '../providers/trip_provider.dart';
import '../services/analytics_service.dart';
import 'trip_dates.dart';

/// Index of the Map tab on the home screen.
const int mapTabIndex = 1;

/// Makes [trip] the trip the map draws. The map shows one trip at a time:
/// the one last opened on it, or last edited from its page. Returns true
/// when the map trip actually changed.
///
/// The previous trip's pins and route leave `TripNotifier` at once; the new
/// trip's pins arrive through the locations stream (it restarts on the id).
/// Checklist step 3 is the same moment, recorded silently. [source] names
/// the door for the map_trip_switched event.
Future<bool> setMapTrip(WidgetRef ref, Trip trip,
    {String source = 'other'}) async {
  if (ref.read(localActiveTripIdProvider) == trip.id) return false;
  ref.read(tripProvider.notifier).clearTrip();
  await ref.read(localActiveTripIdProvider.notifier).setActiveTrip(trip.id);
  AnalyticsService.instance.mapTripSwitched(source);
  await ref
      .read(checklistProvider.notifier)
      .mark(ChecklistStep.activateTrip, silent: true);
  return true;
}

/// The map shows no trip: the places saved without one, on today. The
/// trip's pins and route leave `TripNotifier` at once; the loose places
/// arrive through the locations stream (it restarts on the id).
Future<void> showNoTripOnMap(WidgetRef ref, {DateTime? now}) async {
  if (ref.read(localActiveTripIdProvider) == null) return;
  ref.read(tripProvider.notifier).clearTrip();
  await ref.read(localActiveTripIdProvider.notifier).deactivateTrip();
  AnalyticsService.instance.mapTripSwitched('no_trip');
  ref.read(allDaysModeProvider.notifier).state = false;
  ref.read(selectedDateProvider.notifier).state = dayKey(now ?? DateTime.now());
}

/// [setMapTrip], then the landing day and the Map tab.
/// [day]: open on that day instead of the one [mapLandingDayFor] picks.
Future<void> openTripOnMap(WidgetRef ref, Trip trip,
    {DateTime? now, String source = 'open_on_map', DateTime? day}) async {
  await setMapTrip(ref, trip, source: source);
  requestMapForTrip(ref, trip, now: now, day: day);
}

/// For an action that goes through `TripNotifier` (every place mutation,
/// Plan): makes [trip] the map trip and, when that switched it, waits for
/// its pins to land so the action sees them. Bounded: an empty trip has
/// nothing to wait for, and a stalled stream gives up after two seconds.
Future<void> ensureMapTrip(WidgetRef ref, Trip trip) async {
  if (!await setMapTrip(ref, trip, source: 'trip_page')) return;
  bool hasPins(TripState s) =>
      s.pinnedLocations.any((l) => l.tripId == trip.id);
  if (hasPins(ref.read(tripProvider))) return;
  final rows = ref.read(savedLocationsProvider).valueOrNull;
  if (rows != null && !rows.any((r) => r.tripId == trip.id)) return;
  try {
    await ref
        .read(tripProvider.notifier)
        .stream
        .firstWhere(hasPins)
        .timeout(const Duration(seconds: 2));
  } on TimeoutException {
    // Carry on; whatever watches the pins recomputes when they land.
  }
}

/// Points the map at [trip]'s own day and asks the home screen for the Map
/// tab. The trip must already be the one on the map. [day] wins when given
/// ("See them on the map" hands over the day the places went to);
/// otherwise [mapLandingDayFor] picks it from the trip's places. A trip
/// without a start date keeps whatever day the map had.
void requestMapForTrip(WidgetRef ref, Trip trip,
    {DateTime? now, DateTime? day}) {
  final landing = day != null
      ? dayKey(day)
      : mapLandingDayFor(trip, now: now, placeDays: _placeDaysOf(ref, trip.id));
  if (landing != null) {
    ref.read(allDaysModeProvider.notifier).state = false;
    ref.read(selectedDateProvider.notifier).state = landing;
  }
  ref.read(mainTabRequestProvider.notifier).state = mapTabIndex;
}

/// Cold start (flow plan 4.3, "the map opens on the trip's own day"): the
/// map's day starts as today, an empty "Off plan" day for a trip that is
/// not underway. Moves it to [trip]'s own day; see [mapStartDayFor].
void alignMapDayAtStart(WidgetRef ref, Trip trip) {
  final day = mapStartDayFor(trip,
      selected: ref.read(selectedDateProvider),
      placeDays: _placeDaysOf(ref, trip.id));
  if (day != null) ref.read(selectedDateProvider.notifier).state = day;
}

/// The day the map moves to at a cold start, or null to keep its day: only
/// while the map is still on today (nobody picked a day yet) and [trip]'s
/// own day ([mapLandingDayFor]) is another one.
DateTime? mapStartDayFor(Trip trip,
    {required DateTime selected,
    DateTime? now,
    Set<DateTime> placeDays = const {}}) {
  final today = dayKey(now ?? DateTime.now());
  if (dayKey(selected) != today) return null;
  final landing = mapLandingDayFor(trip, now: now, placeDays: placeDays);
  if (landing == null || landing == today) return null;
  return landing;
}

/// The days of [tripId] that have at least one place planned on them.
Set<DateTime> _placeDaysOf(WidgetRef ref, String tripId) {
  final rows = ref.read(savedLocationsProvider).valueOrNull ?? const [];
  return {
    for (final r in rows)
      if (r.tripId == tripId && r.scheduledDate != null)
        dayKey(r.scheduledDate!),
  };
}

/// The day the map opens on for [trip] (flow plan 4.3, "the map opens on
/// the trip's own day"): today while the trip is underway; otherwise the
/// first day of the trip with places on it ([placeDays]), so it never
/// opens on an empty day when another has places; else day one. Null when
/// the trip has no start date.
DateTime? mapLandingDayFor(Trip trip,
    {DateTime? now, Set<DateTime> placeDays = const {}}) {
  final start = trip.startDate;
  if (start == null) return null;
  final startDay = DateTime(start.year, start.month, start.day);
  final end = trip.endDate;
  final endDay = end == null ? null : DateTime(end.year, end.month, end.day);
  final clock = now ?? DateTime.now();
  final today = DateTime(clock.year, clock.month, clock.day);
  final ongoing =
      endDay != null && !today.isBefore(startDay) && !today.isAfter(endDay);
  if (ongoing) return today;
  final inTrip = [
    for (final d in placeDays)
      if (!d.isBefore(startDay) && (endDay == null || !d.isAfter(endDay)))
        dayKey(d),
  ]..sort();
  return inTrip.isNotEmpty ? inTrip.first : startDay;
}
