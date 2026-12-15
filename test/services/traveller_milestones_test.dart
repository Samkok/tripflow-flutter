import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voyza/models/trip.dart';
import 'package:voyza/services/analytics_service.dart';
import 'package:voyza/services/traveller_milestones.dart';

Trip _trip(
    {String id = 't1', DateTime? start, int days = 4, bool tbd = false}) {
  final s = start ?? DateTime(2026, 10, 5);
  return Trip(
    id: id,
    userId: 'u1',
    name: 'Kyoto',
    startDate: s,
    endDate: DateTime(s.year, s.month, s.day + days - 1),
    datesTbd: tbd,
    createdAt: s,
    updatedAt: s,
  );
}

void main() {
  late List<String> fired;

  setUp(() {
    fired = [];
    AnalyticsService.debugOnFire = (name, _) => fired.add(name);
  });
  tearDown(() => AnalyticsService.debugOnFire = null);

  test('day number counts from 1, null outside the dates or undated', () {
    final trip = _trip();
    expect(
        TravellerMilestones.tripDayNumber(trip, DateTime(2026, 10, 5, 23)), 1);
    expect(TravellerMilestones.tripDayNumber(trip, DateTime(2026, 10, 8)), 4);
    expect(
        TravellerMilestones.tripDayNumber(trip, DateTime(2026, 10, 9)), isNull);
    expect(
        TravellerMilestones.tripDayNumber(
            _trip(tbd: true), DateTime(2026, 10, 6)),
        isNull);
  });

  test('activated: the first route in the first session only', () async {
    SharedPreferences.setMockInitialValues({'review_prompt_sessions': 1});
    await TravellerMilestones.routeMade();
    await TravellerMilestones.routeMade();
    expect(fired, ['traveller_activated']);

    fired.clear();
    SharedPreferences.setMockInitialValues({'review_prompt_sessions': 3});
    await TravellerMilestones.routeMade();
    expect(fired, isEmpty, reason: 'first route came in a later session');
  });

  test('on-trip: two opened trip days, then a stop done, once per trip',
      () async {
    SharedPreferences.setMockInitialValues({});
    final trip = _trip();
    await TravellerMilestones.appOpened([trip], now: DateTime(2026, 10, 5, 9));
    await TravellerMilestones.appOpened([trip], now: DateTime(2026, 10, 5, 18));
    expect(fired, ['trip_day_opened'], reason: 'once per day');

    await TravellerMilestones.stopDone(trip, now: DateTime(2026, 10, 5, 19));
    expect(fired, ['trip_day_opened'], reason: 'only one day opened so far');

    await TravellerMilestones.appOpened([trip], now: DateTime(2026, 10, 6, 8));
    await TravellerMilestones.stopDone(trip, now: DateTime(2026, 10, 6, 10));
    await TravellerMilestones.stopDone(trip, now: DateTime(2026, 10, 6, 11));
    expect(fired, ['trip_day_opened', 'trip_day_opened', 'on_trip_traveller']);
  });

  test('a trip not running today records nothing', () async {
    SharedPreferences.setMockInitialValues({});
    await TravellerMilestones.appOpened([_trip()], now: DateTime(2026, 11, 1));
    expect(fired, isEmpty);
  });
}
