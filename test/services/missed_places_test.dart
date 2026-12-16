import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/models/saved_location.dart';
import 'package:voyza/models/trip.dart';
import 'package:voyza/services/missed_places.dart';

// Flow A, boards A3/A6/A7: the one-tap move of a day's missed places.

SavedLocation row(
  String id, {
  required DateTime day,
  String trip = 't1',
  String name = 'Place',
  double lat = 35.0,
  double lng = 135.7,
  bool done = false,
  bool skipped = false,
  bool accommodation = false,
  DateTime? endDay,
}) =>
    SavedLocation(
      id: id,
      userId: 'u',
      fingerprint: 'f$id',
      name: name,
      lat: lat,
      lng: lng,
      createdAt: DateTime(2026, 4, 1),
      stayDuration: 1800,
      scheduledDate: day,
      scheduledEndDate: endDay,
      tripId: trip,
      isDone: done,
      isSkipped: skipped,
      isAccommodation: accommodation,
    );

Trip trip(DateTime start, DateTime end, {bool tbd = false}) => Trip(
      id: 't1',
      userId: 'u',
      name: 'Kyoto',
      startDate: start,
      endDate: end,
      datesTbd: tbd,
      createdAt: DateTime(2026, 3, 1),
      updatedAt: DateTime(2026, 3, 1),
    );

void main() {
  final d1 = DateTime(2026, 4, 14);
  final d2 = DateTime(2026, 4, 15);
  final d3 = DateTime(2026, 4, 16);

  group('missedToMove', () {
    test('open stops move; done, skipped and stays stay', () {
      final move = missedToMove([
        row('a', day: d1, name: 'Tofuku-ji', lat: 34.97),
        row('b', day: d1, name: 'Nijo Castle', lat: 35.01, done: true),
        row('c', day: d1, name: 'Gion', lat: 35.00, skipped: true),
        row('d', day: d1, name: 'Hotel', lat: 35.02, accommodation: true),
        row('e', day: d1, name: 'Ryokan', lat: 35.03, endDay: d2),
        row('f', day: d1, name: 'Sanjusangen-do', lat: 34.99),
      ], tripId: 't1', from: d1, to: d2);
      expect(move.map((l) => l.id), ['a', 'f']);
    });

    test('a place already planned on the target day stays put', () {
      final move = missedToMove([
        row('a', day: d1, name: 'Kinkaku-ji', lat: 35.04),
        row('b', day: d2, name: 'Kinkaku-ji', lat: 35.04),
        row('c', day: d1, name: 'Ryoan-ji', lat: 35.03),
      ], tripId: 't1', from: d1, to: d2);
      expect(move.map((l) => l.id), ['c']);
    });

    test('two copies of one place: only one moves', () {
      final move = missedToMove([
        row('a', day: d1, name: 'Fushimi Inari', lat: 34.97),
        row('b', day: d1, name: 'Fushimi Inari', lat: 34.97),
      ], tripId: 't1', from: d1, to: d2);
      expect(move.map((l) => l.id), ['a']);
    });

    test('other days and other trips are left alone', () {
      final move = missedToMove([
        row('a', day: d2, name: 'Today'),
        row('b', day: d1, name: 'Elsewhere', trip: 't2'),
      ], tripId: 't1', from: d1, to: d2);
      expect(move, isEmpty);
    });
  });

  group('missedForDay', () {
    final t = trip(d1, d3);
    final rows = [
      row('a', day: d1, name: 'Tofuku-ji', lat: 34.97),
      row('b', day: d2, name: 'Kiyomizu-dera', lat: 34.99),
    ];

    test('a passed day offers Move to today', () {
      final m = missedForDay(t, rows, d1, now: DateTime(2026, 4, 15, 9));
      expect(m, isNotNull);
      expect(m!.toTomorrow, isFalse);
      expect(m.to, d2);
      expect(m.rows.map((l) => l.id), ['a']);
    });

    test('today offers Move to tomorrow only in the evening', () {
      expect(missedForDay(t, rows, d2, now: DateTime(2026, 4, 15, 12)), isNull);
      final m = missedForDay(t, rows, d2, now: DateTime(2026, 4, 15, 19));
      expect(m!.toTomorrow, isTrue);
      expect(m.to, d3);
    });

    test('the last day points to the review instead', () {
      final last = [row('c', day: d3, name: 'Arashiyama')];
      expect(missedForDay(t, last, d3, now: DateTime(2026, 4, 16, 20)), isNull);
    });

    test('nothing before or after the trip, nor without dates', () {
      expect(missedForDay(t, rows, d1, now: DateTime(2026, 4, 20)), isNull);
      expect(
          missedForDay(trip(d1, d3, tbd: true), rows, d1,
              now: DateTime(2026, 4, 15, 9)),
          isNull);
    });
  });

  test('labels say where they went', () {
    final now = DateTime(2026, 4, 15, 9);
    expect(missedTargetLabel(d2, now), 'to today');
    expect(missedTargetLabel(d3, now), 'to tomorrow');
    expect(missedTargetLabel(DateTime(2026, 4, 18), now), 'to Sat 18 Apr');
  });
}
