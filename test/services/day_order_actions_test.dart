import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voyza/models/day_plan.dart';
import 'package:voyza/repositories/day_plan_repository.dart';
import 'package:voyza/services/day_order_actions.dart';

DayPlanRepository _guestRepo() =>
    DayPlanRepository(client: () => null, currentUserId: () => null);

final _day = DateTime(2027, 5, 1);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('moveNextTo', () {
    const order = ['a', 'b', 'c', 'd'];
    test('down: after the stop it was dropped on', () {
      expect(moveNextTo(order, 'a', 'c', after: true), ['b', 'c', 'a', 'd']);
    });
    test('up: before the stop it was dropped on', () {
      expect(moveNextTo(order, 'd', 'b', after: false), ['a', 'd', 'b', 'c']);
    });
    test('to the very end and the very start', () {
      expect(moveNextTo(order, 'a', 'd', after: true), ['b', 'c', 'd', 'a']);
      expect(moveNextTo(order, 'd', 'a', after: false), ['d', 'a', 'b', 'c']);
    });
    test('unknown ids and itself change nothing', () {
      expect(moveNextTo(order, 'x', 'b', after: true), order);
      expect(moveNextTo(order, 'a', 'x', after: true), order);
      expect(moveNextTo(order, 'b', 'b', after: true), order);
    });
  });

  group('routeNumbers', () {
    test('a day starting at its first stop flags it (0), then 1, 2', () {
      expect(routeNumbers(['a', 'b', 'c'], 'a'), {'a': 0, 'b': 1, 'c': 2});
    });
    test('from the person\'s location or a visited stop: 1, 2, 3', () {
      expect(routeNumbers(['a', 'b'], 'current_location'), {'a': 1, 'b': 2});
      expect(routeNumbers(['a', 'b'], 'done1'), {'a': 1, 'b': 2});
    });
  });

  group('reorderedPlan and undonePlan', () {
    test('keeps the route on and the shown order for Undo', () {
      final old = DayPlan(
          tripId: 't',
          day: _day,
          stopOrder: const ['a', 'b', 'c'],
          routed: true,
          startRef: 'current_location');
      final next = reorderedPlan(
          old: old,
          tripId: 't',
          day: _day,
          shown: const ['a', 'b', 'c'],
          next: const ['b', 'a', 'c']);
      expect(next.stopOrder, ['b', 'a', 'c']);
      expect(next.routed, isTrue);
      expect(next.previousOrder, ['a', 'b', 'c']);
      expect(next.previousRouted, isTrue);
      expect(next.startRef, 'current_location');
    });

    test(
        'the start is left alone (the first stop still to visit starts the '
        'day), and Undo brings the order back', () {
      final old = DayPlan(
          tripId: 't',
          day: _day,
          stopOrder: const ['a', 'b', 'c'],
          routed: true,
          startRef: 'a');
      final next = reorderedPlan(
          old: old,
          tripId: 't',
          day: _day,
          shown: const ['a', 'b', 'c'],
          next: const ['c', 'a', 'b']);
      expect(next.startRef, 'a');
      expect(routeNumbers(next.stopOrder, next.startRef)['c'], 0,
          reason: 'the stop dragged to the top gets the start flag');
      final undone = undonePlan(next)!;
      expect(undone.stopOrder, ['a', 'b', 'c']);
      expect(undone.routed, isTrue);
      expect(undone.previousOrder, ['c', 'a', 'b'],
          reason: 'Undo again redoes the move');
    });

    test('a day with no plan yet gets one, not routed', () {
      final next = reorderedPlan(
          tripId: 't',
          day: _day,
          shown: const ['a', 'b'],
          next: const ['b', 'a']);
      expect(next.stopOrder, ['b', 'a']);
      expect(next.routed, isFalse);
      expect(next.previousOrder, ['a', 'b']);
    });

    test('nothing to undo without a previous order', () {
      expect(
          undonePlan(DayPlan(tripId: 't', day: _day, stopOrder: const ['a'])),
          isNull);
    });
  });

  group('saveDayReorder and undoDayOrder', () {
    test('a drag saves the new order and Undo puts the old one back', () async {
      final repo = _guestRepo();
      await repo.save(DayPlan(
          tripId: 't',
          day: _day,
          stopOrder: const ['a', 'b', 'c'],
          routed: true,
          startRef: 'a'));

      final saved = await saveDayReorder(repo,
          tripId: 't',
          day: _day,
          shown: const ['a', 'b', 'c'],
          movedId: 'a',
          targetId: 'c',
          after: true,
          screen: 'test');
      expect(saved?.stopOrder, ['b', 'c', 'a']);
      final stored = await _guestRepo().get('t', _day);
      expect(stored?.stopOrder, ['b', 'c', 'a'], reason: 'kept on the phone');
      expect(stored?.routed, isTrue);
      expect(stored?.updatedAt, isNotNull);

      expect(await undoDayOrder(repo, tripId: 't', day: _day, source: 'test'),
          isTrue);
      final back = await repo.get('t', _day);
      expect(back?.stopOrder, ['a', 'b', 'c']);
    });

    test('a day the plan never listed: the order shown is what is saved',
        () async {
      final repo = _guestRepo();
      final saved = await saveDayReorder(repo,
          tripId: 't',
          day: _day,
          shown: const ['a', 'b', 'c'],
          movedId: 'c',
          targetId: 'a',
          after: false,
          screen: 'test');
      expect(saved?.stopOrder, ['c', 'a', 'b']);
      expect(saved?.routed, isFalse);
    });

    test('dropping a stop where it already is saves nothing', () async {
      final repo = _guestRepo();
      final saved = await saveDayReorder(repo,
          tripId: 't',
          day: _day,
          shown: const ['a', 'b', 'c'],
          movedId: 'a',
          targetId: 'b',
          after: false,
          screen: 'test');
      expect(saved, isNull);
      expect(await repo.get('t', _day), isNull);
      expect(await undoDayOrder(repo, tripId: 't', day: _day, source: 'test'),
          isFalse);
    });
  });
}
