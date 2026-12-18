import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voyza/main.dart' show SharedPrefsCache;
import 'package:voyza/models/day_plan.dart';
import 'package:voyza/models/day_route_summary.dart';
import 'package:voyza/models/optimize_result.dart';
import 'package:voyza/repositories/day_route_summary_store.dart';
import 'package:voyza/services/day_order_actions.dart';
import 'package:voyza/models/saved_location.dart';
import 'package:voyza/providers/optimize_progress_provider.dart';
import 'package:voyza/providers/day_plan_provider.dart';
import 'package:voyza/models/trip.dart';
import 'package:voyza/providers/trip_collaborator_provider.dart';
import 'package:voyza/providers/location_provider.dart';
import 'package:voyza/providers/map_ui_state_provider.dart';
import 'package:voyza/providers/trip_listener_provider.dart';
import 'package:voyza/providers/trip_provider.dart';
import 'package:voyza/providers/trip_simulation_provider.dart';
import 'package:voyza/repositories/day_plan_repository.dart';
import 'package:voyza/repositories/location_repository.dart';
import 'package:voyza/services/google_maps_service.dart';
import 'package:voyza/services/day_distribution/distribution_models.dart';
import 'package:voyza/services/day_distribution/model_bridge.dart';

/// Build step 2 of the flow plan: a day's saved order is what the map
/// shows, and it survives opening the app, Done and adding a place.

const _poly = '_p~iF~ps|U_ulLnnqC_mqNvxq`@';

