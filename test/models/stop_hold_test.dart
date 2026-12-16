import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/models/day_plan.dart';
import 'package:voyza/models/stop_hold.dart';

final _day = DateTime(2027, 4, 16);

DayPlan _plan(Map<String, dynamic> holds) => DayPlan(
      tripId: 't1',
      day: _day,
      stopOrder: const ['a', 'b', 'c'],
      routed: true,
      holds: holds,
      previousOrder: const ['c', 'b', 'a'],
      previousRouted: true,
    );

void main() {
  test('a hold reads back as it was saved', () {
    for (final hold in const [
      StopHold.first(),
      StopHold.last(),
      StopHold.at(1170),
    ]) {
      expect(StopHold.fromJson(hold.toJson()), hold);
    }
    expect(const StopHold.at(1170).toJson(), {'kind': 'time', 'minute': 1170});
    expect(const StopHold.first().toJson(), {'kind': 'first'});
  });

  test('what this build does not understand is no hold', () {
    expect(StopHold.fromJson({'kind': 'lunch'}), isNull);
    expect(StopHold.fromJson({'kind': 'time'}), isNull);
    expect(StopHold.fromJson({'kind': 'time', 'minute': 1440}), isNull);
    expect(StopHold.fromJson('first'), isNull);
    expect(StopHold.fromJson(null), isNull);
  });

  test('labels follow the phone\'s clock', () {
    String clock(int m) => '${m ~/ 60}:${(m % 60).toString().padLeft(2, '0')}';
    expect(const StopHold.first().label(clock), 'First stop');
    expect(const StopHold.last().label(clock), 'Last stop');
    expect(const StopHold.at(1170).label(clock), 'At 19:30');
  });

  test('the day\'s holds, only for places still on the day', () {
    final plan = _plan({
      'a': {'kind': 'first'},
      'b': {'kind': 'time', 'minute': 600},
      'gone': {'kind': 'last'},
      'odd': {'kind': 'brunch'},
    });
    expect(holdsOf(plan), {
      'a': const StopHold.first(),
      'b': const StopHold.at(600),
      'gone': const StopHold.last(),
    });
    expect(holdsOf(plan, onDay: const ['a', 'b', 'c']), {
      'a': const StopHold.first(),
      'b': const StopHold.at(600),
    });
    expect(holdsOf(null), isEmpty);
  });

  group('holding a stop', () {
    test('one first stop a day: the mark moves', () {
      final next = withHold(
          _plan({
            'a': {'kind': 'first'}
          }),
          'b',
          const StopHold.first());
      expect(holdsOf(next), {'b': const StopHold.first()});
    });

    test('one last stop a day, and any number of set times', () {
      var plan = _plan({
        'a': {'kind': 'last'},
        'b': {'kind': 'time', 'minute': 600},
      });
      plan = withHold(plan, 'c', const StopHold.last());
      plan = withHold(plan, 'a', const StopHold.at(1170));
      expect(holdsOf(plan), {
        'a': const StopHold.at(1170),
        'b': const StopHold.at(600),
        'c': const StopHold.last(),
      });
    });

    test('a first stop and a last stop live side by side', () {
      var plan = _plan(const {});
      plan = withHold(plan, 'a', const StopHold.first());
      plan = withHold(plan, 'c', const StopHold.last());
      expect(holdsOf(plan),
          {'a': const StopHold.first(), 'c': const StopHold.last()});
    });

    test('letting go removes it, and the order stays', () {
      final next = withHold(
          _plan({
            'a': {'kind': 'first'},
            'b': {'kind': 'last'},
          }),
          'a',
          null);
      expect(holdsOf(next), {'b': const StopHold.last()});
      expect(next.stopOrder, ['a', 'b', 'c']);
      expect(next.routed, isTrue);
    });

    test(
        'an earlier reorder\'s Undo is dropped (it would undo the wrong '
        'change)', () {
      final next = withHold(_plan(const {}), 'a', const StopHold.first());
      expect(next.previousOrder, isNull);
      expect(next.previousRouted, isNull);
    });
  });

  group('heldOrderKept', () {
    const first = StopHold.first();
    const last = StopHold.last();
    test('a first stop may follow the start, a last stop must end', () {
      expect(heldOrderKept(['s', 'a', 'b', 'c'], {'a': first}), isTrue);
      expect(heldOrderKept(['a', 'b', 'c'], {'a': first}), isTrue);
      expect(heldOrderKept(['s', 'b', 'a', 'c'], {'a': first}), isFalse);
      expect(heldOrderKept(['s', 'a', 'b', 'c'], {'c': last}), isTrue);
      expect(heldOrderKept(['s', 'a', 'c', 'b'], {'c': last}), isFalse);
    });
    test('a set time is never kept by an order made without it', () {
      expect(heldOrderKept(['s', 'a', 'b'], {'b': const StopHold.at(840)}),
          isFalse);
    });
    test('holds of stops not in the order are ignored', () {
      expect(heldOrderKept(['s', 'a'], {'x': last}), isTrue);
      expect(heldOrderKept(['s', 'a'], const {}), isTrue);
    });
  });
}
