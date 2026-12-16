import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/day_plan.dart';
import '../models/saved_location.dart';
import '../models/trip.dart';
import '../providers/day_plan_provider.dart';
import '../providers/location_provider.dart';
import '../providers/trip_listener_provider.dart';
import '../providers/user_trip_provider.dart';
import '../utils/trip_dates.dart';
import 'notification_service.dart';

/// Morning reminders on the days of a trip (flow plan 4.3, "Account,
/// prompts and paywall", points 4 and 5). Offered after a route on a dated
/// trip, guests included, and kept on the phone: no account, no server.
/// At 8:00 on each day of the trip that has stops:
///
///   Seoul · Day 2
///   4 stops today, starting with Bukchon Hanok Village.
///
/// A tap opens the trip on that day. The reminders are worked out again
/// whenever the places or trips change and each time the app comes back,
/// so they follow edits, date changes and a phone that changed time zone.

/// The hour reminders come, phone time.
const tripReminderHour = 8;

/// The most reminders waiting at once. iOS keeps 64 per app and the rest of
/// the app's notifications need room too; the nearest go first, and later
/// ones are added as the first ones pass.
const maxTripReminders = 30;

/// The `type` a reminder's tap carries (beside the server's push types).
const tripReminderType = 'trip_reminder';

/// One morning reminder.
@immutable
class TripReminder {
  const TripReminder({
    required this.tripId,
    required this.day,
    required this.at,
    required this.title,
    required this.body,
  });

  final String tripId;

  /// The trip day it is about (midnight).
  final DateTime day;

  /// When it comes (phone time).
  final DateTime at;
  final String title;
  final String body;

  /// The same number for the same trip and day on every run.
  int get id => tripReminderId(tripId, day);

  /// What a tap hands to the app (see [notificationOpenTarget]).
  String get payload => jsonEncode({
        'type': tripReminderType,
        'trip_id': tripId,
        'day': dayPlanKey(day),
      });

  /// What the scheduled copy depends on: equal fingerprints need no
  /// rescheduling.
  String get fingerprint => '$id@${at.toIso8601String()}|$title|$body';
}

/// FNV-1a over trip and day, 31 bits (String.hashCode changes between
/// runs, and a reminder must keep its number to be found again).
int tripReminderId(String tripId, DateTime day) {
  var h = 0x811c9dc5;
  for (final c in '$tripId|${dayPlanKey(day)}'.codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return h & 0x7FFFFFFF;
}

/// The trip's own days, first to last; empty when it has no dates yet.
List<DateTime> reminderTripDays(Trip trip) {
  final start = trip.startDate;
  if (start == null || trip.isUndated) return const [];
  final end = trip.endDate ?? start;
  final span = daySpanDays(start, end);
  if (span < 0) return const [];
  return [
    // A runaway range never schedules more than two months.
    for (var i = 0; i <= span && i < 62; i++) shiftTripDay(dayKey(start), i),
  ];
}

/// Whether the offer makes sense for [trip] now: it has dates and at least
/// one of its mornings is still ahead.
bool tripRemindersWorthOffering(Trip trip, DateTime now) =>
    reminderTripDays(trip).any((d) => _morningOf(d).isAfter(now));

DateTime _morningOf(DateTime day) =>
    DateTime(day.year, day.month, day.day, tripReminderHour);

/// The words of one day's reminder: "4 stops today, starting with
/// Bukchon Hanok Village." / "Today: Bukchon Hanok Village."
String tripReminderBody(List<String> stopNames) {
  if (stopNames.length == 1) return 'Today: ${stopNames.first}.';
  return '${stopNames.length} stops today, starting with '
      '${stopNames.first}.';
}

/// The reminders [trip] needs from [now] on: one per day of the trip whose
/// morning is still ahead and which has stops to go (not done, not
/// skipped). [plans] puts each day's stops in their saved order, so the
/// reminder names the day's real first stop; without a plan the order is
/// the order they were added.
List<TripReminder> remindersForTrip(
  Trip trip,
  List<SavedLocation> places, {
  required DateTime now,
  Map<String, DayPlan> plans = const {},
}) {
  final days = reminderTripDays(trip);
  if (days.isEmpty) return const [];
  final ofTrip = [
    for (final p in places)
      if (p.tripId == trip.id && !p.isSkipped && !p.isDone) p,
  ];
  final out = <TripReminder>[];
  for (var i = 0; i < days.length; i++) {
    final day = days[i];
    final at = _morningOf(day);
    if (!at.isAfter(now)) continue;
    final stops = orderByPlan(
      [
        for (final p in ofTrip)
          if (p.isActiveOnDate(day)) p,
      ],
      id: (l) => l.id,
      addedAt: (l) => l.createdAt,
      plan: plans[dayPlanKey(day)],
    );
    if (stops.isEmpty) continue;
    out.add(TripReminder(
      tripId: trip.id,
      day: day,
      at: at,
      title: '${trip.name.trim()} · Day ${i + 1}',
      body: tripReminderBody([for (final s in stops) s.name]),
    ));
  }
  return out;
}

/// The reminders of every trip that has them on, nearest first, at most
/// [maxTripReminders].
List<TripReminder> remindersToSchedule({
  required Iterable<Trip> trips,
  required Set<String> onTripIds,
  required List<SavedLocation> places,
  required DateTime now,
  Map<String, Map<String, DayPlan>> plansByTrip = const {},
}) {
  final all = [
    for (final t in trips)
      if (onTripIds.contains(t.id))
        ...remindersForTrip(t, places,
            now: now, plans: plansByTrip[t.id] ?? const {}),
  ]..sort((a, b) => a.at.compareTo(b.at));
  return all.take(maxTripReminders).toList();
}

/// Where a tapped notification leads: the trip, and the place or the day
/// it is about. Null for a notification that opens nothing.
///
///  * collaborator_added, location_added, trip_rollover (server pushes):
///    the trip, and the place for location_added;
///  * trip_nudge (the server's trip-date nudges): the trip, and for a
///    "day_of:YYYY-MM-DD" one that day;
///  * trip_reminder (the morning reminders above): the trip and its day.
({String tripId, String? locationId, DateTime? day})? notificationOpenTarget(
    Map<String, dynamic> data) {
  final tripId = data['trip_id'];
  if (tripId is! String || tripId.isEmpty) return null;
  final locationId =
      data['location_id'] is String ? data['location_id'] as String : null;
  DateTime? dayFrom(Object? raw) {
    if (raw is! String) return null;
    try {
      return parseDayPlanKey(raw);
    } catch (_) {
      return null;
    }
  }

  switch (data['type']) {
    case 'collaborator_added':
    case 'location_added':
    case 'trip_rollover':
      return (tripId: tripId, locationId: locationId, day: null);
    case 'trip_nudge':
      final stage = data['stage'];
      final day = stage is String && stage.startsWith('day_of:')
          ? dayFrom(stage.substring('day_of:'.length))
          : null;
      return (tripId: tripId, locationId: null, day: day);
    case tripReminderType:
      return (tripId: tripId, locationId: null, day: dayFrom(data['day']));
    default:
      return null;
  }
}

// ---------------------------------------------------------------------------
// Which trips have them on (this phone), and which were offered them.
// ---------------------------------------------------------------------------

const _kOn = 'trip_reminders_on_v1';
const _kOffered = 'trip_reminders_offered_v1';

/// The trips with morning reminders on, on this phone.
class TripRemindersNotifier extends StateNotifier<Set<String>> {
  TripRemindersNotifier() : super(const {}) {
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    state = {...state, ...?prefs.getStringList(_kOn)};
  }

  Future<void> setOn(String tripId, bool on) async {
    final prefs = await SharedPreferences.getInstance();
    final ids = {...?prefs.getStringList(_kOn)};
    on ? ids.add(tripId) : ids.remove(tripId);
    await prefs.setStringList(_kOn, ids.toList());
    if (mounted) state = ids;
  }
}

final tripRemindersProvider =
    StateNotifierProvider<TripRemindersNotifier, Set<String>>(
        (ref) => TripRemindersNotifier());

/// The offer after a route comes once per trip.
Future<bool> tripRemindersOffered(String tripId) async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getStringList(_kOffered)?.contains(tripId) ?? false;
}

