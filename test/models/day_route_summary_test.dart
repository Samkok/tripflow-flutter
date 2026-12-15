import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/models/day_plan.dart';
import 'package:voyza/models/day_route_summary.dart';
import 'package:voyza/services/day_distribution/distribution_constants.dart';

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
    expect(back.legSeconds, [1500, 720]);
    expect(DayRouteSummary.fromJson({'key': 1}), isNull);
    // Numbers kept before step 4 have no legs.
    expect(
        DayRouteSummary.fromJson(
                {'key': 'k', 'travel_s': 60, 'distance_m': 10})!
            .legSeconds,
        isEmpty);
  });

  // Flow plan, step 4: a stop held at a set time makes the day wait.
  test('waiting for a set time counts towards when the day ends', () {
    const stay = Duration(minutes: 30);
    // 9:00 start at a, 25 min to b, 12 min to c, which is booked at 14:00:
    // c is reached at 10:37 and waits until 14:00.
    final wait = setTimeWait(
      startMinute: 540,
      legSeconds: const [1500, 720],
      stops: const [
        (stay: stay, setMinute: null),
        (stay: stay, setMinute: null),
        (stay: stay, setMinute: 840),
      ],
    );
    expect(wait, const Duration(hours: 3, minutes: 23));
    // Reached after its time: no wait.
    expect(
        setTimeWait(
          startMinute: 540,
          legSeconds: const [1500],
          stops: const [
            (stay: stay, setMinute: null),
            (stay: stay, setMinute: 560),
          ],
        ),
        Duration.zero);
    // No set times: no wait.
    expect(
        setTimeWait(
          startMinute: 540,
          legSeconds: const [1500],
          stops: const [
            (stay: stay, setMinute: null),
            (stay: stay, setMinute: null),
          ],
        ),
        Duration.zero);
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
    final today = DateTime(2027, 4, 10);
    expect(
        dayStartMinute(planStart: 480, sessionStart: 600, now: now, day: today),
        600);
    expect(dayStartMinute(planStart: 480, now: now, day: today), 480);
    expect(dayStartMinute(now: now, day: today), 665);
  });

  test('a future day starts when Auto-plan starts it, not at the clock', () {
    final now = DateTime(2027, 4, 10, 0, 24);
    final later = DateTime(2027, 4, 12);
    expect(dayStartMinute(now: now, day: later), kDayStartMinute);
    expect(dayStartMinute(now: now, day: DateTime(2100, 1, 3)), kDayStartMinute,
        reason: 'a trip without dates sits on the 2100 anchor');
    expect(dayStartMinute(now: now, day: later, arrivalStart: 15 * 60), 15 * 60,
        reason: 'the arrival day starts after the arrival');
    expect(dayStartMinute(planStart: 7 * 60, now: now, day: later), 7 * 60,
        reason: 'a saved start still wins');
  });

  test('today never starts before the arrival', () {
    final today = DateTime(2027, 4, 10);
    expect(
        dayStartMinute(
            now: DateTime(2027, 4, 10, 8), day: today, arrivalStart: 14 * 60),
        14 * 60);
    expect(
        dayStartMinute(
            now: DateTime(2027, 4, 10, 16), day: today, arrivalStart: 14 * 60),
        16 * 60);
  });
}
