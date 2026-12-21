import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/core/lines.dart';
import 'package:voyza/core/theme.dart';
import 'package:voyza/models/day_plan.dart';
import 'package:voyza/models/saved_location.dart';
import 'package:voyza/models/trip.dart';
import 'package:voyza/providers/auth_provider.dart';
import 'package:voyza/providers/day_plan_provider.dart';
import 'package:voyza/providers/location_provider.dart';
import 'package:voyza/providers/onboarding_checklist_provider.dart';
import 'package:voyza/providers/pin_clock_provider.dart';
import 'package:voyza/providers/trip_collaborator_provider.dart';
import 'package:voyza/repositories/day_route_summary_store.dart';
import 'package:voyza/repositories/location_repository.dart';
import 'package:voyza/screens/trip_details_screen.dart';

import '../helpers/fakes.dart';
import '../helpers/pump.dart';
import '../helpers/shots.dart';

// The trip page as on board App-03 (one short row per day) and a day's own
// page as on App-06 (its stops on the day's line, Optimize under them).

final _now = DateTime.now();
DateTime _day(int offset) => DateTime(_now.year, _now.month, _now.day + offset);

final _kyoto = Trip(
  id: 'kyoto',
  userId: 'u1',
  name: 'Kyoto',
  startDate: _day(3),
  endDate: _day(6),
  createdAt: _day(-20),
  updatedAt: _day(-1),
);

SavedLocation _place(String id, String name, DateTime? day) =>
    SavedLocation.fromJson({
      'id': id,
      'user_id': 'u1',
      'name': name,
      'lat': 35.0,
      'lng': 135.7,
      'created_at': DateTime.utc(2026, 1, 1).toIso8601String(),
      'fingerprint': 'fp$id',
      'trip_id': 'kyoto',
      'scheduled_date': day?.toIso8601String(),
    });

final _places = [
  // Day 1: a route.
  _place('k1', 'Kiyomizu-dera', _day(3)),
  _place('k2', 'Yasaka Pagoda', _day(3)),
  _place('k3', 'Kodai-ji', _day(3)),
  // Day 2: not in order yet.
  _place('k4', 'Fushimi Inari', _day(4)),
  _place('k5', 'Nishiki Market', _day(4)),
  // Day 3: nothing. Day 4: one place.
  _place('k6', 'Arashiyama', _day(6)),
  // To sort.
  _place('k7', 'Ginkaku-ji', null),
  _place('k8', 'Philosopher\'s Path', null),
];

class _Repo extends Fake implements LocationRepository {
  _Repo([List<SavedLocation>? places]) : places = places ?? _places;
  final List<SavedLocation> places;
  final batches = <Map<String, Map<String, dynamic>>>[];

  @override
  Stream<List<SavedLocation>> watchLocations() => Stream.value(places);
  @override
  Future<bool> fetchRemoteLocations() async => true;
  @override
  Future<void> updateLocationsBatch(
      Map<String, Map<String, dynamic>> updatesById) async {
    batches.add(updatesById);
  }
}

