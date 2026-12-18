import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/core/theme.dart';
import 'package:voyza/models/day_plan.dart';
import 'package:voyza/models/saved_location.dart';
import 'package:voyza/utils/trip_progress.dart';
import 'package:voyza/widgets/trip_ready_sheet.dart';

import '../helpers/fakes.dart';
import '../helpers/pump.dart';
import '../helpers/shots.dart';

SavedLocation _place(String id, DateTime day) => SavedLocation.fromJson({
      'id': id,
      'user_id': 'u1',
      'name': 'Place $id',
      'lat': 35.0,
      'lng': 135.7,
      'created_at': '2026-01-01T00:00:00.000Z',
      'fingerprint': 'fp$id',
      'trip_id': 't1',
      'scheduled_date': day.toIso8601String(),
    });

void main() {
  setUpAll(loadAppFonts);

  final trip = sampleTrip(
      id: 't1', name: 'Kyoto', start: DateTime(2026, 12, 20), days: 2);
  final d1 = DateTime(2026, 12, 20);
  final d2 = DateTime(2026, 12, 21);
  final progress = tripProgressOf(
    trip,
    [_place('a', d1), _place('b', d1), _place('c', d2), _place('d', d2)],
    {
      dayPlanKey(d1): DayPlan(
          tripId: 't1', day: d1, stopOrder: const ['a', 'b'], routed: true),
      dayPlanKey(d2): DayPlan(
          tripId: 't1', day: d2, stopOrder: const ['d', 'c'], routed: true),
    },
    DateTime(2026, 12, 15),
  );

  testWidgets('the trip-ready sheet: all four states done, three doors',
      (tester) async {
    expect(progress.ready, isTrue);
    final boundary = GlobalKey();
    TripReadyDoor? picked;
    await pumpVoyza(
      tester,
      Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () async {
              picked = await showTripReadySheet(context,
                  tripName: 'Kyoto',
                  progress: progress,
                  saved: const Duration(hours: 2, minutes: 10));
            },
            child: const Text('open'),
          ),
        ),
      ),
      theme: AppTheme.lightTheme,
      boundaryKey: boundary,
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('KYOTO IS READY'), findsOneWidget);
    expect(find.text('2 days · 4 places · 2 h 10 saved'), findsOneWidget);
    expect(find.text('All days'), findsOneWidget);
    expect(find.text('SHARE THE PLAN'), findsOneWidget);
    expect(find.text('PLAN TOGETHER'), findsOneWidget);
    expect(find.text('EXPORT'), findsOneWidget);
    await exportShot(tester, boundary, 'build/shots/trip_ready.png');

    await tester.tap(find.byKey(const ValueKey('ready-plan-together')));
    await tester.pumpAndSettle();
    expect(picked, TripReadyDoor.planTogether);
  });

  testWidgets('almost ready: names the day left, one tap to put it in order',
      (tester) async {
    // Day 2 was put in order, then got a third place.
    final almost = tripProgressOf(
      trip,
      [
        _place('a', d1),
        _place('b', d1),
        _place('c', d2),
        _place('d', d2),
        _place('e', d2),
      ],
      {
        dayPlanKey(d1): DayPlan(
            tripId: 't1', day: d1, stopOrder: const ['a', 'b'], routed: true),
        dayPlanKey(d2): DayPlan(
            tripId: 't1', day: d2, stopOrder: const ['d', 'c'], routed: true),
      },
      DateTime(2026, 12, 15),
    );
    expect(tripReadyMomentOf(almost), TripReadyMoment.almost);
    final boundary = GlobalKey();
    bool? go;
    await pumpVoyza(
      tester,
      Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () async {
              go = await showTripAlmostReadySheet(context,
                  progress: almost,
                  day: d2,
                  addedSince: true,
                  dated: true,
                  saved: const Duration(hours: 1, minutes: 2));
            },
            child: const Text('open'),
          ),
        ),
      ),
      theme: AppTheme.lightTheme,
      boundaryKey: boundary,
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('ALMOST READY'), findsOneWidget);
    expect(find.text('ONE DAY TO GO'), findsOneWidget);
    expect(find.text('1 of 2 days in order · 1 h 02 saved so far'),
        findsOneWidget);
    expect(find.text('DAY 2 · MONDAY'), findsOneWidget);
    expect(find.text('A place was added after it was put in order.'),
        findsOneWidget);
    expect(find.text('Not yet'), findsOneWidget); // the tracker agrees
    expect(find.text('SHARE THE PLAN'), findsNothing);
    await exportShot(tester, boundary, 'build/shots/trip_almost_ready.png');

    await tester.tap(find.text('PUT DAY 2 IN ORDER'));
    await tester.pumpAndSettle();
    expect(go, isTrue);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('LATER'));
    await tester.pumpAndSettle();
    expect(go, isFalse);
  });

  test('the quiet "almost" and why the day is left', () {
    expect(tripAlmostReadyToast(4),
        'One day to go: put Day 4 in order and your trip is ready.');
    expect(almostReadyReason(addedSince: false),
        'Its places are still in the order they were added.');
  });

  test('the quiet version is one line', () {
    expect(tripReadyToast('Kyoto'), 'Kyoto is ready: every day is in order.');
    expect(tripReadyToast(' '), 'Your trip is ready: every day is in order.');
  });
}
