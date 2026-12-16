import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/models/day_plan.dart';

class _Stop {
  _Stop(this.id, this.added);
  final String id;
  final DateTime added;
}

List<String> _ids(List<_Stop> stops, DayPlan? plan) =>
    orderByPlan(stops, id: (s) => s.id, addedAt: (s) => s.added, plan: plan)
        .map((s) => s.id)
        .toList();

void main() {
  final day = DateTime(2027, 3, 4);
  final a = _Stop('a', DateTime(2027, 1, 1, 9));
  final b = _Stop('b', DateTime(2027, 1, 1, 10));
  final c = _Stop('c', DateTime(2027, 1, 1, 11));
  final d = _Stop('d', DateTime(2027, 1, 1, 12));

  group('orderByPlan', () {
    test('without a plan: the added order, oldest first', () {
      expect(_ids([c, a, b], null), ['a', 'b', 'c']);
    });

    test('follows the saved order', () {
      final plan = DayPlan(tripId: 't', day: day, stopOrder: ['c', 'a', 'b']);
      expect(_ids([a, b, c], plan), ['c', 'a', 'b']);
    });

    test('a place added since joins at the end; gone ids are ignored', () {
      final plan =
          DayPlan(tripId: 't', day: day, stopOrder: ['c', 'gone', 'a', 'b']);
      expect(_ids([d, a, b, c], plan), ['c', 'a', 'b', 'd']);
    });
  });

  test('the row survives a round trip through JSON', () {
    final plan = DayPlan(
      tripId: 't',
      day: day,
      stopOrder: const ['b', 'a'],
      routed: true,
      startRef: 'current_location',
      endRef: 'a',
      travelStyle: 'walk',
      maxWalkM: 1200,
      legModes: const {'b>a': 'transit'},
      previousOrder: const ['a', 'b'],
      previousRouted: false,
    );
    final back = DayPlan.fromJson(plan.toJson());
    expect(back.key, '2027-03-04');
    expect(back.day, day);
    expect(back.contentKey, plan.contentKey);
    expect(back.previousOrder, ['a', 'b']);
    expect(back.previousRouted, false);
    expect(plan.toRow().containsKey('updated_by'), isFalse,
        reason: 'the server signs the change');
  });

  test('a server timestamp for the day still lands on that calendar day', () {
    expect(parseDayPlanKey('2100-01-03T00:00:00+00:00'), DateTime(2100, 1, 3));
  });

  test('a new order keeps the one it replaces for Undo', () {
    final plan = DayPlan(tripId: 't', day: day, stopOrder: const ['a', 'b']);
    final next = plan.withOrder(const ['b', 'a'], routed: true);
    expect(next.stopOrder, ['b', 'a']);
    expect(next.routed, isTrue);
    expect(next.previousOrder, ['a', 'b']);
    expect(next.previousRouted, isFalse);
    expect(next.contentKey, isNot(plan.contentKey));
  });

  group('joinedSinceRouted', () {
    test('lists the places a routed day\'s order does not cover, in order', () {
      final plan = DayPlan(
          tripId: 't', day: day, stopOrder: const ['a', 'b'], routed: true);
      expect(joinedSinceRouted(plan, ['a', 'c', 'b', 'd']), ['c', 'd']);
      expect(joinedSinceRouted(plan, ['b', 'a']), isEmpty);
    });

    test('a day that is not a route has nothing to re-optimize', () {
      expect(joinedSinceRouted(null, ['a']), isEmpty);
      expect(
          joinedSinceRouted(
              DayPlan(tripId: 't', day: day, stopOrder: const ['a']),
              ['a', 'b']),
          isEmpty);
    });
  });
}
