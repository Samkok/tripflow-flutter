import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/core/lines.dart';
import 'package:voyza/core/theme.dart';
import 'package:voyza/models/saved_location.dart';
import 'package:voyza/models/trip.dart';
import 'package:voyza/providers/auth_provider.dart';
import 'package:voyza/providers/local_active_trip_provider.dart';
import 'package:voyza/providers/location_provider.dart';
import 'package:voyza/providers/onboarding_checklist_provider.dart';
import 'package:voyza/providers/subscription_provider.dart';
import 'package:voyza/providers/trip_collaborator_provider.dart';
import 'package:voyza/providers/user_trip_provider.dart';
import 'package:voyza/screens/trip_screen.dart';

import '../helpers/fakes.dart';
import '../helpers/pump.dart';
import '../helpers/shots.dart';

// The Trips tab as on board App-01: the next trip leads as the big card,
// the others are rows, places without a trip come last.

final _now = DateTime.now();
DateTime _day(int offset) => DateTime(_now.year, _now.month, _now.day + offset);

Trip _trip(String id, String name, DateTime? start,
        {int days = 4, bool tbd = false}) =>
    Trip(
      id: id,
      userId: id == 'porto' ? 'u2' : 'u1',
      name: name,
      startDate: tbd ? DateTime(2100, 1, 1) : start,
      endDate: tbd
          ? DateTime(2100, 1, days)
          : DateTime(start!.year, start.month, start.day + days - 1),
      datesTbd: tbd,
      createdAt: _day(-60),
      updatedAt: _day(-1),
    );

final _kyoto = _trip('kyoto', 'Kyoto', _day(12));
final _lisbon = _trip('lisbon', 'Lisbon', null, tbd: true);
final _seoul = _trip('seoul', 'Seoul', _day(-30));
final _porto = _trip('porto', 'Porto', _day(40), days: 3);

SavedLocation _place(String id, String trip, DateTime day,
        {bool done = false, bool skipped = false}) =>
    SavedLocation.fromJson({
      'id': id,
      'user_id': 'u1',
      'name': 'Place $id',
      'lat': 37.5,
      'lng': 127.0,
      'created_at': DateTime.utc(2026, 1, 1).toIso8601String(),
      'fingerprint': 'fp$id',
      'trip_id': trip,
      'scheduled_date': day.toIso8601String(),
      'is_done': done,
      'is_skipped': skipped,
    });

Future<void> _pump(WidgetTester tester,
    {ThemeData? theme,
    GlobalKey? boundaryKey,
    List<Trip>? trips,
    List<SavedLocation>? places}) async {
  await tester.runAsync(loadAppFonts);
  await useMockPrefs();
  await pumpVoyza(
    tester,
    const TripScreen(),
    scaffold: false,
    theme: theme,
    boundaryKey: boundaryKey,
    overrides: [
      userTripsProvider
          .overrideWith((ref) async => trips ?? [_kyoto, _lisbon, _seoul]),
      sharedTripsProvider.overrideWith((ref) async => [
            {'trips': _porto.toJson(), 'permission': 'write'},
          ]),
      savedLocationsProvider.overrideWith((ref) => Stream.value(places ??
          [
            _place('s1', 'seoul', _day(-30), done: true),
            // On a finished trip a place counts as visited unless it
            // was marked skipped ("Not visited").
            _place('s2', 'seoul', _day(-29), skipped: true),
          ])),
      ownLoosePlaceCountProvider.overrideWithValue(5),
      currentUserIdProvider.overrideWithValue('u1'),
      localActiveTripIdProvider
          .overrideWith((ref) => FakeLocalActiveTripNotifier()),
      subscriptionProvider.overrideWith((ref) => FakeSubscriptionNotifier()),
      checklistProvider.overrideWith((ref) => FakeChecklistNotifier(
          const ChecklistState(
              loaded: true,
              done: {...ChecklistStep.values},
              celebrated: true))),
    ],
  );
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

/// Lets the page's own timers run out before the test ends.
Future<void> _settleTimers(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(minutes: 1));
}

double _top(WidgetTester tester, String id) =>
    tester.getTopLeft(find.byKey(Key('trip-row-$id'))).dy;

