import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voyza/models/day_plan.dart';
import 'package:voyza/repositories/day_plan_repository.dart';
import 'package:voyza/utils/trip_dates.dart';

DayPlanRepository _guestRepo() =>
    DayPlanRepository(client: () => null, currentUserId: () => null);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a guest\'s order is kept on the phone and survives a restart',
      () async {
    final day = DateTime(2027, 5, 1);
    await _guestRepo().save(DayPlan(
        tripId: 't1', day: day, stopOrder: const ['b', 'a'], routed: true));

    // A fresh repository = the app started again.
    final again = await _guestRepo().get('t1', day);
    expect(again?.stopOrder, ['b', 'a']);
    expect(again?.routed, isTrue);
    expect(await _guestRepo().get('t2', day), isNull,
        reason: 'plans are per trip');
  });

  test('watch emits the saved plans and every change', () async {
    final repo = _guestRepo();
    final day = DateTime(2027, 5, 2);
    final seen = <Map<String, DayPlan>>[];
    final sub = repo.watch('t1').listen(seen.add);
    await Future<void>.delayed(Duration.zero);
    await repo.save(DayPlan(tripId: 't1', day: day, stopOrder: const ['x']));
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    expect(seen.first, isEmpty);
    expect(seen.last['2027-05-02']?.stopOrder, ['x']);
  });

  test('setting dates moves every saved day with the plan', () async {
    final repo = _guestRepo();
    await repo.save(DayPlan(
        tripId: 't1', day: DateTime(2100, 1, 1), stopOrder: const ['a']));
    await repo.save(DayPlan(
        tripId: 't1', day: DateTime(2100, 1, 2), stopOrder: const ['b']));

    final days = daySpanDays(DateTime(2100), DateTime(2027, 6, 10));
    await repo.shiftDays('t1', days);

    final fresh = _guestRepo();
    expect((await fresh.get('t1', DateTime(2027, 6, 10)))?.stopOrder, ['a']);
    expect((await fresh.get('t1', DateTime(2027, 6, 11)))?.stopOrder, ['b']);
    expect(await fresh.get('t1', DateTime(2100, 1, 1)), isNull);
  });

  test('rescheduling a day later: each order stays with its own day', () async {
    final repo = _guestRepo();
    for (final (d, id) in [(16, 'a'), (17, 'b'), (18, 'c')]) {
      await repo.save(
          DayPlan(tripId: 't1', day: DateTime(2026, 12, d), stopOrder: [id]));
    }

    // 16-18 Dec becomes 17-19 Dec: the days overlap.
    await repo.moveDays('t1', 1);

    final fresh = _guestRepo();
    expect((await fresh.get('t1', DateTime(2026, 12, 17)))?.stopOrder, ['a']);
    expect((await fresh.get('t1', DateTime(2026, 12, 18)))?.stopOrder, ['b']);
    expect((await fresh.get('t1', DateTime(2026, 12, 19)))?.stopOrder, ['c']);
    expect(await fresh.get('t1', DateTime(2026, 12, 16)), isNull);
  });
}
