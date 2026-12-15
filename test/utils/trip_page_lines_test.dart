import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/utils/trip_page_lines.dart';
import 'package:voyza/utils/trip_progress.dart';

TripProgress _progress({
  int days = 0,
  int inOrder = 0,
  bool ended = false,
}) {
  final list = [for (var i = 0; i < days; i++) DateTime(2027, 4, 14 + i)];
  return TripProgress(
    places: days,
    toSort: 0,
    days: list,
    daysInOrder: list.take(inOrder).toList(),
    dayNumbers: const {},
    stopsOn: const {},
    ended: ended,
    underway: false,
    visited: 0,
    planned: 0,
  );
}

void main() {
  group('dayRowLine', () {
    test('a route says it is in order and when it ends', () {
      expect(
        dayRowLine(
          places: 4,
          done: 0,
          routed: true,
          routeLine: '1h 1m travel · ends 6:10 PM',
          isPast: false,
        ),
        '4 stops · in order · ends 6:10 PM',
      );
    });

    test('a route this phone has not drawn yet leaves the end out', () {
      expect(
        dayRowLine(places: 4, done: 0, routed: true, isPast: false),
        '4 stops · in order',
      );
    });

    test('places not in order yet', () {
      expect(
        dayRowLine(places: 5, done: 0, routed: false, isPast: false),
        '5 places · not in order yet',
      );
      // One place has nothing to order.
      expect(
        dayRowLine(places: 1, done: 0, routed: false, isPast: false),
        '1 place',
      );
    });

    test('empty days and done places', () {
      expect(dayRowLine(places: 0, done: 0, routed: false, isPast: false),
          'No places yet');
      expect(dayRowLine(places: 0, done: 0, routed: false, isPast: true),
          'Nothing was planned');
      expect(
        dayRowLine(places: 3, done: 1, routed: true, isPast: false),
        '3 stops · in order · 1 done',
      );
      expect(
        dayRowLine(places: 2, done: 2, routed: false, isPast: true),
        '2 places · all done',
      );
    });
  });

  group('dayPageLine', () {
    test('before Optimize it says whose order it is', () {
      expect(
        dayPageLine(
            places: 5, done: 0, routed: false, ownOrder: false, isPast: false),
        '5 places · in the order you added them',
      );
      expect(
        dayPageLine(
            places: 5, done: 0, routed: false, ownOrder: true, isPast: false),
        '5 places · in the order you set',
      );
    });

    test('a route gives its whole line', () {
      expect(
        dayPageLine(
          places: 5,
          done: 0,
          routed: true,
          routeLine: '1h 1m travel · ends 7:30 PM',
          ownOrder: true,
          isPast: false,
        ),
        '5 stops · 1h 1m travel · ends 7:30 PM',
      );
    });
  });

  test('days in order', () {
    expect(daysInOrderLabel(_progress(days: 4, inOrder: 2)),
        '2 OF 4 DAYS IN ORDER');
    expect(daysInOrderLabel(_progress(days: 1, inOrder: 1)),
        '1 OF 1 DAY IN ORDER');
    expect(daysInOrderLabel(_progress()), isNull);
    expect(daysInOrderLabel(_progress(days: 2, ended: true)), isNull);
  });

  test('day page title', () {
    expect(dayPageTitle(3, 'Tue 16 Apr'), 'DAY 3 · TUE 16 APR');
    expect(dayPageTitle(3, null), 'DAY 3');
  });
}
