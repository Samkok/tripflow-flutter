import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/models/saved_location.dart';
import 'package:voyza/models/trip.dart';
import 'package:voyza/providers/auth_provider.dart';
import 'package:voyza/providers/local_active_trip_provider.dart';
import 'package:voyza/providers/location_provider.dart';
import 'package:voyza/providers/map_ui_state_provider.dart';
import 'package:voyza/providers/onboarding_checklist_provider.dart';
import 'package:voyza/providers/onboarding_provider.dart';
import 'package:voyza/providers/trip_collaborator_provider.dart';
import 'package:voyza/providers/trip_provider.dart';
import 'package:voyza/providers/user_trip_provider.dart';
import 'package:voyza/screens/create_trip_screen.dart';
import 'package:voyza/services/analytics_service.dart';
import 'package:voyza/utils/trip_dates.dart';
import 'package:voyza/utils/open_trip_on_map.dart';
import 'package:voyza/widgets/switch_trip_sheet.dart';

import '../helpers/fakes.dart';

class _Checklist extends StateNotifier<ChecklistState>
    implements ChecklistNotifier {
  _Checklist() : super(const ChecklistState());
  @override
  Future<void> mark(ChecklistStep step, {bool silent = false}) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Trips extends FakeTripNotifier {
  @override
  void clearTrip() => state = TripState();
}

Future<({FakeLocalActiveTripNotifier mapTrip, ProviderContainer container})>
    _open(WidgetTester tester,
        {required List<Trip> trips,
        String? onMap,
        List<SavedLocation> rows = const []}) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final mapTrip = FakeLocalActiveTripNotifier(onMap);
  final container = ProviderContainer(overrides: [
    userTripsProvider.overrideWith((ref) async => trips),
    sharedTripsProvider.overrideWith((ref) async => <Map<String, dynamic>>[]),
    localActiveTripIdProvider.overrideWith((ref) => mapTrip),
    tripProvider.overrideWith((ref) => _Trips()),
    checklistProvider.overrideWith((ref) => _Checklist()),
    savedLocationsProvider.overrideWith((ref) => Stream.value(rows)),
    currentUserIdProvider.overrideWithValue('u1'),
  ]);
  await container.read(savedLocationsProvider.future);
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => showSwitchTripSheet(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return (mapTrip: mapTrip, container: container);
}

void main() {
  testWidgets('lists the trips, marks the one on the map, and switches',
      (tester) async {
    final a = sampleTrip(id: 'a', name: 'Taipei');
    final b = sampleTrip(id: 'b', name: 'Tokyo', start: DateTime(2026, 11, 2));
    final switched = <Object?>[];
    AnalyticsService.debugOnFire = (name, p) {
      if (name == 'map_trip_switched') switched.add(p?['source']);
    };
    addTearDown(() => AnalyticsService.debugOnFire = null);
    final h = await _open(tester, trips: [a, b], onMap: 'a');

    expect(find.text('Taipei'), findsOneWidget);
    expect(find.text('Tokyo'), findsOneWidget);
    expect(find.text('On the map'), findsOneWidget);
    expect(find.text('Create a trip'), findsOneWidget,
        reason: 'offered with trips too');

    await tester.tap(find.text('Tokyo'));
    await tester.pumpAndSettle();

    expect(h.mapTrip.state, 'b');
    expect(switched, ['switch_sheet'], reason: 'map_trip_switched says so');
    expect(h.container.read(mainTabRequestProvider), mapTabIndex);
    expect(find.text('Show on the map'), findsNothing,
        reason: 'the sheet closes after the switch');
  });

  testWidgets('with no trips, Create a trip opens the create form',
      (tester) async {
    final taps = <Map<String, Object>?>[];
    AnalyticsService.debugOnFire = (name, p) {
      if (name == 'create_trip_tapped') taps.add(p);
    };
    addTearDown(() => AnalyticsService.debugOnFire = null);
    final h = await _open(tester, trips: const []);
    expect(find.textContaining('No trips yet'), findsOneWidget);

    await tester.tap(find.text('Create a trip'));
    // The form's globe background never settles: pump past the transitions.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.byType(CreateTripScreen), findsOneWidget);
    expect(
        tester.widget<CreateTripScreen>(find.byType(CreateTripScreen)).source,
        'map_sheet',
        reason: 'trip_created will say where it started');
    expect(taps, [
      {'source': 'map_sheet'}
    ]);
    expect(find.textContaining('No trips yet'), findsNothing,
        reason: 'the sheet closed first');
    expect(h.container.read(mainTabRequestProvider), isNull,
        reason: 'no jump to the Trips tab');
    expect(h.mapTrip.state, isNull);
  });

  testWidgets('"No trip" takes the trip off the map and lands on today',
      (tester) async {
    final a = sampleTrip(id: 'a', name: 'Taipei');
    SavedLocation loose(String id) => SavedLocation(
          id: id,
          userId: 'u1',
          name: 'Café $id',
          lat: 1,
          lng: 1,
          createdAt: DateTime(2026, 11, 21),
          fingerprint: 'fp-$id',
        );
    final h = await _open(tester,
        trips: [a], onMap: 'a', rows: [loose('x'), loose('y')]);

    expect(find.text('No trip'), findsOneWidget);
    expect(find.text('2 places saved without a trip'), findsOneWidget);

    await tester.tap(find.text('No trip'));
    await tester.pumpAndSettle();

    expect(h.mapTrip.state, isNull);
    expect(h.mapTrip.log, contains('deactivate'));
    expect(h.container.read(selectedDateProvider), dayKey(DateTime.now()));
    expect(find.text('Show on the map'), findsNothing,
        reason: 'the sheet closes after the switch');
  });

  testWidgets('with no trip on the map, "No trip" is the one marked',
      (tester) async {
    final a = sampleTrip(id: 'a', name: 'Taipei');
    final h = await _open(tester, trips: [a]);

    final row = find.byKey(const ValueKey('switch-trip-no-trip'));
    expect(find.descendant(of: row, matching: find.text('On the map')),
        findsOneWidget);
    expect(find.text('Places you save without a trip'), findsOneWidget);

    await tester.tap(find.text('No trip'));
    await tester.pumpAndSettle();
    expect(h.mapTrip.log, isEmpty, reason: 'nothing to clear');
  });
}
