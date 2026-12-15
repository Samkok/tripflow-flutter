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

  const DayRouteSummary({
    required this.key,
    required this.travelSeconds,
    required this.distanceMeters,
  });

  Duration get travel => Duration(seconds: travelSeconds);

  Map<String, dynamic> toJson() => {
        'key': key,
        'travel_s': travelSeconds,
        'distance_m': distanceMeters,
      };

  static DayRouteSummary? fromJson(Object? json) {
    if (json is! Map) return null;
    final key = json['key'];
    final travel = json['travel_s'];
    final distance = json['distance_m'];
    if (key is! String || travel is! num || distance is! num) return null;
    return DayRouteSummary(
      key: key,
      travelSeconds: travel.toInt(),
      distanceMeters: distance.toInt(),
    );
  }

  /// The summary of [legs] (the router's legDetails: 'duration' and
  /// 'distance' per leg) for the route [key] names.
  factory DayRouteSummary.fromLegs(
      String key, List<Map<String, dynamic>> legs) {
    var travel = Duration.zero;
    var distance = 0.0;
    for (final leg in legs) {
      final d = leg['duration'];
      if (d is Duration) travel += d;
      distance += (leg['distance'] as num?)?.toDouble() ?? 0;
    }
    return DayRouteSummary(
      key: key,
      travelSeconds: travel.inSeconds,
      distanceMeters: distance.round(),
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

/// When a day starts, in minutes after midnight, in the order the map's
/// arrival times use: a time picked on this phone this session (only a
/// view-only member's pick stays there; an editor's is saved in the plan),
/// else the day's saved start, else now.
int dayStartMinute(
        {int? planStart, int? sessionStart, required DateTime now}) =>
    sessionStart ?? planStart ?? now.hour * 60 + now.minute;
