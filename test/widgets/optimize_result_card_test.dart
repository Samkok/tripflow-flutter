import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/models/day_plan.dart';
import 'package:voyza/models/day_route_summary.dart';
import 'package:voyza/models/location_model.dart';
import 'package:voyza/models/optimize_result.dart';
import 'package:voyza/models/stop_hold.dart';
import 'package:voyza/providers/all_days_route_provider.dart';
import 'package:voyza/providers/day_plan_provider.dart';
import 'package:voyza/providers/trip_provider.dart';
import 'package:voyza/providers/trip_simulation_provider.dart';
import 'package:voyza/repositories/day_route_summary_store.dart';
import 'package:voyza/services/timing_simulation.dart';
import 'package:voyza/widgets/optimize_result_card.dart';

import '../helpers/fakes.dart';
import '../helpers/pump.dart';

// Board App-08: Kyoto, a 13:00 start, Pontochō held at 18:00.
final _day = DateTime(DateTime.now().year + 1, 3, 9);
const _names = [
  'Fushimi Inari',
  'Tōfuku-ji',
  'Sanjūsangen-dō',
  'Nishiki',
  'Pontochō',
];
final _ids = [for (var i = 0; i < _names.length; i++) 'k$i'];

List<LocationModel> _places() => [
      for (var i = 0; i < _names.length; i++)
        LocationModel(
          id: _ids[i],
          name: _names[i],
          address: '',
          coordinates: LatLng(34.96 + i * 0.01, 135.77),
          addedAt: DateTime(2026),
          scheduledDate: _day,
          tripId: 'kyoto',
          stayDuration: const Duration(minutes: 45),
        ),
    ];

final _plan = DayPlan(
  tripId: 'kyoto',
  day: _day,
  stopOrder: _ids,
  routed: true,
  startRef: 'current_location',
  holds: {'k4': const StopHold.at(18 * 60).toJson()},
);

OptimizeResult _result({
  Duration yours = const Duration(minutes: 101),
  bool sameOrder = false,
}) =>
    OptimizeResult(
      tripId: 'kyoto',
      day: _day,
      screen: 'map',
      savedOrder: _ids,
      routeKey: 'rk',
      yourOrder: _ids.reversed.toList(),
      travel: const Duration(minutes: 61),
      distanceMeters: 6200,
      yourTravel: sameOrder ? null : yours,
      yourDistanceMeters: sameOrder ? null : 8100,
      sameOrder: sameOrder,
      holdsKey: holdsKeyOf(_plan),
    );

DateTime _at(int h, [int m = 0]) =>
    DateTime(_day.year, _day.month, _day.day, h, m);

// Tōfuku-ji is reached at 16:00, as it closes.
final _sim = TimingSimulationResult([
  StopTiming(locationId: 'k0', arrival: _at(13, 20), departure: _at(14, 5)),
  StopTiming(
    locationId: 'k1',
    arrival: _at(16),
    departure: _at(16, 45),
    warnings: const [
      TimingWarning(
          kind: WarningKind.closedOnArrival,
          message: 'Closed on arrival',
          overrun: Duration.zero),
    ],
  ),
]);

Future<ProviderContainer> _pump(WidgetTester tester, OptimizeResult result,
    {TimingSimulationResult? sim, VoidCallback? onShare}) async {
  await useMockPrefs();
  final c = await pumpVoyza(
    tester,
    SingleChildScrollView(
      child: OptimizeResultCard(
        tripId: 'kyoto',
        day: _day,
        screen: 'map',
        stays: const Duration(minutes: 225),
        startMinute: 13 * 60,
        color: const Color(0xFF0B7A4B),
        onShare: onShare,
      ),
    ),
    overrides: [
      optimizeResultProvider.overrideWith((ref) => result),
      dayPlansProvider
          .overrideWith((ref, id) => Stream.value({dayPlanKey(_day): _plan})),
      dayRouteSummariesProvider.overrideWith((ref, id) => Stream.value({
            dayPlanKey(_day): const DayRouteSummary(
                key: 'rk', travelSeconds: 61 * 60, distanceMeters: 6200),
          })),
      tripProvider.overrideWith(
          (ref) => FakeTripNotifier(TripState(pinnedLocations: _places()))),
      activeTripDayAxisProvider
          .overrideWithValue([_day, _day.add(const Duration(days: 1))]),
      tripSimulationProvider.overrideWithValue(sim),
      effectiveTripStartTimeProvider.overrideWithValue(_at(13)),
    ],
  );
  await tester.pumpAndSettle();
  return c;
}