void main() {
  testWidgets('the next trip leads; the others are rows in order',
      (tester) async {
    await _pump(tester);

    final lead = find.byKey(const Key('lead-trip-card'));
    expect(find.descendant(of: lead, matching: find.text('KYOTO')),
        findsOneWidget);
    expect(find.text('IN 12 DAYS'), findsOneWidget);
    expect(find.text('NEXT TRIP'), findsOneWidget);
    // Colour B: NEXT TRIP rides a blue band at the top of the card.
    final band =
        tester.widget<Container>(find.byKey(const Key('lead-trip-band')));
    expect(band.color, LinesPalette.light.action);

    expect(find.text('OTHER TRIPS'), findsOneWidget);
    // Coming (shared Porto), then without dates, then finished.
    expect(_top(tester, 'porto'), lessThan(_top(tester, 'lisbon')));
    expect(_top(tester, 'lisbon'), lessThan(_top(tester, 'seoul')));
    expect(find.text('SHARED · CAN EDIT'), findsOneWidget);
    expect(find.text('No dates yet · No places yet'), findsOneWidget);
    expect(find.text('Finished · 1 of 2 visited'), findsOneWidget);
    expect(find.byKey(const Key('trip-recap-seoul')), findsOneWidget);
    expect(find.byKey(const Key('trip-row-kyoto')), findsNothing);

    await tester.scrollUntilVisible(
        find.byKey(const Key('saved-places-row')), 200);
    expect(find.text('5 places without a trip'), findsOneWidget);

    // No floating Add trip button any more: NEW TRIP sits in the header.
    expect(find.text('Add trip'), findsNothing);
    await _settleTimers(tester);
  });

  testWidgets('a long press picks trips to delete or leave, shared ones too',
      (tester) async {
    await _pump(tester);
    // Flow A: no ⋯ on the card; the trip's settings live on its page.
    expect(find.byKey(const Key('trip-actions-kyoto')), findsNothing);

    await tester.longPress(find.byKey(const Key('trip-row-porto')));
    await tester.pumpAndSettle();
    expect(find.text('1 SELECTED'), findsOneWidget);
    expect(find.text('LEAVE 1 TRIP'), findsOneWidget);
    // Every trip is a row with a box now, the next one too.
    expect(find.byKey(const Key('lead-trip-card')), findsNothing);
    expect(find.byKey(const Key('trip-row-kyoto')), findsOneWidget);

    await tester.tap(find.byKey(const Key('trip-row-lisbon')));
    await tester.pumpAndSettle();
    expect(find.text('2 SELECTED'), findsOneWidget);
    expect(find.text('DELETE 1 · LEAVE 1'), findsOneWidget);

    // One sheet for both; Cancel keeps everything.
    await tester.tap(find.byKey(const Key('trips-delete-selected')));
    await tester.pumpAndSettle();
    expect(find.text('DELETE 1 · LEAVE 1?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('trips-delete-cancel')));
    await tester.pumpAndSettle();
    expect(find.text('2 SELECTED'), findsOneWidget);
    await _settleTimers(tester);
  });

  testWidgets('a long press on the next-trip card picks it', (tester) async {
    await _pump(tester);
    await tester.longPress(find.byKey(const Key('lead-trip-card')));
    await tester.pumpAndSettle();
    expect(find.text('1 SELECTED'), findsOneWidget);
    expect(find.text('DELETE 1 TRIP'), findsOneWidget);
    await _settleTimers(tester);
  });

  testWidgets('three days before, the card offers a note each morning',
      (tester) async {
    final soon = _trip('nara', 'Nara', _day(2), days: 2);
    await _pump(tester, trips: [soon], places: [_place('n1', 'nara', _day(2))]);
    expect(find.byKey(const Key('lead-trip-morning-note')), findsOneWidget);
    expect(find.text('A NOTE EACH MORNING?'), findsOneWidget);

    await tester.tap(find.byKey(const Key('lead-trip-morning-note-close')));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byKey(const Key('lead-trip-morning-note')), findsNothing);
    await _settleTimers(tester);
  });

  testWidgets('no morning note for a trip still weeks away', (tester) async {
    await _pump(tester);
    expect(find.byKey(const Key('lead-trip-morning-note')), findsNothing);
    await _settleTimers(tester);
  });

  testWidgets('NEW TRIP opens the new-trip form at once, copy under it',
      (tester) async {
    await _pump(tester);
    await tester.tap(find.byKey(const Key('trips-new-trip')));
    await tester.pumpAndSettle();
    expect(find.text('Plan a new trip'), findsNothing,
        reason: 'no menu in front of the form');
    expect(find.byKey(const Key('create-trip-copy')), findsOneWidget);
    await _settleTimers(tester);
  });

  testWidgets('search: the filters narrow the list; DONE brings it back',
      (tester) async {
    await _pump(tester);
    await tester.tap(find.byKey(const Key('trips-search')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lead-trip-card')), findsNothing);
    expect(find.byKey(const Key('trip-row-kyoto')), findsOneWidget);

    await tester.tap(find.byKey(const Key('trips-filter-gone')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('trip-row-seoul')), findsOneWidget);
    expect(find.byKey(const Key('trip-row-kyoto')), findsNothing);

    await tester.tap(find.byKey(const Key('trips-filter-all')));
    await tester.enterText(find.byKey(const Key('trips-search-field')), 'lis');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('trip-row-lisbon')), findsOneWidget);
    expect(find.byKey(const Key('trip-row-seoul')), findsNothing);

    await tester.tap(find.byKey(const Key('trips-search-done')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lead-trip-card')), findsOneWidget);
    await _settleTimers(tester);
  });

  // Eye-check: VOYZA_TRIPS_SHOTS_OUT=<dir> flutter test <this file>
  testWidgets('shots', (tester) async {
    final out = Platform.environment['VOYZA_TRIPS_SHOTS_OUT'];
    if (out == null) return;
    for (final (name, theme) in [
      ('light', AppTheme.lightTheme),
      ('dark', AppTheme.darkTheme),
    ]) {
      final key = GlobalKey();
      await _pump(tester, theme: theme, boundaryKey: key);
      await exportShot(tester, key, '$out/trips-$name.png');
      await tester.longPress(find.byKey(const Key('trip-row-porto')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('trip-row-lisbon')));
      await tester.pumpAndSettle();
      await exportShot(tester, key, '$out/trips-select-$name.png');
      await _settleTimers(tester);

      final soonKey = GlobalKey();
      await _pump(tester,
          theme: theme,
          boundaryKey: soonKey,
          trips: [_trip('nara', 'Nara', _day(2), days: 2)],
          places: [_place('n1', 'nara', _day(2))]);
      await exportShot(tester, soonKey, '$out/trips-note-$name.png');
      await _settleTimers(tester);
    }
  });
}
