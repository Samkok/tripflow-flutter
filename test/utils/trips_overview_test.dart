import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/models/trip.dart';
import 'package:voyza/utils/trip_progress.dart';
import 'package:voyza/utils/trips_overview.dart';

import '../helpers/fakes.dart';

TripProgress _progress({
  int places = 0,
  int toSort = 0,
  bool ended = false,
  int visited = 0,
  int planned = 0,
}) =>
    TripProgress(
      places: places,
      toSort: toSort,
      days: const [],
      daysInOrder: const [],
      dayNumbers: const {},
      stopsOn: const {},
      ended: ended,
      underway: false,
      visited: visited,
      planned: planned,
    );

Trip _undated(String id, {DateTime? updated}) => Trip(
      id: id,
      userId: 'u1',
      name: 'Lisbon',
      startDate: DateTime(2100, 1, 1),
      endDate: DateTime(2100, 1, 3),
      datesTbd: true,
      createdAt: DateTime(2026, 12, 1),
      updatedAt: updated ?? DateTime(2026, 12, 1),
    );

void main() {
  final today = DateTime(2026, 12, 16, 9, 30);

  group('tripPhaseOf', () {
    test('reads the dates against today', () {
      expect(tripPhaseOf(sampleTrip(start: DateTime(2026, 12, 28)), today),
          TripPhase.upcoming);
      expect(
          tripPhaseOf(
              sampleTrip(start: DateTime(2026, 12, 15), days: 3), today),
          TripPhase.underway);
      expect(
          tripPhaseOf(
              sampleTrip(start: DateTime(2026, 12, 16), days: 1), today),
          TripPhase.underway);
      expect(
          tripPhaseOf(sampleTrip(start: DateTime(2026, 12, 1), days: 3), today),
          TripPhase.ended);
      expect(tripPhaseOf(_undated('u'), today), TripPhase.undated);
    });
  });

  group('orderTrips and leadTripOf', () {
    test('under way, then soonest coming, then undated, then finished', () {
      final seoul = TripEntry(
          sampleTrip(id: 'seoul', start: DateTime(2026, 12, 1), days: 3));
      final kyoto =
          TripEntry(sampleTrip(id: 'kyoto', start: DateTime(2027, 4, 14)));
      final rome =
          TripEntry(sampleTrip(id: 'rome', start: DateTime(2027, 1, 2)));
      final lisbon = TripEntry(_undated('lisbon'));
      final ordered = orderTrips([seoul, kyoto, lisbon, rome], today);
      expect(
          ordered.map((e) => e.trip.id), ['rome', 'kyoto', 'lisbon', 'seoul']);
      expect(leadTripOf(ordered, today)!.trip.id, 'rome');

      final now = TripEntry(
          sampleTrip(id: 'now', start: DateTime(2026, 12, 15), days: 4));
      expect(leadTripOf(orderTrips([rome, now], today), today)!.trip.id, 'now');
    });

    test('a finished trip never leads', () {
      final seoul = TripEntry(
          sampleTrip(id: 'seoul', start: DateTime(2026, 12, 1), days: 3));
      expect(leadTripOf(orderTrips([seoul], today), today), isNull);
      expect(leadTripOf(const [], today), isNull);
    });

    test('undated trips: the last changed first', () {
      final a = TripEntry(_undated('a', updated: DateTime(2026, 12, 2)));
      final b = TripEntry(_undated('b', updated: DateTime(2026, 12, 9)));
      expect(orderTrips([a, b], today).map((e) => e.trip.id), ['b', 'a']);
    });
  });

  group('countdownLabel', () {
    test('days to go, tomorrow, day of the trip', () {
      expect(countdownLabel(sampleTrip(start: DateTime(2026, 12, 28)), today),
          'IN 12 DAYS');
      expect(countdownLabel(sampleTrip(start: DateTime(2026, 12, 17)), today),
          'TOMORROW');
      expect(
          countdownLabel(
              sampleTrip(start: DateTime(2026, 12, 15), days: 4), today),
          'DAY 2 OF 4');
      expect(
          countdownLabel(
              sampleTrip(start: DateTime(2026, 12, 16), days: 1), today),
          'TODAY');
      expect(countdownLabel(_undated('u'), today), isNull);
      expect(countdownLabel(sampleTrip(start: DateTime(2026, 12, 1)), today),
          isNull);
    });
  });

  group('tripDatesLabel', () {
    test('day first, the year only when it is not this one', () {
      expect(
          tripDatesLabel(
              sampleTrip(start: DateTime(2026, 12, 18), days: 3), today),
          '18–20 December');
      expect(
          tripDatesLabel(
              sampleTrip(start: DateTime(2026, 4, 28), days: 6), today),
          '28 Apr – 3 May');
      expect(
          tripDatesLabel(
              sampleTrip(start: DateTime(2027, 4, 14), days: 4), today),
          '14–17 April 2027');
      expect(
          tripDatesLabel(
              sampleTrip(start: DateTime(2026, 12, 30), days: 4), today),
          '30 Dec 2026 – 2 Jan 2027');
      expect(
          tripDatesLabel(
              sampleTrip(start: DateTime(2026, 12, 18), days: 1), today),
          '18 December');
      expect(tripDatesLabel(_undated('u'), today), 'No dates yet');
    });
  });

  group('lines', () {
    test('placesPart says what is left to sort', () {
      expect(placesPart(_progress()), 'No places yet');
      expect(placesPart(_progress(places: 1)), '1 place');
      expect(placesPart(_progress(places: 14)), '14 places');
      expect(placesPart(_progress(places: 6, toSort: 6)), '6 places to sort');
      expect(
          placesPart(_progress(places: 9, toSort: 2)), '9 places · 2 to sort');
    });

    test('row lines as on the board', () {
      expect(tripRowLine(_undated('l'), _progress(places: 6, toSort: 6), today),
          'No dates yet · 6 places to sort');
      expect(
          tripRowLine(
              sampleTrip(start: DateTime(2026, 11, 2), days: 4),
              _progress(places: 24, ended: true, visited: 21, planned: 24),
              today),
          'Finished · 21 of 24 visited');
      expect(
          tripRowLine(sampleTrip(start: DateTime(2026, 11, 2), days: 4),
              _progress(), today),
          'Finished');
      expect(
          tripRowLine(sampleTrip(start: DateTime(2026, 12, 15), days: 4),
              _progress(places: 14), today),
          'On now · 14 places');
      expect(
          leadFactsLine(sampleTrip(start: DateTime(2027, 4, 14), days: 4),
              _progress(places: 14), today),
          '14–17 April 2027 · 14 places');
    });
  });
}
