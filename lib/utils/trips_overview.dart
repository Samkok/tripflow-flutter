import 'package:intl/intl.dart';

import '../models/trip.dart';
import 'trip_dates.dart';
import 'trip_progress.dart';

/// A trip in the Trips tab: one of yours, or one shared with you.
class TripEntry {
  const TripEntry(this.trip, {this.permission});

  final Trip trip;

  /// 'write' or 'read' for a trip shared with you; null for your own.
  final String? permission;

  bool get owned => permission == null;
  bool get canEdit => permission == null || permission == 'write';
}

/// Where a trip is in time, today.
enum TripPhase { underway, upcoming, undated, ended }

DateTime _d(DateTime x) => DateTime(x.year, x.month, x.day);

TripPhase tripPhaseOf(Trip t, DateTime today) {
  final start = t.startDate;
  if (t.isUndated || start == null) return TripPhase.undated;
  final day = _d(today);
  final end = _d(t.endDate ?? start);
  if (end.isBefore(day)) return TripPhase.ended;
  if (!_d(start).isAfter(day)) return TripPhase.underway;
  return TripPhase.upcoming;
}

int _rank(TripPhase p) => switch (p) {
      TripPhase.underway => 0,
      TripPhase.upcoming => 1,
      TripPhase.undated => 2,
      TripPhase.ended => 3,
    };

/// The Trips tab's order: trips under way, then coming ones (soonest
/// first), then trips without dates (last changed first), then finished
/// ones (most recent first).
List<TripEntry> orderTrips(Iterable<TripEntry> entries, DateTime today) {
  final out = [...entries];
  out.sort((a, b) {
    final pa = tripPhaseOf(a.trip, today);
    final pb = tripPhaseOf(b.trip, today);
    if (pa != pb) return _rank(pa).compareTo(_rank(pb));
    switch (pa) {
      case TripPhase.underway:
      case TripPhase.upcoming:
        return a.trip.startDate!.compareTo(b.trip.startDate!);
      case TripPhase.undated:
        return b.trip.updatedAt.compareTo(a.trip.updatedAt);
      case TripPhase.ended:
        final ea = a.trip.endDate ?? a.trip.startDate!;
        final eb = b.trip.endDate ?? b.trip.startDate!;
        return eb.compareTo(ea);
    }
  });
  return out;
}

/// The trip the tab leads with (the big card): the first of [ordered],
/// unless that one has ended too.
TripEntry? leadTripOf(List<TripEntry> ordered, DateTime today) {
  if (ordered.isEmpty) return null;
  final first = ordered.first;
  return tripPhaseOf(first.trip, today) == TripPhase.ended ? null : first;
}

/// The chip on the lead card: "IN 12 DAYS", "TOMORROW", "DAY 2 OF 4",
/// "TODAY" (a one-day trip under way). Null without dates or once ended.
String? countdownLabel(Trip t, DateTime today) {
  switch (tripPhaseOf(t, today)) {
    case TripPhase.upcoming:
      final n = daySpanDays(_d(today), _d(t.startDate!));
      return n == 1 ? 'TOMORROW' : 'IN $n DAYS';
    case TripPhase.underway:
      final start = _d(t.startDate!);
      final total = daySpanDays(start, _d(t.endDate ?? start)) + 1;
      if (total == 1) return 'TODAY';
      return 'DAY ${daySpanDays(start, _d(today)) + 1} OF $total';
    case TripPhase.undated:
    case TripPhase.ended:
      return null;
  }
}

/// "14–17 April", "28 Apr – 3 May", "30 Dec 2026 – 2 Jan 2027",
/// "No dates yet". The year shows only when it isn't this year's.
String tripDatesLabel(Trip t, DateTime today) {
  final start = t.startDate;
  if (t.isUndated || start == null) return 'No dates yet';
  final s = _d(start);
  final e = _d(t.endDate ?? start);
  final otherYear = s.year != today.year || e.year != today.year;
  final y = otherYear ? ' ${e.year}' : '';
  if (s == e) return '${DateFormat('d MMMM').format(s)}$y';
  if (s.year == e.year && s.month == e.month) {
    return '${s.day}–${DateFormat('d MMMM').format(e)}$y';
  }
  if (s.year == e.year) {
    return '${DateFormat('d MMM').format(s)} – '
        '${DateFormat('d MMM').format(e)}$y';
  }
  return '${DateFormat('d MMM y').format(s)} – '
      '${DateFormat('d MMM y').format(e)}';
}

/// "14 places", "6 places to sort", "9 places · 2 to sort",
/// "No places yet".
String placesPart(TripProgress p) {
  if (p.places == 0) return 'No places yet';
  final n = p.places == 1 ? '1 place' : '${p.places} places';
  if (p.toSort == 0) return n;
  if (p.toSort == p.places) return '$n to sort';
  return '$n · ${p.toSort} to sort';
}

/// The line under the lead card's name: "14–17 April · 14 places".
String leadFactsLine(Trip t, TripProgress p, DateTime today) =>
    '${tripDatesLabel(t, today)} · ${placesPart(p)}';

/// The line under a trip's name in the list: "No dates yet · 6 places to
/// sort", "Finished · 21 of 24 visited", "On now · 14 places".
String tripRowLine(Trip t, TripProgress p, DateTime today) {
  switch (tripPhaseOf(t, today)) {
    case TripPhase.ended:
      return p.places == 0 ? 'Finished' : p.finishedLine;
    case TripPhase.underway:
      return 'On now · ${placesPart(p)}';
    case TripPhase.upcoming:
    case TripPhase.undated:
      return '${tripDatesLabel(t, today)} · ${placesPart(p)}';
  }
}
