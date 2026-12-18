import '../models/day_plan.dart';
import '../models/saved_location.dart';
import '../models/trip.dart';
import 'trip_dates.dart';

/// What a trip card asks for next (flow plan 4.1 rule 4: one main action
/// per moment).
enum TripNextStep {
  addPlace,
  sortIntoDays,
  optimizeDay,
  ready,
  today,
  finished
}

/// The four states on every trip (flow plan, section 5, "Trip created"):
/// Places, Days, Order, Ready. Computed from the trip's places and its
/// saved day orders, the same ones the trip page and the map show.
class TripProgress {
  /// Every place on the trip.
  final int places;

  /// Places in "To sort": on no day yet.
  final int toSort;

  /// Days from today on that have a place to visit, oldest first.
  final List<DateTime> days;

  /// Of [days], the ones in order: routed with nothing added since, or
  /// with a single place (nothing to order).
  final List<DateTime> daysInOrder;

  /// Day number of each day (Day 1 = the trip's first day).
  final Map<DateTime, int> dayNumbers;

  /// Places still to visit on each of [days] (accommodation left out).
  final Map<DateTime, int> stopsOn;

  final bool ended;
  final bool underway;

  /// For a finished trip: places visited and places planned on its days.
  final int visited;
  final int planned;

  const TripProgress({
    required this.places,
    required this.toSort,
    required this.days,
    required this.daysInOrder,
    required this.dayNumbers,
    required this.stopsOn,
    required this.ended,
    required this.underway,
    required this.visited,
    required this.planned,
  });

  bool get placesDone => places > 0;
  bool get daysDone => places > 0 && toSort == 0;
  bool get orderDone => placesDone && daysInOrder.length == days.length;
  bool get ready => placesDone && daysDone && orderDone;

  /// Every place on a day, more than one day, and exactly one of them
  /// still waiting to be put in order: one Optimize from ready.
  bool get oneDayToGo =>
      placesDone &&
      toSort == 0 &&
      days.length > 1 &&
      days.length - daysInOrder.length == 1;

  /// The first day still waiting to be put in order.
  DateTime? get firstUnordered {
    for (final d in days) {
      if (!daysInOrder.contains(d)) return d;
    }
    return null;
  }

  TripNextStep get next {
    if (ended && places > 0) return TripNextStep.finished;
    if (!placesDone) return TripNextStep.addPlace;
    if (toSort > 0) return TripNextStep.sortIntoDays;
    if (firstUnordered != null) return TripNextStep.optimizeDay;
    if (underway) return TripNextStep.today;
    return TripNextStep.ready;
  }

  /// "Day 3 has 5 places waiting to be put in order."
  String? get nextLine {
    switch (next) {
      case TripNextStep.addPlace:
        return 'Add the places you want to see. Days and order come after.';
      case TripNextStep.sortIntoDays:
        return toSort == 1
            ? '1 place is waiting to be put on a day.'
            : '$toSort places are waiting to be put on a day.';
      case TripNextStep.optimizeDay:
        final d = firstUnordered!;
        final n = stopsOn[d] ?? 0;
        return 'Day ${dayNumbers[d]} has $n places waiting to be put in order.';
      case TripNextStep.ready:
        return days.length == 1
            ? 'Your day is in order.'
            : 'All ${days.length} days are in order.';
      case TripNextStep.today:
      case TripNextStep.finished:
        return null;
    }
  }

  /// "Days 1 and 2", "Days 1, 2 and 4", "None yet", "All days".
  String get orderLabel {
    if (days.isEmpty) return placesDone ? 'Nothing yet' : 'Not yet';
    if (daysInOrder.isEmpty) return 'None yet';
    if (daysInOrder.length == days.length) {
      return days.length == 1 ? 'Day ${dayNumbers[days.first]}' : 'All days';
    }
    final nums = [for (final d in daysInOrder) dayNumbers[d]!];
    if (nums.length == 1) return 'Day ${nums.first}';
    final head = nums.sublist(0, nums.length - 1).join(', ');
    return 'Days $head and ${nums.last}';
  }

  /// "Finished · 21 of 24 visited".
  String get finishedLine =>
      planned == 0 ? 'Finished' : 'Finished · $visited of $planned visited';
}

/// What the map shows after an Optimize (flow plan step 8; board UX-1b,
/// UX-1c): the trip-ready sheet or "Almost ready".
enum TripReadyMoment { ready, almost }

/// The moment [p] earns, by the tracker's own test, so the sheet can never
/// say READY while its tracker says "Not yet". Null for a trip that has
/// ended or has nothing left to visit.
TripReadyMoment? tripReadyMomentOf(TripProgress p) {
  if (p.ended || p.days.isEmpty) return null;
  if (p.ready) return TripReadyMoment.ready;
  if (p.oneDayToGo) return TripReadyMoment.almost;
  return null;
}

DateTime _d(DateTime x) => DateTime(x.year, x.month, x.day);

/// Builds the progress of [trip] from all saved [places] (other trips'
/// ignored) and its saved day [plans] (keyed by `dayPlanKey`).
TripProgress tripProgressOf(
  Trip trip,
  List<SavedLocation> places,
  Map<String, DayPlan> plans,
  DateTime now,
) {
  final today = _d(now);
  final mine = [
    for (final p in places)
      if (p.tripId == trip.id) p
  ];
  final start = trip.startDate == null ? null : _d(trip.startDate!);
  final end = trip.endDate == null ? null : _d(trip.endDate!);
  final dated = !trip.datesTbd && start != null && end != null;
  final ended = dated && end.isBefore(today);
  final underway = dated && !today.isBefore(start) && !today.isAfter(end);

  var toSort = 0;
  var visited = 0;
  var planned = 0;
  final byDay = <DateTime, List<SavedLocation>>{};
  for (final p in mine) {
    final day = p.scheduledDate;
    if (day == null) {
      if (!p.isDone && !p.isSkipped) toSort++;
      continue;
    }
    if (!p.isAccommodation) {
      planned++;
      if (p.isDone || (ended && !p.isSkipped)) visited++;
    }
    if (p.isAccommodation || p.isDone || p.isSkipped) continue;
    final k = _d(day);
    if (k.isBefore(today)) continue; // past days are not put in order
    byDay.putIfAbsent(k, () => []).add(p);
  }

  final days = byDay.keys.toList()..sort();
  final inOrder = <DateTime>[];
  final numbers = <DateTime, int>{};
  final stops = <DateTime, int>{};
  for (final d in days) {
    final list = byDay[d]!;
    stops[d] = list.length;
    numbers[d] = start == null ? 1 : daySpanDays(start, d) + 1;
    final plan = plans[dayPlanKey(d)];
    final fresh = plan != null &&
        plan.routed &&
        joinedSinceRouted(plan, [for (final l in list) l.id]).isEmpty;
    if (list.length < 2 || fresh) inOrder.add(d);
  }

  return TripProgress(
    places: mine.length,
    toSort: toSort,
    days: days,
    daysInOrder: inOrder,
    dayNumbers: numbers,
    stopsOn: stops,
    ended: ended,
    underway: underway,
    visited: visited,
    planned: planned,
  );
}