Future<void> _pump(
  WidgetTester tester, {
  DateTime? day,
  ThemeData? theme,
  GlobalKey? boundaryKey,
  Trip? trip,
  _Repo? repo,
  DateTime? clock,
}) async {
  await tester.runAsync(loadAppFonts);
  await useMockPrefs();
  await pumpVoyza(
    tester,
    TripDetailsScreen(trip: trip ?? _kyoto, day: day),
    scaffold: false,
    theme: theme,
    boundaryKey: boundaryKey,
    overrides: [
      locationRepositoryProvider.overrideWithValue(repo ?? _Repo()),
      if (clock != null) pinClockProvider.overrideWith((ref) => clock),
      currentUserIdProvider.overrideWithValue('u1'),
      hasWriteAccessProvider.overrideWith((ref, id) async => true),
      isTripOwnerProvider.overrideWith((ref, id) async => true),
      userTripPermissionProvider.overrideWith((ref, id) async => 'owner'),
      tripCollaboratorsProvider.overrideWith((ref, id) async => const []),
      pendingInvitesProvider.overrideWith((ref, id) async => const []),
      dayPlansProvider.overrideWith((ref, id) => Stream.value({
            dayPlanKey(_day(3)): DayPlan(
              tripId: 'kyoto',
              day: _day(3),
              stopOrder: const ['k1', 'k2', 'k3'],
              routed: true,
            ),
          })),
      dayRouteSummariesProvider
          .overrideWith((ref, id) => Stream.value(const {})),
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

void main() {
  testWidgets('the trip page: one short row per day', (tester) async {
    await _pump(tester);

    expect(find.text('KYOTO'), findsOneWidget);
    expect(find.byKey(const Key('trip-page-in-order')), findsOneWidget);
    // Day 1 is a route and Day 4 has one place (nothing to order); Day 2
    // is not in order yet.
    expect(find.text('2 OF 3 DAYS IN ORDER'), findsOneWidget);
    // Places wait, so Sort into days sits on the band (flow A).
    expect(find.text('2 waiting ›'), findsOneWidget);
    expect(find.byKey(const Key('to-sort-sort')), findsOneWidget);

    expect(find.text('3 stops · in order'), findsOneWidget);
    expect(find.text('2 places · not in order yet'), findsOneWidget);
    expect(find.byKey(const Key('day-row-optimize-2')), findsOneWidget);
    expect(find.text('No places yet'), findsOneWidget);
    expect(find.byKey(const Key('day-row-add-3')), findsOneWidget);
    expect(find.text('1 place'), findsOneWidget);
    // Colour B: the day still to put in order carries a band in its
    // colour; the others don't.
    expect(find.byKey(const Key('day-row-band-2')), findsOneWidget);
    expect(find.byKey(const Key('day-row-band-1')), findsNothing);

    await tester.scrollUntilVisible(
        find.byKey(const Key('all-days-on-map')), 200);
    expect(find.text('ALL DAYS ON THE MAP'), findsOneWidget);
    // No stop cards on the trip page itself.
    expect(find.text('KIYOMIZU-DERA'), findsNothing);
    await _settleTimers(tester);
  });

  testWidgets('a day row opens the day page', (tester) async {
    await _pump(tester);
    await tester.tap(find.byKey(const Key('day-row-2')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byKey(const Key('day-page-title')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('day-page-title'))).data,
        startsWith('DAY 2 · '));
    expect(find.text('2 places · in the order you added them'), findsOneWidget);
    expect(find.byKey(const Key('no-route-note')), findsOneWidget);
    expect(find.byKey(const Key('day-page-add-place')), findsOneWidget);
    expect(find.byKey(const Key('day-page-map')), findsOneWidget);
    // Colour B: the top of the day's page on the day's tint.
    final bandFinder = find.byKey(const Key('day-page-band'));
    expect(tester.widget<ColoredBox>(bandFinder).color,
        LinesPalette.of(tester.element(bandFinder)).dayTint(1));
    await _settleTimers(tester);
  });

  testWidgets('a routed day has no "no route yet" note', (tester) async {
    await _pump(tester, day: _day(3));
    expect(find.text('3 stops'), findsOneWidget);
    expect(find.byKey(const Key('no-route-note')), findsNothing);
    await _settleTimers(tester);
  });

  testWidgets("the trip's buttons sit where they're needed", (tester) async {
    await _pump(tester);
    // No menu: Find a place is in the top bar.
    expect(find.byKey(const Key('trip-menu')), findsNothing);

    // The end of the list: add a day, then the rare actions, quiet.
    await tester.scrollUntilVisible(find.byKey(const Key('trip-delete')), 200);
    expect(find.byKey(const Key('add-day-row')), findsOneWidget);
    expect(find.textContaining('ADD DAY 5 · '), findsOneWidget);
    expect(find.byKey(const Key('trip-duplicate')), findsOneWidget);
    expect(find.byKey(const Key('trip-leave')), findsNothing);
    // Places still wait in To sort, so "sort again" isn't offered twice.
    expect(find.byKey(const Key('trip-sort-again')), findsNothing);
    // Day 4 has a place, so no Remove day.
    expect(find.byKey(const Key('remove-last-day')), findsNothing);

    // The dates under the name open "The trip".
    await tester.scrollUntilVisible(
        find.byKey(const Key('trip-page-dates')), -200);
    // scrollUntilVisible stops once any of it shows; on some dates that
    // left the row 10 px above the screen and the tap missed.
    await tester.ensureVisible(find.byKey(const Key('trip-page-dates')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('trip-page-dates')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('NAME AND COUNTRY'), findsOneWidget);
    expect(find.byKey(const Key('the-trip-dates-change')), findsOneWidget);
    expect(find.byKey(const Key('the-trip-no-dates')), findsOneWidget);
    expect(find.byKey(const Key('the-trip-times-change')), findsOneWidget);
    expect(
        find.byKey(const Key('the-trip-morning-note-switch')), findsOneWidget);
    expect(find.byKey(const Key('the-trip-missed-switch')), findsOneWidget);
    await tester.tap(find.byKey(const Key('lines-sheet-close')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    // Find a place: the matches with their cards, under their day.
    await tester.scrollUntilVisible(find.byKey(const Key('trip-search')), -200);
    await tester.tap(find.byKey(const Key('trip-search')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.enterText(
        find.byKey(const Key('trip-search-field')), 'nishiki');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('NISHIKI MARKET'), findsOneWidget);
    expect(find.text('FUSHIMI INARI'), findsNothing);

    await tester.tap(find.byKey(const Key('trip-search-done')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('KYOTO'), findsOneWidget);
    await _settleTimers(tester);
  });

  testWidgets('a passed day offers its missed places, one tap to today',
      (tester) async {
    final running = Trip(
      id: 'kyoto',
      userId: 'u1',
      name: 'Kyoto',
      startDate: _day(-1),
      endDate: _day(2),
      createdAt: _day(-20),
      updatedAt: _day(-1),
    );
    final repo = _Repo([
      _place('m1', 'Tofuku-ji', _day(-1)),
      _place('m2', 'Kinkaku-ji', _day(0)),
    ]);
    await _pump(tester,
        trip: running,
        repo: repo,
        clock: DateTime(_now.year, _now.month, _now.day, 10));

    expect(find.byKey(const Key('missed-day-1')), findsOneWidget);
    expect(find.text('1 NOT VISITED'), findsOneWidget);
    final out = Platform.environment['VOYZA_TRIP_PAGE_SHOTS_OUT'];
    if (out != null) {
      final key = GlobalKey();
      await _pump(tester,
          trip: running,
          repo: repo,
          boundaryKey: key,
          theme: AppTheme.lightTheme,
          clock: DateTime(_now.year, _now.month, _now.day, 10));
      await exportShot(tester, key, '$out/trip-missed-light.png');
    }
    // Today in the morning: nothing to move yet.
    expect(find.byKey(const Key('missed-day-2')), findsNothing);

    await tester.tap(find.descendant(
        of: find.byKey(const Key('missed-day-1')),
        matching: find.byKey(const Key('missed-day-move'))));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(repo.batches.single.keys, ['m1']);
    expect(repo.batches.single['m1']!['scheduled_date'], _day(0));
    expect(find.text('Moved 1 to today'), findsOneWidget);
    // Asked right then: do this each morning by itself?
    expect(find.byKey(const Key('auto-roll-offer')), findsOneWidget);
    await tester.tap(find.byKey(const Key('auto-roll-offer-close')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('auto-roll-offer')), findsNothing);
    await _settleTimers(tester);
  });

  // Headless look at both pages, light and dark:
  // VOYZA_TRIP_PAGE_SHOTS_OUT=/some/dir flutter test <this file>
  final out = Platform.environment['VOYZA_TRIP_PAGE_SHOTS_OUT'];
  testWidgets('shots', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    for (final dark in [false, true]) {
      for (final day in [null, _day(4)]) {
        final key = GlobalKey();
        await _pump(tester,
            day: day,
            theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
            boundaryKey: key);
        await exportShot(tester, key,
            '$out/trip-${day == null ? 'page' : 'day'}-${dark ? 'dark' : 'light'}.png');
        if (day == null) {
          await tester.scrollUntilVisible(
              find.byKey(const Key('trip-delete')), 300);
          await tester.pump(const Duration(milliseconds: 300));
          await exportShot(
              tester, key, '$out/trip-end-${dark ? 'dark' : 'light'}.png');
          await tester.scrollUntilVisible(
              find.byKey(const Key('trip-page-dates')), -300);
          await tester.tap(find.byKey(const Key('trip-page-dates')));
          for (var i = 0; i < 6; i++) {
            await tester.pump(const Duration(milliseconds: 200));
          }
          await exportShot(
              tester, key, '$out/the-trip-${dark ? 'dark' : 'light'}.png');
        }
        await _settleTimers(tester);
      }
    }
  }, skip: out == null);
}
