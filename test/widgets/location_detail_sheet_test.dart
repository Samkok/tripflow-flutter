import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/models/location_model.dart';
import 'package:voyza/providers/local_active_trip_provider.dart';
import 'package:voyza/services/timing_simulation.dart';
import 'package:voyza/providers/trip_simulation_provider.dart';
import 'package:voyza/providers/map_ui_state_provider.dart';
import 'package:voyza/providers/trip_collaborator_provider.dart';
import 'package:voyza/providers/trip_listener_provider.dart';
import 'package:voyza/providers/trip_provider.dart';
import 'package:voyza/providers/user_trip_provider.dart';
import 'package:voyza/widgets/location_detail_sheet.dart';

import '../helpers/fakes.dart';
import '../helpers/pump.dart';

// A future day: past days are read-only.
final _day = DateTime(2030, 10, 6);
final _trip = sampleTrip(id: 't1', start: DateTime(2030, 10, 5));

LocationModel _loc() => LocationModel(
      id: 'l1',
      name: 'Din Tai Fung',
      address: 'Xinyi',
      coordinates: const LatLng(25.033, 121.53),
      addedAt: _day,
      scheduledDate: _day,
      tripId: 't1',
      tag: 'food',
      stayDuration: const Duration(minutes: 90),
    );

Future<ProviderContainer> _pump(WidgetTester tester,
    {bool canWrite = true, TimingSimulationResult? timing}) async {
  await useMockPrefs();
  final scroll = ScrollController();
  addTearDown(scroll.dispose);
  final container = await pumpVoyza(
    tester,
    SingleChildScrollView(
      child: LocationDetailSheet(
        location: _loc(),
        number: 1,
        parentScrollController: scroll,
        tripId: 't1',
        locationsForDate: [_loc()],
      ),
    ),
    overrides: [
      tripProvider.overrideWith(
          (ref) => FakeTripNotifier(TripState(pinnedLocations: [_loc()]))),
      hasWriteAccessProvider.overrideWith((ref, id) async => canWrite),
      localActiveTripIdProvider
          .overrideWith((ref) => FakeLocalActiveTripNotifier('t1')),
      userTripsProvider.overrideWith((ref) async => [_trip]),
      realtimeActiveTripProvider.overrideWith((ref) => Stream.value(_trip)),
      if (timing != null) ...[
        selectedDateProvider.overrideWith((ref) => _day),
        tripSimulationProvider.overrideWith((ref) => timing),
      ],
    ],
  );
  await container.read(hasWriteAccessProvider('t1').future);
  await tester.pumpAndSettle();
  return container;
}

/// The InkWell at [key] (the key itself or the first one inside it).
InkWell _ink(WidgetTester tester, String key) => tester.widget<InkWell>(find
    .descendant(
        of: find.byKey(Key(key)),
        matching: find.byType(InkWell),
        matchRoot: true)
    .first);

