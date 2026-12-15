import 'package:flutter/material.dart';
import 'package:voyza/core/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/models/saved_location.dart';
import 'package:voyza/models/trip.dart';
import 'package:voyza/utils/passport.dart';
import 'package:voyza/widgets/passport_card.dart';

import '../helpers/fakes.dart';
import '../helpers/pump.dart';
import '../helpers/shots.dart';

final _now = DateTime(2026, 12, 15, 10);

SavedLocation _place(
  String id, {
  required String trip,
  double lat = 35.0,
  double lng = 135.7,
  DateTime? day,
  bool done = false,
  bool skipped = false,
}) =>
    SavedLocation.fromJson({
      'id': id,
      'user_id': 'u1',
      'name': id,
      'lat': lat,
      'lng': lng,
      'created_at': '2026-01-01T00:00:00.000Z',
      'fingerprint': 'fp$id',
      'trip_id': trip,
      if (day != null) 'scheduled_date': day.toIso8601String(),
      'is_done': done,
      'is_skipped': skipped,
    });

Trip _trip(String id, DateTime start,
    {int days = 3, String country = 'JP', List<String> extra = const []}) {
  final t = sampleTrip(id: id, start: start, days: days, countryCode: country);
  return extra.isEmpty
      ? t
      : Trip(
          id: t.id,
          userId: t.userId,
          name: t.name,
          startDate: t.startDate,
          endDate: t.endDate,
          countryCode: t.countryCode,
          extraCountryCodes: extra,
          createdAt: t.createdAt,
          updatedAt: t.updatedAt,
        );
}

Passport _build(List<Trip> trips, List<SavedLocation> places,
        {Duration saved = Duration.zero,
        bool route = false,
        bool buddy = false}) =>
    buildPassport(
      trips: trips,
      places: places,
      saved: saved,
      hasRoute: route,
      hasBuddy: buddy,
      now: _now,
    );

void main() {
  final ended = _trip('kyoto', DateTime(2026, 3, 2));
  final coming = _trip('lisbon', DateTime(2027, 4, 18), country: 'PT');

  test('visited: done anywhere, or planned on a day of an ended trip', () {
    final d = DateTime(2026, 3, 3);
    final p = _build([
      ended,
      coming
    ], [
      _place('a', trip: 'kyoto', day: d), // ended trip, on a day
      _place('b', trip: 'kyoto', day: d, skipped: true), // Not visited
      _place('c', trip: 'kyoto'), // never put on a day
      _place('d', trip: 'lisbon', day: DateTime(2027, 4, 18)), // still ahead
      _place('e', trip: 'lisbon', done: true), // ticked done
      _place('f', trip: 'elsewhere', done: true), // not one of the trips
    ]);
    expect(p.places, 2, reason: 'a and e');
    expect(p.countries, 2, reason: 'JP and PT');
    expect(p.finishedTrips, 1);
    expect(p.sinceYear, 2026);
  });

  test('cities: places within 25 km are one city', () {
    final d = DateTime(2026, 3, 3);
    final p = _build([
      ended
    ], [
      _place('kyoto1', trip: 'kyoto', day: d, lat: 35.0116, lng: 135.7681),
      _place('kyoto2', trip: 'kyoto', day: d, lat: 34.9671, lng: 135.7727),
      _place('osaka', trip: 'kyoto', day: d, lat: 34.6937, lng: 135.5023),
      _place('nara', trip: 'kyoto', day: d, lat: 34.6851, lng: 135.8048),
    ]);
    expect(p.places, 4);
    expect(p.cities, 3, reason: 'Kyoto (2 places), Osaka, Nara');
  });

  test("a trip's extra countries count once", () {
    final multi = _trip('balkans', DateTime(2026, 6, 1),
        country: 'HR', extra: ['SI', 'BA']);
    final p = _build([
      multi
    ], [
      _place('x', trip: 'balkans', done: true, lat: 45.8, lng: 16.0),
    ]);
    expect(p.countries, 3);
    expect(p.milestones[3].earned, isTrue, reason: '3 countries');
  });

  test('the six milestones, in order', () {
    final none = _build([coming], const []);
    expect([
      for (final m in none.milestones) m.label
    ], [
      'First route',
      'First buddy',
      '10 places',
      '3 countries',
      '50 places',
      '10 trips',
    ]);
    expect(none.earned, 0);

    final d = DateTime(2026, 3, 3);
    final ten = [
      for (var i = 0; i < 10; i++) _place('p$i', trip: 'kyoto', day: d)
    ];
    final p = _build([ended], ten, route: true, buddy: true);
    expect([for (final m in p.milestones) m.earned],
        [true, true, true, false, false, false]);
  });

  test('time saved reads as hours or minutes', () {
    expect(Passport.savedLabel(const Duration(minutes: 40)), '40 min');
    expect(Passport.savedLabel(const Duration(minutes: 130)), '2 h 10');
    expect(Passport.savedLabel(const Duration(hours: 3)), '3 h');
    expect(Passport.savedLabel(const Duration(hours: 14, minutes: 20)), '14 h');
    expect(
        const Passport(
          places: 1,
          cities: 9,
          countries: 3,
          saved: Duration.zero,
          finishedTrips: 0,
          sinceYear: null,
          hasRoute: false,
          hasBuddy: false,
        ).countriesAndCities,
        '3 countries and 9 cities');
  });

  group('the card', () {
    setUpAll(loadAppFonts);

    testWidgets('shows the numbers and the earned milestones', (tester) async {
      final boundary = GlobalKey();
      await pumpVoyza(
        tester,
        const Padding(
          padding: EdgeInsets.all(16),
          child: Align(
            alignment: Alignment.topCenter,
            child: PassportCard(
              isPro: true,
              passport: Passport(
                places: 128,
                cities: 9,
                countries: 3,
                saved: Duration(hours: 14),
                finishedTrips: 6,
                sinceYear: 2025,
                hasRoute: true,
                hasBuddy: true,
              ),
            ),
          ),
        ),
        theme: AppTheme.lightTheme,
        boundaryKey: boundary,
      );
      expect(find.text('PASSPORT · SINCE 2025'), findsOneWidget);
      expect(find.text('PRO'), findsOneWidget);
      expect(find.text('128'), findsOneWidget);
      expect(find.text('14 h'), findsOneWidget);
      expect(find.bySemanticsLabel('3 countries, earned'), findsOneWidget);
      expect(find.bySemanticsLabel('10 trips, not yet'), findsOneWidget);
      if (const bool.fromEnvironment('SHOTS')) {
        await exportShot(tester, boundary, 'build/shots/passport.png');
      }
    });
  });
}
