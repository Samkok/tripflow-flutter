import '../services/day_distribution/distribution_constants.dart';
import '../services/timing_simulation.dart' show rideWait, walkBeforeFirstRide;
import 'day_plan.dart';

/// What a day's drawn route adds up to (flow plan, build step 3): the
/// travel time and distance Google gave for it. Kept on this phone for
/// every day the map has drawn, so the trip page can head each routed day
/// with its travel time and when it ends, not only the day the map shows.
///
/// Stays are not kept: the heading adds them when it is shown, so a changed
/// stay counts at once without drawing the route again.
class DayRouteSummary {
  /// [dayRouteKey] of the route these numbers belong to.
  final String key;
  final int travelSeconds;
  final int distanceMeters;

  /// Each leg's travel, in visit order: what [dayWaits] walks the day
  /// with. Empty for numbers kept before step 4.
  final List<int> legSeconds;

  /// Each leg's end: the stop it reaches ('toId'). Empty for numbers kept
  /// before rides were waited for.
  final List<String?> legArrives;

  /// Each leg's first ride: when it leaves (Google's ISO time, null for a
  /// leg without one) and the seconds walked to it ([rideWait]). Empty
  /// for numbers kept before rides were waited for.
  final List<String?> legDeparts;
  final List<int> legWalkSeconds;

  const DayRouteSummary({
    required this.key,
    required this.travelSeconds,
    required this.distanceMeters,
    this.legSeconds = const [],
    this.legArrives = const [],
    this.legDeparts = const [],
    this.legWalkSeconds = const [],
  });

  Duration get travel => Duration(seconds: travelSeconds);

  Map<String, dynamic> toJson() => {
        'key': key,
        'travel_s': travelSeconds,
        'distance_m': distanceMeters,
        if (legSeconds.isNotEmpty) 'legs_s': legSeconds,
        if (legArrives.isNotEmpty) 'legs_to': legArrives,
        if (legDeparts.any((d) => d != null)) ...{
          'legs_dep': legDeparts,
          'legs_walk_s': legWalkSeconds,
        },
      };

  static DayRouteSummary? fromJson(Object? json) {
    if (json is! Map) return null;
    final key = json['key'];
    final travel = json['travel_s'];
    final distance = json['distance_m'];
    if (key is! String || travel is! num || distance is! num) return null;
    final legs = json['legs_s'];
    List<String?> strings(Object? list) => list is List
        ? [for (final s in list) s is String ? s : null]
        : const [];
    final walks = json['legs_walk_s'];
    return DayRouteSummary(
      key: key,
      travelSeconds: travel.toInt(),
      distanceMeters: distance.toInt(),
      legSeconds: legs is List
          ? [
              for (final s in legs)
                if (s is num) s.toInt()
            ]
          : const [],
      legArrives: strings(json['legs_to']),
      legDeparts: strings(json['legs_dep']),
      legWalkSeconds: walks is List
          ? [for (final s in walks) s is num ? s.toInt() : 0]
          : const [],
    );
  }

  /// The summary of [legs] (the router's legDetails: 'duration' and
  /// 'distance' per leg) for the route [key] names.
  factory DayRouteSummary.fromLegs(
      String key, List<Map<String, dynamic>> legs) {
    var travel = Duration.zero;
    var distance = 0.0;
    final legSeconds = <int>[];
    for (final leg in legs) {
      final d = leg['duration'];
      if (d is Duration) travel += d;
      legSeconds.add(d is Duration ? d.inSeconds : 0);
      distance += (leg['distance'] as num?)?.toDouble() ?? 0;
    }
    return DayRouteSummary(
      key: key,
      travelSeconds: travel.inSeconds,
      distanceMeters: distance.round(),
      legSeconds: legSeconds,
      legArrives: [for (final leg in legs) leg['toId'] as String?],
      legDeparts: [for (final leg in legs) leg['departureTime'] as String?],
      legWalkSeconds: [
        for (final leg in legs)
          walkBeforeFirstRide(leg['transitSteps'] as List?)
      ],
    );
  }
}

/// The route a day's numbers answer to: the plan's choices (order, start,
/// end, travel style, modes) and the stops still to visit. Numbers saved
/// under another key are out of date and are not shown.
String dayRouteKey(DayPlan plan, Iterable<String> remainingIds) =>
    '${plan.contentKey}#${remainingIds.join(',')}';

/// "2h 49m", "35m".
String formatTravelTime(Duration d) {
  final hours = d.inHours;
  final minutes = d.inMinutes % 60;
  return hours > 0 ? '${hours}h ${minutes}m' : '${minutes}m';
}