void main() {
  testWidgets(
      'board App-05: DIRECTIONS and share, DONE · SKIP · MOVE, the rows, '
      'the hold strip; the rest folds', (tester) async {
    await _pump(tester);
    expect(find.text('DIN TAI FUNG'), findsOneWidget);
    expect(find.textContaining('Food & drink'), findsWidgets);
    expect(find.textContaining('Day 2'), findsOneWidget,
        reason: 'the trip starts the day before');
    expect(find.text('DIRECTIONS'), findsOneWidget);
    expect(find.byKey(const ValueKey('place-share')), findsOneWidget);
    for (final label in ['DONE', 'SKIP', 'MOVE']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('Route'), findsNothing, reason: 'folded into Directions');
    // Directions sits above the three.
    expect(tester.getTopLeft(find.text('DIRECTIONS')).dy,
        lessThan(tester.getTopLeft(find.text('DONE')).dy));
    expect(tester.widget<Text>(find.byKey(const Key('stay-value'))).data,
        '1 H 30');
    expect(find.byKey(const Key('place-row-tag')), findsOneWidget);
    // Hold is one row that says its value (board UX-5b).
    expect(find.byKey(const Key('place-row-hold')), findsOneWidget);
    expect(find.text('Hold this stop'), findsOneWidget);
    expect(find.text('FREE'), findsOneWidget);
    expect(find.text('AT A TIME'), findsNothing, reason: 'in its own sheet');
    expect(find.text('DETAILS'), findsOneWidget);
    expect(find.text('Set as accommodation'), findsNothing, reason: 'folded');
    expect(find.text('DELETE'), findsOneWidget, reason: 'once, at the end');
    expect(find.text('OPEN IN GOOGLE MAPS'), findsOneWidget);
    // An editor can change the stay and the hold.
    expect(_ink(tester, 'stay-plus').onTap, isNotNull);
    expect(_ink(tester, 'stay-minus').onTap, isNotNull);
    expect(_ink(tester, 'place-row-hold').onTap, isNotNull);
  });

  testWidgets('the Hold row opens the four choices (board UX-5c)',
      (tester) async {
    await _pump(tester);
    await tester.ensureVisible(find.byKey(const Key('place-row-hold')));
    await tester.tap(find.byKey(const Key('place-row-hold')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('hold-sheet-title')), findsOneWidget);
    for (final k in ['hold-free', 'hold-first', 'hold-last', 'hold-time']) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: k);
    }
    expect(find.text('Optimize puts it where it fits best.'), findsOneWidget);
  });

  testWidgets('"You arrive" stays hidden until the map has timed the day',
      (tester) async {
    await _pump(tester);
    expect(find.byKey(const Key('place-row-arrive')), findsNothing,
        reason: 'no timing, no guess');
  });

  testWidgets('"You arrive" reads the day\'s timing', (tester) async {
    await _pump(tester,
        timing: TimingSimulationResult([
          StopTiming(
            locationId: 'l1',
            arrival: DateTime(2030, 10, 6, 9, 30),
            departure: DateTime(2030, 10, 6, 11),
          ),
        ]));
    expect(find.byKey(const Key('place-row-arrive')), findsOneWidget);
    expect(find.textContaining('leave'), findsOneWidget);
  });

  testWidgets('Details opens the tag, accommodation and range rows',
      (tester) async {
    await _pump(tester);
    await tester.ensureVisible(find.text('DETAILS'));
    await tester.tap(find.text('DETAILS'));
    await tester.pumpAndSettle();
    expect(find.text('SET AS ACCOMMODATION'), findsOneWidget);
    expect(find.text('TAG'), findsOneWidget);
    expect(find.text('MULTI-DAY STAY'), findsOneWidget);
  });

  testWidgets('read-only members keep Directions but lose the edits',
      (tester) async {
    await _pump(tester, canWrite: false);
    final delete = tester.widget<TextButton>(find.ancestor(
        of: find.text('DELETE'),
        matching: find.byWidgetPredicate((w) => w is TextButton)));
    expect(delete.onPressed, isNull);
    final done = tester.widget<OutlinedButton>(find.ancestor(
        of: find.text('DONE'),
        matching: find.byWidgetPredicate((w) => w is OutlinedButton)));
    expect(done.onPressed, isNull);
    expect(find.text('DIRECTIONS'), findsOneWidget);
    expect(_ink(tester, 'stay-plus').onTap, isNull);
    expect(_ink(tester, 'place-row-hold').onTap, isNull);
  });

  testWidgets('Directions opens its sheet with the maps buttons',
      (tester) async {
    await _pump(tester);
    await tester.tap(find.text('DIRECTIONS'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('directions-title')), findsOneWidget);
    expect(find.byKey(const ValueKey('maps-handoff-google')), findsOneWidget);
    expect(find.text('See the place in Google Maps'), findsOneWidget);
  });
}
