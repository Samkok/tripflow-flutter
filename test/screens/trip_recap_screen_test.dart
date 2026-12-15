import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/core/theme.dart';
import 'package:voyza/models/day_plan.dart';
import 'package:voyza/models/saved_location.dart';
import 'package:voyza/models/trip.dart';
import 'package:voyza/providers/auth_provider.dart';
import 'package:voyza/providers/day_plan_provider.dart';
import 'package:voyza/providers/location_provider.dart';
import 'package:voyza/providers/passport_provider.dart';
import 'package:voyza/screens/trip_recap_screen.dart';
import 'package:voyza/utils/passport.dart';
import 'package:voyza/utils/trip_recap.dart';

import '../helpers/fakes.dart';
import '../helpers/pump.dart';
import '../helpers/shots.dart';

SavedLocation _place(String id, DateTime day,
        {bool done = false, bool skipped = false}) =>
    SavedLocation.fromJson({
      'id': id,
      'user_id': 'u1',
      'name': 'Place $id',
      'lat': 37.57,
      'lng': 126.98,
      'created_at': '2026-01-01T00:00:00.000Z',
      'fingerprint': 'fp$id',
      'trip_id': 't1',
      'scheduled_date': day.toIso8601String(),
      'is_done': done,
      'is_skipped': skipped,
    });

void main() {
  setUpAll(loadAppFonts);

  final now = DateTime(2026, 3, 7, 10);
  final trip = sampleTrip(
      id: 't1',
      name: 'Seoul',
      start: DateTime(2026, 3, 2),
      days: 4,
      countryCode: 'KR');
  final d1 = DateTime(2026, 3, 2);
  final d2 = DateTime(2026, 3, 3);
  final d3 = DateTime(2026, 3, 4);
  final places = [
    _place('a', d1),
    _place('b', d1),
    _place('c', d1),
    _place('d', d2, done: true),
    _place('e', d2, skipped: true),
    _place('f', d2),
    _place('g', d3),
  ];
  final plans = {
    dayPlanKey(d2): DayPlan(
        tripId: 't1', day: d2, stopOrder: const ['e', 'd', 'f'], routed: true),
  };

  test('the recap counts visited places and lines up each day in order', () {
    final r = recapOf(trip, places, plans, now);
    expect(r.visited, 6);
    expect(r.planned, 7);
    expect(r.dayCount, 4);
    expect([for (final d in r.days) d.number], [1, 2, 3]);
    // Day 2 in its saved order: e (skipped), d, f.
    expect(r.days[1].stops, [false, true, true]);
    expect(r.days[1].visited, 2);
  });

  test('names read like a sentence', () {
    expect(withNames([]), '');
    expect(withNames(['Mia']), 'with Mia');
    expect(withNames(['Mia', 'Ken']), 'with Mia and Ken');
    expect(withNames(['Mia', '', 'Ken', 'Ana']), 'with Mia, Ken and Ana');
  });

  testWidgets('the recap page: card, share, passport line', (tester) async {
    final boundary = GlobalKey();
    await pumpVoyza(
      tester,
      TripRecapScreen(trip: trip, now: now),
      theme: AppTheme.lightTheme,
      scaffold: false,
      boundaryKey: boundary,
      overrides: [
        currentUserIdProvider.overrideWithValue(null),
        savedLocationsProvider.overrideWith((ref) => Stream.value(places)),
        dayPlansProvider.overrideWith((ref, id) => Stream.value(plans)),
        passportProvider.overrideWithValue(const Passport(
          places: 21,
          cities: 9,
          countries: 3,
          saved: Duration(hours: 2, minutes: 10),
          finishedTrips: 3,
          sinceYear: 2025,
          hasRoute: true,
          hasBuddy: true,
        )),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.text('TRIP RECAP'), findsOneWidget);
    expect(find.text('DONE'), findsOneWidget);
    expect(find.text('2 – 5 March'), findsOneWidget);
    expect(find.text('6'), findsOneWidget); // places visited
    expect(find.text('4'), findsOneWidget); // days
    expect(find.byKey(const ValueKey('recap-day-2')), findsOneWidget);
    expect(find.text('2 of 3'), findsOneWidget);
    expect(find.text('SHARE RECAP'), findsOneWidget);
    // A guest's trip has no copy link and no way to make one.
    expect(find.byKey(const ValueKey('recap-copy-link')), findsNothing);
    expect(find.byKey(const ValueKey('recap-make-link')), findsNothing);
    expect(find.text('Your passport now has 3 countries and 9 cities.'),
        findsOneWidget);
    await exportShot(tester, boundary, 'build/shots/trip_recap.png');
  });

  testWidgets('a public trip offers its copy link', (tester) async {
    final public = Trip.fromJson({
      ...trip.toJson(),
      'is_public': true,
      'share_code': 'SEO4KR',
    });
    await pumpVoyza(
      tester,
      TripRecapScreen(trip: public, now: now),
      theme: AppTheme.lightTheme,
      scaffold: false,
      overrides: [
        currentUserIdProvider.overrideWithValue(null),
        savedLocationsProvider.overrideWith((ref) => Stream.value(places)),
        dayPlansProvider.overrideWith((ref, id) => Stream.value(plans)),
        passportProvider.overrideWithValue(Passport.empty),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('recap-copy-link')), findsOneWidget);
    expect(find.text('voyza.xtremon.com/c/SEO4KR'), findsOneWidget);
  });
}
