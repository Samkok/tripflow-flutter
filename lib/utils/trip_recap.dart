import '../models/day_plan.dart';
import '../models/saved_location.dart';
import '../models/trip.dart';
import 'passport.dart';
import 'trip_dates.dart';

/// One day of a trip's recap: "Day 2 · 4 of 5", and a station per stop in
/// the day's saved order, filled when visited.
class RecapDay {
  final int number;
  final DateTime date;
  final List<bool> stops;

  const RecapDay(
      {required this.number, required this.date, required this.stops});

  int get visited => stops.where((v) => v).length;
  int get planned => stops.length;
}

/// A trip, by the numbers (flow plan section 5, "Trip finished"): the
/// places visited, the days, and a line per day. The same visited rule as
/// the passport ([placeWasVisited]).
class TripRecap {
  final int visited;
  final int planned;
  final int dayCount;
  final List<RecapDay> days;

  const TripRecap({
    required this.visited,
    required this.planned,
    required this.dayCount,
    required this.days,
  });
}

DateTime _d(DateTime x) => DateTime(x.year, x.month, x.day);

TripRecap recapOf(
  Trip trip,
  List<SavedLocation> places,
  Map<String, DayPlan> plans,
  DateTime now,
) {
  final start = trip.startDate == null ? null : _d(trip.startDate!);
  final end = trip.endDate == null ? null : _d(trip.endDate!);
  final byDay = <DateTime, List<SavedLocation>>{};
  for (final p in places) {
    if (p.tripId != trip.id || p.isAccommodation) continue;
    final day = p.scheduledDate;
    if (day == null) continue;
    byDay.putIfAbsent(_d(day), () => []).add(p);
  }
  final dates = byDay.keys.toList()..sort();
  final days = <RecapDay>[];
  var visited = 0;
  var planned = 0;
  for (final date in dates) {
    final ordered = orderByPlan(byDay[date]!,
        id: (l) => l.id,
        addedAt: (l) => l.createdAt,
        plan: plans[dayPlanKey(date)]);
    final stops = [for (final l in ordered) placeWasVisited(l, trip, now)];
    visited += stops.where((v) => v).length;
    planned += stops.length;
    days.add(RecapDay(
      number: start == null ? days.length + 1 : daySpanDays(start, date) + 1,
      date: date,
      stops: stops,
    ));
  }
  final span = start != null && end != null && !trip.datesTbd
      ? daySpanDays(start, end) + 1
      : days.length;
  return TripRecap(
    visited: visited,
    planned: planned,
    dayCount: span < 1 ? 1 : span,
    days: days,
  );
}

/// "with Mia and Ken", "with Mia, Ken and Ana", "" for nobody.
String withNames(List<String> names) {
  final n = [
    for (final s in names)
      if (s.trim().isNotEmpty) s.trim()
  ];
  if (n.isEmpty) return '';
  if (n.length == 1) return 'with ${n.first}';
  return 'with ${n.sublist(0, n.length - 1).join(', ')} and ${n.last}';
}
