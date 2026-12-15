import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/models/day_plan.dart';
import 'package:voyza/models/day_route_summary.dart';

/// Build step 3 of the flow plan: the day heading's travel time and end.
void main() {
  final day = DateTime(2027, 4, 10);
  String clock(int m) => '${m ~/ 60}:${(m % 60).toString().padLeft(2, '0')}';

  test('the numbers of a drawn route add up its legs', () {
    final s = DayRouteSummary.fromLegs('k', [
      {'duration': const Duration(minutes: 25), 'distance': 8000},
      {'duration': const Duration(minutes: 12), 'distance': 950.4},
    ]);
    expect(s.travel, const Duration(minutes: 37));
    expect(s.distanceMeters, 8950);
    final back = DayRouteSummary.fromJson(s.toJson())!;
    expect(back.key, 'k');
    expect(back.travelSeconds, s.travelSeconds);
    expect(DayRouteSummary.fromJson({'key': 1}), isNull);
  });

  test('the key changes with the order, the start and the stops left', () {
    final plan = DayPlan(
        tripId: 't', day: day, stopOrder: const ['a', 'b', 'c'], routed: true);
    final key = dayRouteKey(plan, const ['a', 'b', 'c']);
    expect(dayRouteKey(plan, const ['a', 'b', 'c']), key);
    expect(dayRouteKey(plan, const ['b', 'c']), isNot(key),
        reason: 'a stop done since');
    expect(
        dayRouteKey(plan.withOrder(const ['b', 'a', 'c'], routed: true),
            const ['b', 'a', 'c']),
        isNot(key));
    expect(
        dayRouteKey(
            plan.copyWith(startRef: 'current_location'), const ['a', 'b', 'c']),
        isNot(key));
    expect(
        dayRouteKey(plan.copyWith(updatedBy: 'mia', updatedAt: DateTime(2027)),
            const ['a', 'b', 'c']),
        key,
        reason: 'who saved it does not change the route');
  });

  test('the line: travel, then when the last place is left', () {
    expect(
        dayRouteLine(
          travel: const Duration(hours: 1, minutes: 12),
          stays: const Duration(hours: 2),
          startMinute: 9 * 60,
          showEnd: true,
          clock: clock,
        ),
        '1h 12m travel · ends 12:12');
    expect(
        dayRouteLine(
          travel: const Duration(minutes: 35),
          stays: Duration.zero,
          startMinute: 9 * 60,
          showEnd: false,
          clock: clock,
        ),
        '35m travel',
        reason: 'a day already over says no end');
    expect(
        dayEndMinute(
            travel: const Duration(hours: 1),
            stays: const Duration(hours: 2),
            startMinute: 22 * 60),
        60,
        reason: 'past midnight wraps round');
  });

  test('the start: this session\'s pick, else the day\'s saved one, else now',
      () {
    final now = DateTime(2027, 4, 10, 11, 5);
    expect(dayStartMinute(planStart: 480, sessionStart: 600, now: now), 600);
    expect(dayStartMinute(planStart: 480, now: now), 480);
    expect(dayStartMinute(now: now), 665);
  });
}
