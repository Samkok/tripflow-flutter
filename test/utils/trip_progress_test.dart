import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/core/theme.dart';
import 'package:voyza/models/day_plan.dart';
import 'package:voyza/models/saved_location.dart';
import 'package:voyza/providers/day_plan_provider.dart';
import 'package:voyza/providers/location_provider.dart';
import 'package:voyza/utils/trip_progress.dart';
import 'package:voyza/widgets/trip_progress_block.dart';

import '../helpers/fakes.dart';
import '../helpers/pump.dart';
import '../helpers/shots.dart';

final _now = DateTime(2026, 12, 15, 10);

SavedLocation _place(
  String id, {
  String trip = 't1',
  DateTime? day,
  bool done = false,
  bool skipped = false,
  int addedMinute = 0,
}) =>
    SavedLocation.fromJson({
      'id': id,
      'user_id': 'u1',
      'name': 'Place $id',
      'lat': 35.0,
      'lng': 135.7,
      'created_at': DateTime.utc(2026, 1, 1, 0, addedMinute).toIso8601String(),
      'fingerprint': 'fp$id',
      'trip_id': trip,
      if (day != null) 'scheduled_date': day.toIso8601String(),
      'is_done': done,
      'is_skipped': skipped,
    });

DayPlan _routed(DateTime day, List<String> order) =>
    DayPlan(tripId: 't1', day: day, stopOrder: order, routed: true);

