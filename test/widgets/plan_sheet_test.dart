import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/models/location_model.dart';
import 'package:voyza/providers/all_days_route_provider.dart';
import 'package:voyza/providers/map_ui_state_provider.dart';
import 'package:voyza/providers/subscription_provider.dart';
import 'package:voyza/providers/trip_collaborator_provider.dart';
import 'package:voyza/providers/trip_listener_provider.dart';
import 'package:voyza/providers/trip_provider.dart';
import 'package:voyza/widgets/plan_sheet.dart';

import '../helpers/fakes.dart';
import '../helpers/pump.dart';

// A trip far enough ahead that every day is still to come.
final _start = DateTime(DateTime.now().year + 1, 3, 9);
final _trip = sampleTrip(id: 'trip-1', start: _start, days: 3);

List<LocationModel> _places() => [
      for (var i = 0; i < 9; i++)
        LocationModel(
          id: 'l$i',
          name: 'Place $i',
          address: '',
          coordinates:
              LatLng(25.04 + (i % 5) * 0.004, 121.51 + (i % 7) * 0.004),
          addedAt: DateTime(2026),
          scheduledDate: _start,
          tripId: 'trip-1',
          stayDuration: const Duration(minutes: 60),
        ),
    ];

Future<void> _open(
  WidgetTester tester, {
  PlanScope initial = PlanScope.day,
  DateTime? selectedDate,
  bool allDays = false,
}) async {
  await useMockPrefs();
  await pumpVoyza(
    tester,
    Builder(
      builder: (context) => Center(
        child: TextButton(
          onPressed: () => showPlanSheet(context, initial: initial),
          child: const Text('open'),
        ),
      ),
    ),
    overrides: [
      tripProvider.overrideWith(
          (ref) => FakeTripNotifier(TripState(pinnedLocations: _places()))),
      realtimeActiveTripProvider.overrideWith((ref) => Stream.value(_trip)),
      selectedDateProvider.overrideWith((ref) => selectedDate ?? _start),
      allDaysModeProvider.overrideWith((ref) => allDays),
      isProProvider.overrideWithValue(true),
      isTripOwnerProvider.overrideWith((ref, id) async => true),
    ],
    // Tall enough for either panel to be laid out at once.
    physicalSize: const Size(390, 2200) * 2,
    devicePixelRatio: 2,
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Sort into days is its own sheet, with the Auto-plan body',
      (tester) async {
    await _open(tester, initial: PlanScope.trip);
    expect(find.text('SORT INTO DAYS'), findsOneWidget);
    // The word "Plan" as a name, and the day/trip switch, are gone.
    expect(find.text('Plan'), findsNothing);
    expect(find.text('This day'), findsNothing);
    expect(find.text('Arrival and departure'), findsOneWidget);
    expect(find.text('TRAVEL STYLE'), findsNothing);
  });

  testWidgets('Optimize asks start and end; the rest is behind More options',
      (tester) async {
    await _open(tester);
    // Named after the day, with its number (board App-07).
    expect(find.text('OPTIMIZE DAY 1'), findsOneWidget);
    expect(find.text('Whole trip'), findsNothing);
    expect(find.text('OPTIMIZE'), findsOneWidget);
    expect(find.text('Arrival and departure'), findsNothing);
    // Start and end come filled in, one box each.
    expect(
        find.descendant(
            of: find.byKey(const Key('day-plan-start')),
            matching: find.text('Place 0')),
        findsOneWidget);
    expect(
        find.textContaining('A stop on this day · leave at'), findsOneWidget);
    expect(find.text('Where the route ends'), findsOneWidget);
    expect(find.text('ACTIVE STOPS · 9'), findsNothing);
    // Start time, travel style and max walk wait behind More options,
    // summed up in one line.
    expect(find.text('TRAVEL STYLE'), findsNothing);
    expect(find.text('MORE OPTIONS'), findsOneWidget);
    expect(find.textContaining('Start 9:00 AM · Auto'), findsOneWidget);
    await tester.tap(find.text('MORE OPTIONS'));
    await tester.pumpAndSettle();
    expect(find.text('TRAVEL STYLE'), findsOneWidget);
    expect(find.text('MAX WALK BETWEEN STOPS'), findsOneWidget);
    expect(find.text('START AT'), findsOneWidget);
    // The START box opens the start choices, the END box the end ones.
    await tester.tap(find.byKey(const Key('day-plan-start')));
    await tester.pumpAndSettle();
    expect(find.text('ACTIVE STOPS'), findsOneWidget);
    expect(find.text('END THE DAY AT'), findsNothing);
    await tester.tap(find.text('Place 3').first);
    await tester.pumpAndSettle();
    // Picking a start folds the choices away again.
    expect(find.text('ACTIVE STOPS'), findsNothing);
    expect(
        find.descendant(
            of: find.byKey(const Key('day-plan-start')),
            matching: find.text('Place 3')),
        findsOneWidget);
    await tester.tap(find.byKey(const Key('day-plan-end')));
    await tester.pumpAndSettle();
    expect(find.text('END THE DAY AT'), findsOneWidget);
    await tester.tap(find.text('Place 5'));
    await tester.pumpAndSettle();
    expect(
        find.descendant(
            of: find.byKey(const Key('day-plan-end')),
            matching: find.text('Place 5')),
        findsOneWidget);
    expect(find.text('The last stop'), findsOneWidget);
  });

  testWidgets('All days mode asks for a day first', (tester) async {
    await _open(tester, allDays: true);
    expect(find.textContaining('Pick a day on the map first'), findsOneWidget);
    expect(find.text('TRAVEL STYLE'), findsNothing);
  });

  testWidgets('a day with no places asks for places first', (tester) async {
    await _open(tester, selectedDate: _start.add(const Duration(days: 1)));
    expect(find.text('Add places to this day first.'), findsOneWidget);
  });
}
