import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/core/theme.dart';
import 'package:voyza/models/day_plan.dart';
import 'package:voyza/models/location_model.dart';
import 'package:voyza/models/stop_hold.dart';
import 'package:voyza/providers/day_plan_provider.dart';
import 'package:voyza/providers/local_active_trip_provider.dart';
import 'package:voyza/providers/map_ui_state_provider.dart';
import 'package:voyza/providers/trip_collaborator_provider.dart';
import 'package:voyza/providers/trip_listener_provider.dart';
import 'package:voyza/providers/trip_provider.dart';
import 'package:voyza/providers/user_trip_provider.dart';
import 'package:voyza/repositories/day_plan_repository.dart';
import 'package:voyza/utils/trip_day_labels.dart';
import 'package:voyza/widgets/optimized_location_card.dart';
import 'package:voyza/widgets/stop_line.dart';

import '../helpers/fakes.dart';
import '../helpers/pump.dart';

const _red = Color(0xFFD7263D);
final _today = DateTime.now();
final _day = DateTime(_today.year, _today.month, _today.day);
final _trip = sampleTrip(id: 't1', start: DateTime(2020, 1, 1), days: 3000);

LocationModel _loc() => LocationModel(
      id: 'l1',
      name: 'Kiyomizu-dera',
      address: 'Higashiyama',
      coordinates: const LatLng(34.995, 135.785),
      addedAt: DateTime(2020, 1, 1),
      scheduledDate: _day,
      tripId: 't1',
    );

void main() {
  late DayPlanRepository repo;

  Future<void> pump(WidgetTester tester, {StopHold? hold}) async {
    await useMockPrefs();
    repo = DayPlanRepository(client: () => null, currentUserId: () => null);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final container = await pumpVoyza(
      tester,
      SingleChildScrollView(
        child: OptimizedLocationCard(
          location: _loc(),
          number: 1,
          scrollController: scroll,
          sheetController: null,
          onLocationTap: null,
          tripId: 't1',
          day: _day,
          labeler: DayLabeler.forTrip(_trip),
          line: const StopLine(color: _red, routed: true),
          hold: hold,
          screen: 'trip_page',
        ),
      ),
      theme: AppTheme.lightTheme,
      overrides: [
        tripProvider.overrideWith(
            (ref) => FakeTripNotifier(TripState(pinnedLocations: [_loc()]))),
        hasWriteAccessProvider.overrideWith((ref, id) async => true),
        localActiveTripIdProvider
            .overrideWith((ref) => FakeLocalActiveTripNotifier('t1')),
        dayPlanRepositoryProvider.overrideWithValue(repo),
        // The place sheet (opened from the row) reads the trip.
        userTripsProvider.overrideWith((ref) async => [_trip]),
        realtimeActiveTripProvider.overrideWith((ref) => Stream.value(_trip)),
      ],
    );
    container.read(selectedDateProvider.notifier).state = _day;
    await container.read(hasWriteAccessProvider('t1').future);
    await tester.pumpAndSettle();
  }

  /// The stop's row opens its place sheet; the sheet's ⋯ lists the
  /// stop's actions, Hold among them.
  Future<void> openHoldSheet(WidgetTester tester, String item) async {
    await tester.tap(find.text('KIYOMIZU-DERA'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('place-sheet-options')));
    await tester.pumpAndSettle();
    // The ⋯ rows are in capitals.
    await tester.tap(find.text(item.toUpperCase()));
    await tester.pumpAndSettle();
  }

  Future<Map<String, StopHold>> saved() async =>
      holdsOf(await repo.get('t1', _day));

  testWidgets('a held stop carries its mark under the name', (tester) async {
    await pump(tester, hold: const StopHold.first());
    expect(find.byKey(const Key('hold-mark')), findsOneWidget);
    expect(find.text('FIRST STOP'), findsOneWidget);
  });

  testWidgets('no mark on a stop that is not held', (tester) async {
    await pump(tester);
    expect(find.byKey(const Key('hold-mark')), findsNothing);
  });

  testWidgets('Options › Hold in place › Last stop saves the hold',
      (tester) async {
    await pump(tester);
    await openHoldSheet(tester, 'Hold in place');
    expect(find.text('HOLD THIS STOP'), findsOneWidget);
    // Free is the choice now; the four are always listed (board UX-5c).
    expect(find.byKey(const Key('hold-free')), findsOneWidget);

    await tester.tap(find.byKey(const Key('hold-last')));
    await tester.pumpAndSettle();
    expect(await saved(), {'l1': const StopHold.last()});
    expect(find.textContaining('held as the last stop'), findsOneWidget);
    expect(find.textContaining('Re-optimize to put it there'), findsOneWidget,
        reason: 'the day is already a route');
  });

  testWidgets('At a set time asks for the time, then saves it', (tester) async {
    await pump(tester);
    await openHoldSheet(tester, 'Hold in place');
    await tester.tap(find.byKey(const Key('hold-time')));
    await tester.pumpAndSettle();
    expect(find.text('BE THERE AT'), findsOneWidget);

    await tester.tap(find.byKey(const Key('lines-time-set')));
    await tester.pumpAndSettle();
    expect(await saved(), {'l1': const StopHold.at(12 * 60)});
  });

  testWidgets('cancelling the clock saves nothing', (tester) async {
    await pump(tester);
    await openHoldSheet(tester, 'Hold in place');
    await tester.tap(find.byKey(const Key('hold-time')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('lines-sheet-close')));
    await tester.pumpAndSettle();
    expect(await saved(), isEmpty);
  });

  testWidgets('a held stop names its hold in Options and can be let go',
      (tester) async {
    await pump(tester, hold: const StopHold.first());
    await repo.save(DayPlan(
        tripId: 't1',
        day: _day,
        holds: {'l1': const StopHold.first().toJson()}));
    await openHoldSheet(tester, 'Held: First stop');
    await tester.tap(find.byKey(const Key('hold-free')));
    await tester.pumpAndSettle();
    expect(await saved(), isEmpty);
    expect(find.textContaining('can move again'), findsOneWidget);
  });
}