void main() {
  testWidgets('the new route against your order, as on board App-08',
      (tester) async {
    await _pump(tester, _result(), sim: _sim);
    // The day's number, the name, the time saved.
    expect(find.text('NEW ROUTE'), findsNWidgets(2)); // title and bar
    expect(find.text('40 MIN SAVED'), findsOneWidget);
    // Two bars: the time at each end, the distance and end of day above.
    expect(find.text('YOUR ORDER'), findsOneWidget);
    expect(find.text('1 h 41'), findsOneWidget);
    expect(find.text('1 h 01'), findsOneWidget);
    expect(find.textContaining('8.1 km · ends'), findsOneWidget);
    expect(find.textContaining('6.2 km · ends'), findsOneWidget);
    // The new order as a numbered line, every stop named.
    final line = find.byKey(const Key('optimize-result-stops'));
    for (final name in _names) {
      expect(
          find.descendant(of: line, matching: find.text(name)), findsOneWidget);
    }
    for (var n = 1; n <= 5; n++) {
      expect(
          find.descendant(of: line, matching: find.text('$n')), findsOneWidget);
    }
    // The timing problem in two lines, with its two fixes.
    expect(find.text('Tōfuku-ji closes 4:00\u00A0PM'), findsOneWidget);
    expect(
        find.text(
            'With a 1:00\u00A0PM start you would arrive at 4:00\u00A0PM.'),
        findsOneWidget);
    expect(find.text('START 45 MIN EARLIER'), findsOneWidget);
    expect(find.text('MOVE TO DAY 2'), findsOneWidget);
    // The choice, and what it means.
    expect(find.text('KEEP THIS ROUTE'), findsOneWidget);
    expect(find.text('KEEP MY ORDER'), findsOneWidget);
    expect(find.text('Saved for everyone on this trip. You can undo it.'),
        findsOneWidget);
  });

  testWidgets('Keep this route closes the card and offers Undo',
      (tester) async {
    final c = await _pump(tester, _result());
    expect(find.byKey(const Key('optimize-result-timing')), findsNothing);
    await tester.tap(find.text('KEEP THIS ROUTE'));
    await tester.pump();
    expect(c.read(optimizeResultProvider), isNull);
    expect(find.text('Route kept'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 7));
  });

  testWidgets('when your order is quicker, keeping it is the filled button',
      (tester) async {
    await _pump(tester, _result(yours: const Duration(minutes: 50)));
    expect(find.textContaining('SAVED'), findsNothing);
    expect(find.text('Your order is quicker'), findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(FilledButton),
            matching: find.text('KEEP MY ORDER')),
        findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(OutlinedButton),
            matching: find.text('KEEP THIS ROUTE')),
        findsOneWidget);
  });

  testWidgets('the map\'s card offers SHARE THIS DAY', (tester) async {
    var shares = 0;
    await _pump(tester, _result(sameOrder: true), onShare: () => shares++);
    await tester.ensureVisible(find.byKey(const Key('optimize-result-share')));
    await tester.tap(find.byKey(const Key('optimize-result-share')));
    expect(shares, 1);
    expect(find.text('SHARE THIS DAY'), findsOneWidget);
  });

  testWidgets('without a share callback (the trip page) there is no Share',
      (tester) async {
    await _pump(tester, _result(sameOrder: true));
    expect(find.text('SHARE THIS DAY'), findsNothing);
  });

  testWidgets('the same order: one DONE, nothing to undo', (tester) async {
    await _pump(tester, _result(sameOrder: true));
    expect(find.text('YOUR ORDER'), findsNWidgets(2)); // title and bar
    expect(find.text('NEW ROUTE'), findsNothing);
    expect(find.text('Your order is already the best route'), findsOneWidget);
    expect(find.text('DONE'), findsOneWidget);
    expect(find.text('KEEP MY ORDER'), findsNothing);
    expect(find.textContaining('You can undo it'), findsNothing);
  });
}