void main() {
  setUpAll(loadAppFonts);

  // Kyoto, 4 days from 20 December (in 5 days).
  final trip = sampleTrip(
      id: 't1', name: 'Kyoto', start: DateTime(2026, 12, 20), days: 4);
  DateTime d(int n) => DateTime(2026, 12, 19 + n);

  test('an empty trip asks for places first', () {
    final p = tripProgressOf(trip, const [], const {}, _now);
    expect(p.placesDone, isFalse);
    expect(p.next, TripNextStep.addPlace);
    expect(p.orderLabel, 'Not yet');
    expect(p.ready, isFalse);
  });

  test('places on no day are sorted next', () {
    final p = tripProgressOf(trip,
        [_place('a'), _place('b'), _place('c', day: d(1))], const {}, _now);
    expect(p.placesDone, isTrue);
    expect(p.daysDone, isFalse);
    expect(p.next, TripNextStep.sortIntoDays);
    expect(p.nextLine, '2 places are waiting to be put on a day.');
  });

  test('a day is in order when routed with nothing added, or has one place',
      () {
    final places = [
      _place('a', day: d(1)),
      _place('b', day: d(1)),
      _place('c', day: d(2)),
      _place('d', day: d(2)),
      _place('e', day: d(2)),
      _place('f', day: d(3)),
      _place('g', day: d(4)),
      _place('h', day: d(4)),
    ];
    final plans = {
      dayPlanKey(d(1)): _routed(d(1), ['b', 'a']),
      // Day 4 was routed, then "h" joined: not in order any more.
      dayPlanKey(d(4)): _routed(d(4), ['g']),
    };
    final p = tripProgressOf(trip, places, plans, _now);
    expect(p.days, [d(1), d(2), d(3), d(4)]);
    expect(p.daysInOrder, [d(1), d(3)]);
    expect(p.orderLabel, 'Days 1 and 3');
    expect(p.next, TripNextStep.optimizeDay);
    expect(p.firstUnordered, d(2));
    expect(p.nextLine, 'Day 2 has 3 places waiting to be put in order.');
    expect(p.ready, isFalse);
  });

  test('every day in order makes the trip ready', () {
    final places = [
      _place('a', day: d(1)),
      _place('b', day: d(1)),
      _place('c', day: d(2)),
    ];
    final p = tripProgressOf(
        trip,
        places,
        {
          dayPlanKey(d(1)): _routed(d(1), ['a', 'b'])
        },
        _now);
    expect(p.ready, isTrue);
    expect(p.orderLabel, 'All days');
    expect(p.next, TripNextStep.ready);
    expect(p.nextLine, 'All 2 days are in order.');
  });

  test('during the trip, past days are not asked to be put in order', () {
    final started = sampleTrip(
        id: 't1', name: 'Kyoto', start: DateTime(2026, 12, 14), days: 3);
    final places = [
      _place('a', day: DateTime(2026, 12, 14)),
      _place('b', day: DateTime(2026, 12, 14)),
      _place('c', day: DateTime(2026, 12, 15)),
    ];
    final p = tripProgressOf(started, places, const {}, _now);
    expect(p.days, [DateTime(2026, 12, 15)]);
    expect(p.dayNumbers[DateTime(2026, 12, 15)], 2);
    expect(p.underway, isTrue);
    expect(p.next, TripNextStep.today);
  });

  test('a finished trip counts the places visited', () {
    final ended = sampleTrip(
        id: 't1', name: 'Seoul', start: DateTime(2026, 3, 2), days: 4);
    final places = [
      _place('a', day: DateTime(2026, 3, 2), done: true),
      _place('b', day: DateTime(2026, 3, 2)),
      _place('c', day: DateTime(2026, 3, 3), skipped: true),
      _place('d'), // never on a day: not planned
    ];
    final p = tripProgressOf(ended, places, const {}, _now);
    expect(p.next, TripNextStep.finished);
    expect(p.finishedLine, 'Finished · 2 of 3 visited');
  });

  group('the moment after an Optimize (boards UX-1b, UX-1c)', () {
    // Two days of two places each.
    final places = [
      _place('a', day: d(1)),
      _place('b', day: d(1)),
      _place('c', day: d(2)),
      _place('d', day: d(2)),
    ];

    test('every day in order: the ready sheet, and its tracker agrees', () {
      final p = tripProgressOf(
          trip,
          places,
          {
            dayPlanKey(d(1)): _routed(d(1), ['a', 'b']),
            dayPlanKey(d(2)): _routed(d(2), ['c', 'd']),
          },
          _now);
      expect(tripReadyMomentOf(p), TripReadyMoment.ready);
      expect(p.ready, isTrue);
    });

    test('a day optimized once but given a place since is not ready', () {
      // The old rule (every day optimized once) said READY here while the
      // tracker said Order 1/2, Ready: not yet.
      final p = tripProgressOf(
          trip,
          [...places, _place('e', day: d(2))],
          {
            dayPlanKey(d(1)): _routed(d(1), ['a', 'b']),
            dayPlanKey(d(2)): _routed(d(2), ['c', 'd']),
          },
          _now);
      expect(p.ready, isFalse);
      expect(tripReadyMomentOf(p), TripReadyMoment.almost);
      expect(p.firstUnordered, d(2));
    });

    test('two days left is neither', () {
      final p = tripProgressOf(trip, places, const {}, _now);
      expect(tripReadyMomentOf(p), isNull);
    });

    test('a place still to sort is neither', () {
      final p = tripProgressOf(
          trip,
          [...places, _place('e')],
          {
            dayPlanKey(d(1)): _routed(d(1), ['a', 'b']),
            dayPlanKey(d(2)): _routed(d(2), ['c', 'd']),
          },
          _now);
      expect(tripReadyMomentOf(p), isNull);
    });

    test('a single day left on a one-day trip is not "almost"', () {
      final p = tripProgressOf(trip,
          [_place('a', day: d(1)), _place('b', day: d(1))], const {}, _now);
      expect(tripReadyMomentOf(p), isNull);
    });

    test('an ended trip has no moment', () {
      final p = tripProgressOf(
          trip,
          places,
          {
            dayPlanKey(d(1)): _routed(d(1), ['a', 'b']),
            dayPlanKey(d(2)): _routed(d(2), ['c', 'd']),
          },
          DateTime(2027, 1, 5));
      expect(tripReadyMomentOf(p), isNull);
    });
  });

  group('the card block', () {
    Future<void> pump(WidgetTester tester, List<SavedLocation> places,
        Map<String, DayPlan> plans,
        {bool canEdit = true,
        DateTime? now,
        List<String>? log,
        GlobalKey? boundary}) {
      return pumpVoyza(
        tester,
        Padding(
          padding: const EdgeInsets.all(16),
          child: TripProgressBlock(
            trip: trip,
            canEdit: canEdit,
            now: now ?? _now,
            onAddPlace: () => log?.add('add'),
            onSortIntoDays: () => log?.add('sort'),
            onOptimizeDay: (day) => log?.add('optimize ${day.day}'),
            onOpenMap: () => log?.add('map'),
            onGo: (s) => log?.add('go ${s.id}'),
            onRecap: () => log?.add('recap'),
          ),
        ),
        theme: AppTheme.lightTheme,
        boundaryKey: boundary,
        overrides: [
          savedLocationsProvider.overrideWith((ref) => Stream.value(places)),
          dayPlansProvider.overrideWith((ref, id) => Stream.value(plans)),
        ],
      );
    }

    testWidgets('names the day to optimize and opens it', (tester) async {
      final log = <String>[];
      final boundary = GlobalKey();
      final places = [
        _place('a', day: d(1)),
        _place('b', day: d(1)),
        _place('c', day: d(2)),
        _place('d', day: d(2)),
        _place('e', day: d(3)),
        _place('f', day: d(3)),
      ];
      await pump(
          tester,
          places,
          {
            dayPlanKey(d(1)): _routed(d(1), ['a', 'b'])
          },
          log: log,
          boundary: boundary);
      await tester.pumpAndSettle();
      expect(find.text('2 of 3'), findsNothing);
      expect(find.text('1/3'), findsOneWidget);
      expect(find.text('Day 1'), findsOneWidget);
      expect(find.text('Day 2 has 2 places waiting to be put in order.'),
          findsOneWidget);
      await tester.tap(find.text('OPTIMIZE DAY 2'));
      expect(log, ['optimize 21']);
      await exportShot(tester, boundary, 'build/shots/trip_progress.png');
    });

    testWidgets('view-only members get the map, not Optimize', (tester) async {
      final log = <String>[];
      await pump(
          tester, [_place('a', day: d(1)), _place('b', day: d(1))], const {},
          canEdit: false, log: log);
      await tester.pumpAndSettle();
      expect(find.text('OPTIMIZE DAY 1'), findsNothing);
      await tester.tap(find.text('OPEN ON MAP'));
      expect(log, ['map']);
    });

    testWidgets('on a trip day the next stop comes with Go', (tester) async {
      final log = <String>[];
      final places = [
        _place('a', day: d(1), done: true),
        _place('b', day: d(1), addedMinute: 2),
        _place('c', day: d(1), addedMinute: 1),
      ];
      await pump(
          tester,
          places,
          {
            dayPlanKey(d(1)): _routed(d(1), ['a', 'b', 'c'])
          },
          now: DateTime(2026, 12, 20, 9),
          log: log);
      await tester.pumpAndSettle();
      expect(find.text('Next: Place b'), findsOneWidget);
      await tester.tap(find.text('GO'));
      expect(log, ['go b']);
    });

    testWidgets('a finished trip offers its recap', (tester) async {
      final log = <String>[];
      await pump(tester, [_place('a', day: d(1), done: true)], const {},
          now: DateTime(2027, 1, 5), log: log);
      await tester.pumpAndSettle();
      expect(find.text('Finished · 1 of 1 visited'), findsOneWidget);
      await tester.tap(find.text('RECAP'));
      expect(log, ['recap']);
    });
  });
}
