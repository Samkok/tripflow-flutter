import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/models/trip.dart';
import 'package:voyza/utils/open_trip_on_map.dart';

Trip trip({DateTime? start, DateTime? end}) => Trip(
      id: 'trip1',
      userId: 'u1',
      name: 'Tokyo',
      startDate: start,
      endDate: end,
      createdAt: DateTime(2026, 9, 1),
      updatedAt: DateTime(2026, 9, 1),
    );

void main() {
  final start = DateTime(2026, 10, 5, 14, 30);
  final end = DateTime(2026, 10, 12, 9);

  test('a trip underway opens on today', () {
    final now = DateTime(2026, 10, 8, 18, 45);
    expect(
      mapLandingDayFor(trip(start: start, end: end), now: now),
      DateTime(2026, 10, 8),
    );
  });

  test('the first and last day of the trip count as underway', () {
    expect(
      mapLandingDayFor(trip(start: start, end: end),
          now: DateTime(2026, 10, 5, 0, 1)),
      DateTime(2026, 10, 5),
    );
    expect(
      mapLandingDayFor(trip(start: start, end: end),
          now: DateTime(2026, 10, 12, 23, 59)),
      DateTime(2026, 10, 12),
    );
  });

  test('a trip that has not started opens on day one', () {
    expect(
      mapLandingDayFor(trip(start: start, end: end),
          now: DateTime(2026, 9, 28)),
      DateTime(2026, 10, 5),
    );
  });

  test('a trip that has ended opens on day one', () {
    expect(
      mapLandingDayFor(trip(start: start, end: end),
          now: DateTime(2026, 10, 13)),
      DateTime(2026, 10, 5),
    );
  });

  test('without an end date the trip opens on day one', () {
    expect(
      mapLandingDayFor(trip(start: start), now: DateTime(2026, 10, 8)),
      DateTime(2026, 10, 5),
    );
  });

  test('without a start date the map keeps its day', () {
    expect(mapLandingDayFor(trip(), now: DateTime(2026, 10, 8)), isNull);
  });

  test('a trip not underway opens on its first day with places', () {
    expect(
      mapLandingDayFor(trip(start: start, end: end),
          now: DateTime(2026, 9, 1),
          placeDays: {DateTime(2026, 10, 8), DateTime(2026, 10, 7)}),
      DateTime(2026, 10, 7),
      reason: 'never an empty day when another has places',
    );
  });

  test('places outside the trip days do not count', () {
    expect(
      mapLandingDayFor(trip(start: start, end: end),
          now: DateTime(2026, 9, 1), placeDays: {DateTime(2026, 9, 1)}),
      DateTime(2026, 10, 5),
    );
  });

  test('a trip underway opens on today even when today is empty', () {
    expect(
      mapLandingDayFor(trip(start: start, end: end),
          now: DateTime(2026, 10, 6, 15), placeDays: {DateTime(2026, 10, 8)}),
      DateTime(2026, 10, 6),
    );
  });

  group('cold start', () {
    final now = DateTime(2026, 9, 28, 9);
    final today = DateTime(2026, 9, 28);

    test('a trip not underway moves the map off today to its own day', () {
      expect(
        mapStartDayFor(trip(start: start, end: end),
            selected: today, now: now, placeDays: {DateTime(2026, 10, 7)}),
        DateTime(2026, 10, 7),
      );
    });

    test('a day already picked is kept', () {
      expect(
        mapStartDayFor(trip(start: start, end: end),
            selected: DateTime(2026, 10, 6), now: now),
        isNull,
      );
    });

    test('a trip underway stays on today', () {
      expect(
        mapStartDayFor(trip(start: start, end: end),
            selected: DateTime(2026, 10, 8), now: DateTime(2026, 10, 8, 7)),
        isNull,
      );
    });

    test('an undated trip (day anchor) opens on its first day', () {
      final anchor = DateTime(2100, 1, 1);
      expect(
        mapStartDayFor(trip(start: anchor, end: DateTime(2100, 1, 3)),
            selected: today, now: now),
        anchor,
      );
    });
  });
}
