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
    final wait = dayWaits(
      startMinute: 540,
      day: day,
      legSeconds: const [1500, 720],
      stops: const [
        (id: 'a', stay: stay, setMinute: null),
        (id: 'b', stay: stay, setMinute: null),
        (id: 'c', stay: stay, setMinute: 840),
      ],
    );
    expect(wait, const Duration(hours: 3, minutes: 23));
    // Reached after its time: no wait.
    expect(
        dayWaits(
          startMinute: 540,
          day: day,
          legSeconds: const [1500],
          stops: const [
            (id: 'a', stay: stay, setMinute: null),
            (id: 'b', stay: stay, setMinute: 560),
          ],
        ),
        Duration.zero);
    // No set times and no rides: no wait.
    expect(
        dayWaits(
          startMinute: 540,
          day: day,
          legSeconds: const [1500],
          stops: const [
            (id: 'a', stay: stay, setMinute: null),
            (id: 'b', stay: stay, setMinute: null),
          ],
        ),
        Duration.zero);
  });

  // The list waits for each leg's first bus or train (timing_simulation),
  // so the day ends later by as much (Seoul, 2026-12-16: the list ended at
  // 1:00 PM, the heading at 12:35 PM).
  group('waiting for rides', () {
    const stay = Duration(minutes: 30);
    String iso(int hour, int minute) =>
        DateTime(2027, 4, 10, hour, minute).toUtc().toIso8601String();

    test('each first ride is waited for, the walk to it included', () {
      // Leave a at 9:30; the bus leaves 9:45 after 6 min of walking (wait
      // 9); 12 min to b, so b 9:51 to 10:21; the next bus is a week ahead
      // as Google was asked, 10:30 after 3 min (wait 6).
      final wait = dayWaits(
        startMinute: 540,
        day: day,
        legSeconds: const [720, 600],
        legArrives: const ['b', 'c'],
        legDeparts: [
          iso(9, 45),
          DateTime(2027, 4, 17, 10, 30).toUtc().toIso8601String(),
        ],
        legWalkSeconds: const [360, 180],
        stops: const [
          (id: 'a', stay: stay, setMinute: null),
          (id: 'b', stay: stay, setMinute: null),
          (id: 'c', stay: stay, setMinute: null),
        ],
      );
      expect(wait, const Duration(minutes: 15));
    });

    test('a leg into the first stop comes before it', () {
      // From the phone at 9:00: bus at 9:10 after 4 min (wait 6), 20 min
      // to a, a 9:26 to 9:56; walk on to b.
      final wait = dayWaits(
        startMinute: 540,
        day: day,
        legSeconds: const [1200, 300],
        legArrives: const ['a', 'b'],
        legDeparts: [iso(9, 10), null],
        legWalkSeconds: const [240, 0],
        stops: const [
          (id: 'a', stay: stay, setMinute: null),
          (id: 'b', stay: stay, setMinute: 600),
        ],
      );
      // 6 for the bus, then b reached 10:01, after its 10:00: no more.
      expect(wait, const Duration(minutes: 6));
    });

    test('a drawn route keeps its rides for the trip page', () {
      final s = DayRouteSummary.fromLegs('k', [
        {
          'duration': const Duration(minutes: 12),
          'distance': 2000,
          'toId': 'b',
          'departureTime': iso(9, 45),
          'transitSteps': const [
            {'mode': 'WALK', 'durationSeconds': 360},
            {'mode': 'TRANSIT', 'durationSeconds': 360},
          ],
        },
        {'duration': const Duration(minutes: 5), 'distance': 300, 'toId': 'c'},
      ]);
      final back = DayRouteSummary.fromJson(s.toJson())!;
      expect(back.legArrives, ['b', 'c']);
      expect(back.legDeparts, [iso(9, 45), null]);
      expect(back.legWalkSeconds, [360, 0]);
      // A day without rides keeps no ride fields.
      final walked = DayRouteSummary.fromLegs('k', [
        {'duration': const Duration(minutes: 5), 'distance': 300, 'toId': 'b'},
      ]);
      expect(walked.toJson().containsKey('legs_dep'), isFalse);
      expect(DayRouteSummary.fromJson(walked.toJson())!.legDeparts, isEmpty);
    });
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