/// The day's line under its heading: "1h 12m travel · ends 4:30 PM".
///
/// The day starts at [startMinute] (minutes after midnight), travels for
/// [travel] and stays [stays] in all; it ends when the last place is left.
/// [showEnd] is false for a day already over. [clock] writes a minute of
/// the day the way the device shows times.
String dayRouteLine({
  required Duration travel,
  required Duration stays,
  required int startMinute,
  required bool showEnd,
  required String Function(int minute) clock,
}) =>
    dayRouteParts(
      travel: travel,
      stays: stays,
      startMinute: startMinute,
      showEnd: showEnd,
      clock: clock,
    ).join(' · ');

/// [dayRouteLine]'s parts, for a screen that wraps between them only.
List<String> dayRouteParts({
  required Duration travel,
  required Duration stays,
  required int startMinute,
  required bool showEnd,
  required String Function(int minute) clock,
}) =>
    [
      '${formatTravelTime(travel)} travel',
      if (showEnd)
        'ends ${clock(dayEndMinute(travel: travel, stays: stays, startMinute: startMinute))}',
    ];

/// The minute of the day the last place is left: [startMinute] plus the
/// travel and the stays, past midnight wrapping round.
int dayEndMinute({
  required Duration travel,
  required Duration stays,
  required int startMinute,
}) =>
    (startMinute + (travel + stays).inMinutes) % (24 * 60);

/// How long a day waits, to add to its stays when saying when it ends:
/// for each transit leg's first ride ([rideWait]) and for stops held at a
/// set time (flow plan, step 4), as the day's list counts them
/// (simulateTrip). [stops] are the places still to visit, in order; the
/// day starts at [startMinute] on [day]. The legs, in visit order:
/// [legSeconds] their travel, [legArrives] the stop each reaches,
/// [legDeparts] and [legWalkSeconds] their first ride and the walk to it.
/// A leg that reaches the first stop comes before it (a day started from
/// the phone's position); otherwise the first stop is reached at the
/// start, and each next one a leg later. A missing leg counts as none.
/// Each stop is left after its stay; one reached before its set time
/// waits for it.
Duration dayWaits({
  required int startMinute,
  required DateTime day,
  required List<int> legSeconds,
  required List<({String id, Duration stay, int? setMinute})> stops,
  List<String?> legArrives = const [],
  List<String?> legDeparts = const [],
  List<int> legWalkSeconds = const [],
}) {
  final midnight = DateTime(day.year, day.month, day.day);
  var clock = startMinute * 60; // seconds after midnight
  var waited = 0;
  void travel(int k) {
    if (k >= legSeconds.length) return;
    if (k < legDeparts.length) {
      final wait = rideWait(
        legDeparts[k],
        k < legWalkSeconds.length ? legWalkSeconds[k] : 0,
        midnight.add(Duration(seconds: clock)),
      ).inSeconds;
      waited += wait;
      clock += wait;
    }
    clock += legSeconds[k];
  }

  var next = 0;
  if (stops.isNotEmpty &&
      legArrives.isNotEmpty &&
      legArrives.first == stops.first.id) {
    travel(0);
    next = 1;
  }
  for (var i = 0; i < stops.length; i++) {
    if (i > 0) travel(next++);
    final set = stops[i].setMinute;
    if (set != null && clock < set * 60) {
      waited += set * 60 - clock;
      clock = set * 60;
    }
    clock += stops[i].stay.inSeconds;
  }
  return Duration(seconds: waited);
}

/// When [day] starts, in minutes after midnight, in the order the map's
/// arrival times use: a time picked on this phone this session (only a
/// view-only member's pick stays there; an editor's is saved in the plan),
/// else the day's saved start, else when the day would begin anyway:
/// today now (never before [arrivalStart]); any other day, a trip without
/// dates included, when Auto-plan starts it, [arrivalStart] on the arrival
/// day and [kDayStartMinute] otherwise. A future day used to start at the
/// current clock time ("ends 3:09 AM" for a day planned after midnight).
int dayStartMinute({
  int? planStart,
  int? sessionStart,
  required DateTime now,
  required DateTime day,
  int? arrivalStart,
}) {
  if (sessionStart != null) return sessionStart;
  if (planStart != null) return planStart;
  final isToday =
      day.year == now.year && day.month == now.month && day.day == now.day;
  if (!isToday) return arrivalStart ?? kDayStartMinute;
  final clock = now.hour * 60 + now.minute;
  return arrivalStart != null && arrivalStart > clock ? arrivalStart : clock;
}