class _EchoRoutes implements HttpClientAdapter {
  int calls = 0;
  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    calls++;
    final body = Map<String, dynamic>.from(options.data as Map);
    final hops = ((body['intermediates'] as List?)?.length ?? 0) + 1;
    return ResponseBody.fromString(
      jsonEncode({
        'routes': [
          {
            'legs': [
              for (var i = 0; i < hops; i++)
                {
                  'duration': '600s',
                  'distanceMeters': 500,
                  'polyline': {'encodedPolyline': _poly},
                }
            ],
          }
        ],
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _NoopLocations extends Fake implements LocationRepository {
  @override
  Future<void> updateLocation(String id, Map<String, dynamic> updates) async {}

  @override
  Future<void> updateLocationsBatch(
      Map<String, Map<String, dynamic>> updates) async {}
}

final _day = DateTime(2027, 4, 10);

SavedLocation _row(String id, int addedHour,
        {bool done = false, DateTime? on, bool unscheduled = false}) =>
    SavedLocation(
      id: id,
      userId: 'guest',
      name: id,
      lat: 35.0 + addedHour * 0.001,
      lng: 135.76,
      createdAt: DateTime(2027, 1, 1, addedHour),
      fingerprint: id,
      scheduledDate: unscheduled ? null : on ?? _day,
      tripId: 'kyoto',
      isDone: done,
    );

class _Harness {
  _Harness() {
    addTearDown(rows.close);
    addTearDown(container.dispose);
    // Starts the notifier and its listeners.
    container.read(tripProvider);
    container.listen(mapTripDayPlansProvider, (_, __) {});
  }

  final rows = StreamController<List<SavedLocation>>.broadcast();
  final repo = DayPlanRepository(client: () => null, currentUserId: () => null);
  late final container = ProviderContainer(overrides: [
    realtimeActiveTripProvider.overrideWith((ref) => Stream.value(Trip(
          id: 'kyoto',
          userId: 'guest',
          name: 'Kyoto',
          createdAt: DateTime(2027),
          updatedAt: DateTime(2027),
        ))),
    isTripOwnerProvider.overrideWith((ref, id) async => true),
    filteredLocationsForMapProvider.overrideWith((ref) => rows.stream),
    locationRepositoryProvider.overrideWithValue(_NoopLocations()),
    dayPlanRepositoryProvider.overrideWithValue(repo),
    selectedDateProvider.overrideWith((ref) => _day),
    effectiveTripStartTimeProvider
        .overrideWith((ref) => DateTime(2027, 4, 10, 9)),
  ]);

  TripState get state => container.read(tripProvider);
  List<String> get drawn =>
      [for (final l in state.optimizedLocationsForSelectedDate) l.id];
  List<String> get listed =>
      [for (final l in container.read(locationsForSelectedDateProvider)) l.id];

  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _EchoRoutes routes;

  setUpAll(() {
    dotenv.testLoad(fileInput: 'GOOGLE_DIRECTIONS_API_KEY=test-key');
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    // Optimize reads its settings through the app's cache.
    SharedPrefsCache.debugSetInstance(await SharedPreferences.getInstance());
    routes = _EchoRoutes();
    GoogleMapsService.dioForTesting.httpClientAdapter = routes;
  });

  test('opening the map draws a routed day along its saved order', () async {
    final h = _Harness();
    await h.repo.save(DayPlan(
        tripId: 'kyoto',
        day: _day,
        stopOrder: const ['c', 'a', 'b'],
        routed: true));
    h.rows.add([_row('a', 9), _row('b', 10), _row('c', 11)]);
    await h.settle();

    expect(h.drawn, ['c', 'a', 'b'], reason: 'the saved order, not a new one');
    expect(h.state.optimizedRoute, isNotEmpty);
    expect(h.listed.take(3), ['c', 'a', 'b']);
  });

  test('Done keeps the route and the order; the line skips the done stop',
      () async {
    final h = _Harness();
    await h.repo.save(DayPlan(
        tripId: 'kyoto',
        day: _day,
        stopOrder: const ['c', 'a', 'b'],
        routed: true));
    h.rows.add([_row('a', 9), _row('b', 10), _row('c', 11)]);
    await h.settle();
    expect(h.drawn, ['c', 'a', 'b']);

    h.rows.add([_row('a', 9, done: true), _row('b', 10), _row('c', 11)]);
    // The old line stays up while the new one is fetched.
    await Future<void>.delayed(Duration.zero);
    expect(h.state.optimizedRoute, isNotEmpty);
    await h.settle();

    expect(h.drawn, ['c', 'b']);
    expect(h.state.optimizedRoute, isNotEmpty);
    expect((await h.repo.get('kyoto', _day))?.stopOrder, ['c', 'a', 'b'],
        reason: 'Done changes nothing in the saved order');
  });

  test('writing the same day again redraws a cleared route', () async {
    // Opening the map from a trip page writes the day it already shows;
    // a route cleared on the way must come back (simulator 2026-12-15).
    final h = _Harness();
    await h.repo.save(DayPlan(
        tripId: 'kyoto',
        day: _day,
        stopOrder: const ['c', 'a', 'b'],
        routed: true));
    h.rows.add([_row('a', 9), _row('b', 10), _row('c', 11)]);
    await h.settle();
    expect(h.drawn, ['c', 'a', 'b']);

    h.container.read(tripProvider.notifier).clearOptimizedRoute();
    h.container.read(selectedDateProvider.notifier).state =
        DateTime(_day.year, _day.month, _day.day);
    await h.settle();

    expect(h.drawn, ['c', 'a', 'b']);
    expect(h.state.optimizedRoute, isNotEmpty);
  });

  test('a stop dragged on a routed day: the route follows, Undo too', () async {
    final h = _Harness();
    await h.repo.save(DayPlan(
        tripId: 'kyoto',
        day: _day,
        stopOrder: const ['a', 'b', 'c'],
        routed: true));
    h.rows.add([_row('a', 9), _row('b', 10), _row('c', 11)]);
    await h.settle();
    expect(h.drawn, ['a', 'b', 'c']);

    await saveDayReorder(h.repo,
        tripId: 'kyoto',
        day: _day,
        shown: const ['a', 'b', 'c'],
        movedId: 'a',
        targetId: 'c',
        after: true,
        screen: 'test');
    await h.settle();
    expect(h.drawn, ['b', 'c', 'a']);
    expect(h.state.optimizedRoute, isNotEmpty);

    await undoDayOrder(h.repo, tripId: 'kyoto', day: _day, source: 'test');
    await h.settle();
    expect(h.drawn, ['a', 'b', 'c']);
  });

  test('a drawn day keeps its travel numbers for the trip page', () async {
    final h = _Harness();
    final plan = DayPlan(
        tripId: 'kyoto',
        day: _day,
        stopOrder: const ['c', 'a', 'b'],
        routed: true);
    await h.repo.save(plan);
    h.rows.add([_row('a', 9), _row('b', 10), _row('c', 11)]);
    await h.settle();
    expect(h.drawn, ['c', 'a', 'b']);

    Future<DayRouteSummary?> kept() async => (await h.container
        .read(dayRouteSummaryStoreProvider)
        .watch('kyoto')
        .first)['2027-04-10'];
    var s = await kept();
    expect(s?.key, dayRouteKey(plan, const ['c', 'a', 'b']));
    expect(s?.travel, const Duration(minutes: 20),
        reason: 'two 10-minute legs');
    expect(s?.distanceMeters, 1000);

    // A done stop: the route is drawn again and its numbers follow.
    h.rows.add([_row('a', 9, done: true), _row('b', 10), _row('c', 11)]);
    await h.settle();
    s = await kept();
    expect(s?.key, dayRouteKey(plan, const ['c', 'b']));
    expect(s?.travel, const Duration(minutes: 10));
  });

  Future<OptimizeResult> optimize(_Harness h, {required String start}) async {
    h.container.read(tripProvider.notifier).generateOptimizedRoute(
        startLocationId: start, selectedDate: _day, screen: 'map');
    for (var i = 0; i < 100; i++) {
      final r = h.container.read(optimizeResultProvider);
      if (r != null) return r;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    fail('Optimize gave no result');
  }

  test('Optimize is set against the order the day had; Keep my order',
      () async {
    final h = _Harness();
    await h.repo.save(
        DayPlan(tripId: 'kyoto', day: _day, stopOrder: const ['c', 'a', 'b']));
    h.rows.add([_row('a', 9), _row('b', 10), _row('c', 11)]);
    await h.settle();
    final steps = <int?>[];
    h.container.listen<OptimizeProgress?>(
        optimizeProgressProvider, (_, next) => steps.add(next?.done));

    final r = await optimize(h, start: 'a');
    await h.settle();
    expect(steps, [0, 1, 2, 3, 4, null],
        reason: 'the wait panel ticks the real steps in order (UX-7b), '
            'then the run clears it');
    final saved = await h.repo.get('kyoto', _day);
    expect(saved?.routed, isTrue);
    expect(r.savedOrder, saved?.stopOrder);
    expect(r.yourOrder, ['a', 'c', 'b'],
        reason: 'the order the day showed, its start first');
    expect(r.sameOrder, isFalse);
    expect(r.yourTravel, const Duration(minutes: 20),
        reason: 'your order routed too: two 10-minute legs');
    expect(r.yourDistanceMeters, 1000);
    expect(r.travel, const Duration(minutes: 20));
    expect(r.headline, 'About the same as your order');
    expect(h.state.timeSaved, Duration.zero);

    expect(await keepYourOrder(h.repo, r), isTrue);
    await h.settle();
    final kept = await h.repo.get('kyoto', _day);
    expect(kept?.stopOrder, ['a', 'c', 'b']);
    expect(kept?.routed, isTrue, reason: 'still a route, numbers and line');
    expect(kept?.previousOrder, r.savedOrder, reason: 'Undo brings it back');
    expect(h.drawn, ['a', 'c', 'b']);
    expect(h.state.optimizedRoute, isNotEmpty);
  });

  test('Optimize that keeps the order claims no saving', () async {
    final h = _Harness();
    h.rows.add([_row('a', 9), _row('b', 10), _row('c', 11)]);
    await h.settle();

    final r = await optimize(h, start: 'a');
    expect(r.sameOrder, isTrue, reason: 'a, b, c lie in a line from a');
    expect(r.hasComparison, isFalse);
    expect(r.headline, 'Your order is already the best route');
  });

  test('the card belongs to the route Optimize drew, not to a later one',
      () async {
    final h = _Harness();
    h.rows.add([_row('a', 9), _row('b', 10), _row('c', 11)]);
    await h.settle();
    final r = await optimize(h, start: 'a');
    await h.settle();

    Future<String?> latestKey() async {
      final store = h.container.read(dayRouteSummaryStoreProvider);
      final days = await store.watch('kyoto').first;
      return days[dayPlanKey(_day)]?.key;
    }

    expect(await latestKey(), r.routeKey,
        reason: 'right after Optimize the day shows its route');

    h.rows.add([_row('a', 9), _row('b', 10), _row('c', 11), _row('d', 8)]);
    await h.settle();
    final plan = await h.repo.get('kyoto', _day);
    expect(joinedSinceRouted(plan, h.drawn), ['d'],
        reason: 'the new place waits at the end for Re-optimize');
    expect(await latestKey(), isNot(r.routeKey),
        reason: 'drawn again with d: the card would be out of date');
  });

  test('a place added to a routed day joins at the end', () async {
    final h = _Harness();
    await h.repo.save(DayPlan(
        tripId: 'kyoto',
        day: _day,
        stopOrder: const ['c', 'a', 'b'],
        routed: true));
    h.rows.add([_row('a', 9), _row('b', 10), _row('c', 11)]);
    await h.settle();

    h.rows.add([_row('a', 9), _row('b', 10), _row('c', 11), _row('d', 8)]);
    await h.settle();

    expect(h.drawn, ['c', 'a', 'b', 'd'],
        reason: 'added since the order was saved, so last');
  });

  test('a day that is not a route lists in the saved order, no line', () async {
    final h = _Harness();
    await h.repo.save(
        DayPlan(tripId: 'kyoto', day: _day, stopOrder: const ['b', 'c', 'a']));
    h.rows.add([_row('a', 9), _row('b', 10), _row('c', 11)]);
    await h.settle();

    expect(h.state.optimizedRoute, isEmpty);
    expect(h.listed, ['b', 'c', 'a']);
    expect(routes.calls, 0, reason: 'nothing to fetch without a route');
  });

  test('"Clear route" un-routes the day and keeps its order', () async {
    final h = _Harness();
    await h.repo.save(DayPlan(
        tripId: 'kyoto',
        day: _day,
        stopOrder: const ['c', 'a', 'b'],
        routed: true));
    h.rows.add([_row('a', 9), _row('b', 10), _row('c', 11)]);
    await h.settle();

    await h.container.read(tripProvider.notifier).clearRouteByUser();
    await h.settle();

    final plan = await h.repo.get('kyoto', _day);
    expect(plan?.routed, isFalse);
    expect(plan?.stopOrder, ['c', 'a', 'b']);
    expect(plan?.previousRouted, isTrue, reason: 'Undo can bring it back');
    expect(h.state.optimizedRoute, isEmpty);
    expect(h.listed, ['c', 'a', 'b']);
  });

  group('Sort into days, then Optimize (flow plan, step 3)', () {
    final day2 = DateTime(2027, 4, 11);

    // Day 1 is a route a, b, c; d and e wait unscheduled. The sort moves
    // c and d to day 2 and e to day 1.
    Future<(_Harness, ApplyDistributionResult)> sorted() async {
      final h = _Harness();
      await h.repo.save(DayPlan(
          tripId: 'kyoto',
          day: _day,
          stopOrder: const ['a', 'b', 'c'],
          routed: true));
      h.rows.add([
        _row('a', 9),
        _row('b', 10),
        _row('c', 11),
        _row('d', 12, unscheduled: true),
        _row('e', 13, unscheduled: true),
      ]);
      await h.settle();
      expect(h.drawn, ['a', 'b', 'c']);
      final applied =
          await h.container.read(tripProvider.notifier).applyDistribution(
                DistributionPlan(
                  gate: DistributionGate.ok,
                  changes: [
                    PlannedChange('c', _day, day2),
                    PlannedChange('d', null, day2),
                    PlannedChange('e', null, _day),
                  ],
                  inputFingerprint:
                      distributionFingerprint(h.state.pinnedLocations),
                ),
              );
      return (h, applied);
    }

    test('each changed day becomes a route; one Undo puts all back', () async {
      final (h, applied) = await sorted();
      expect(applied.status, ApplyDistributionStatus.applied);
      expect(applied.changedDays, [_day, day2]);

      final notifier = h.container.read(tripProvider.notifier);
      final progress = <int>[];
      final result = await notifier.optimizeSortedDays(applied.changedDays,
          onProgress: (done, _) => progress.add(done));
      expect(result.optimized, 2);
      expect(result.failed, 0);
      expect(progress, [1, 2]);

      final one = (await h.repo.get('kyoto', _day))!;
      expect(one.routed, isTrue);
      expect(one.stopOrder.toSet(), {'a', 'b', 'e'},
          reason: 'c left the day, e joined it and is fitted in');
      expect(one.startRef, 'a', reason: 'the first place the day showed');
      expect(one.previousOrder, ['a', 'b', 'c'], reason: 'its own Undo');
      final two = (await h.repo.get('kyoto', day2))!;
      expect(two.routed, isTrue);
      expect(two.stopOrder.toSet(), {'c', 'd'});

      // Day 2 was never drawn, yet its heading has its numbers.
      final kept = await h.container
          .read(dayRouteSummaryStoreProvider)
          .watch('kyoto')
          .first;
      expect(kept['2027-04-11']?.key, dayRouteKey(two, two.stopOrder));

      // The selected day is drawn along its new order.
      await h.settle();
      expect(h.drawn, one.stopOrder);
      expect(h.state.optimizedRoute, isNotEmpty);

      expect(await notifier.revertSortIntoDays(), isTrue);
      await h.settle();
      expect((await h.repo.get('kyoto', _day))!.stopOrder, ['a', 'b', 'c']);
      expect((await h.repo.get('kyoto', day2))!.routed, isFalse);
      final dayOf = {
        for (final l in h.state.pinnedLocations) l.id: l.scheduledDate
      };
      expect(dayOf['c'], _day);
      expect(dayOf['d'], isNull);
      expect(dayOf['e'], isNull);
      expect(h.drawn, ['a', 'b', 'c'], reason: 'the old route is back');
    });

    test('Undo leaves a day someone changed since', () async {
      final (h, applied) = await sorted();
      final notifier = h.container.read(tripProvider.notifier);
      await notifier.optimizeSortedDays(applied.changedDays);
      final mine = (await h.repo.get('kyoto', day2))!
          .copyWith(stopOrder: const ['d', 'c']);
      await h.repo.save(mine);

      expect(await notifier.revertSortIntoDays(), isTrue);
      expect((await h.repo.get('kyoto', day2))!.stopOrder, ['d', 'c']);
      expect((await h.repo.get('kyoto', _day))!.stopOrder, ['a', 'b', 'c']);
    });

    test('a day left with one place to visit is not routed', () async {
      final h = _Harness();
      h.rows.add([_row('a', 9), _row('b', 10), _row('c', 11)]);
      await h.settle();
      final notifier = h.container.read(tripProvider.notifier);
      final applied = await notifier.applyDistribution(DistributionPlan(
        gate: DistributionGate.ok,
        changes: [
          PlannedChange('b', _day, day2),
          PlannedChange('c', _day, day2)
        ],
        inputFingerprint: distributionFingerprint(h.state.pinnedLocations),
      ));
      final result = await notifier.optimizeSortedDays(applied.changedDays);
      expect(result.optimized, 1, reason: 'day 2 only');
      expect(await h.repo.get('kyoto', _day), isNull);
    });
  });
}