Future<void> markTripRemindersOffered(String tripId) async {
  final prefs = await SharedPreferences.getInstance();
  final ids = {...?prefs.getStringList(_kOffered), tripId};
  await prefs.setStringList(_kOffered, ids.toList());
}

/// [tripRemindersOffered] for screens: the next-trip card's "A note each
/// morning?" line hides once it was answered. Invalidate after marking.
final tripRemindersOfferedProvider =
    FutureProvider.family<bool, String>((ref, tripId) {
  return tripRemindersOffered(tripId);
});

/// From how many days before the trip the next-trip card offers the
/// morning note (flow A, board A1).
const tripRemindersCardLeadDays = 3;

/// Whether any trip on this phone has reminders on (read before the
/// provider has loaded, e.g. at launch).
Future<bool> anyTripRemindersOn() async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getStringList(_kOn)?.isNotEmpty ?? false;
}

// ---------------------------------------------------------------------------
// Keeping the scheduled reminders in step with the trips.
// ---------------------------------------------------------------------------

String? _lastScheduled;

/// Works the reminders out again from the trips and places at hand and
/// schedules them (cancelling the ones no longer wanted). Unchanged
/// reminders are left alone unless [force] (the app came back: the time
/// zone may have changed). Switched off in VoyZa's Settings: none.
///
/// With nothing on the notifications plugin is not even started (it starts
/// lazily, see NotificationService), unless [clear]: a trip's reminders
/// were just turned off and the ones already waiting must go.
Future<void> syncTripReminders(
  WidgetRef ref, {
  bool force = false,
  bool clear = false,
}) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final onIds = {...?prefs.getStringList(_kOn)};
    if (onIds.isEmpty && _lastScheduled == null && !clear) return;
    var wanted = const <TripReminder>[];
    if (onIds.isNotEmpty && !await NotificationService.isOptedOut()) {
      final places = ref.read(savedLocationsProvider).valueOrNull;
      final trips = ref.read(userTripsProvider).valueOrNull;
      // Not loaded yet: their first values bring another sync.
      if (places == null || trips == null) return;
      final activeId = ref.read(realtimeActiveTripProvider).valueOrNull?.id;
      wanted = remindersToSchedule(
        trips: trips,
        onTripIds: onIds,
        places: places,
        now: DateTime.now(),
        plansByTrip: {
          if (activeId != null) activeId: ref.read(mapTripDayPlansProvider),
        },
      );
    }
    final fingerprint = wanted.map((r) => r.fingerprint).join(';');
    if (!force && !clear && fingerprint == _lastScheduled) return;
    await NotificationService().scheduleTripReminders(wanted);
    _lastScheduled = fingerprint;
  } catch (e) {
    debugPrint('syncTripReminders: $e');
  }
}
