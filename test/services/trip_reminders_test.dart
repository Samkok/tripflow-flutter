import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/models/day_plan.dart';
import 'package:voyza/models/saved_location.dart';
import 'package:voyza/services/trip_reminders.dart';
import 'package:voyza/utils/trip_dates.dart';
import 'package:voyza/widgets/reminders_sheet.dart';

import '../helpers/fakes.dart';

// Seoul, 15-17 Dec 2026: two stops on day 1, three on day 2 (one skipped,
// one done), none on day 3.
final _seoul =
    sampleTrip(id: 'seoul', name: 'Seoul', start: DateTime(2026, 12, 15));

SavedLocation _stop(
  String id,
  String name,
  DateTime day, {
  int addedMinute = 0,
  bool skipped = false,
  bool done = false,
  String tripId = 'seoul',
}) =>
    SavedLocation(
      id: id,
      userId: 'u1',
      fingerprint: id,
      name: name,
      lat: 37.57,
      lng: 126.98,
      isSkipped: skipped,
      isDone: done,
      stayDuration: 1800,
      createdAt: DateTime(2026, 12, 1, 9, addedMinute),
      tripId: tripId,
      scheduledDate: day,
    );

final _places = [
  _stop('bukchon', 'Bukchon Hanok Village', DateTime(2026, 12, 15)),
  _stop('deoksu', 'Deoksugung Palace', DateTime(2026, 12, 15), addedMinute: 5),
  _stop('gyeong', 'Gyeongbokgung Palace', DateTime(2026, 12, 16)),
  _stop('insa', 'Insadong', DateTime(2026, 12, 16), skipped: true),
  _stop('tower', 'N Seoul Tower', DateTime(2026, 12, 16), done: true),
];

void main() {
  group('what is scheduled', () {
    test('one reminder per day with stops to go, at 8:00', () {
      final r =
          remindersForTrip(_seoul, _places, now: DateTime(2026, 12, 14, 20));
      expect(r.map((x) => x.title), ['Seoul · Day 1', 'Seoul · Day 2']);
      expect(r.first.at, DateTime(2026, 12, 15, 8));
      expect(
          r.first.body, '2 stops today, starting with Bukchon Hanok Village.');
      // Skipped and done stops don't count; one left is named.
      expect(r.last.body, 'Today: Gyeongbokgung Palace.');
      // Day 3 has nothing: no reminder.
      expect(r.length, 2);
    });

    test('a morning already passed is not scheduled', () {
      final r = remindersForTrip(_seoul, _places,
          now: DateTime(2026, 12, 15, 22, 30));
      expect(r.map((x) => x.title), ['Seoul · Day 2']);
      expect(
          remindersForTrip(_seoul, _places, now: DateTime(2026, 12, 15, 7, 59))
              .first
              .title,
          'Seoul · Day 1');
    });

    test("the day's saved order names its real first stop", () {
      final plan = DayPlan(
        tripId: 'seoul',
        day: DateTime(2026, 12, 15),
        stopOrder: const ['deoksu', 'bukchon'],
        routed: true,
      );
      final r = remindersForTrip(_seoul, _places,
          now: DateTime(2026, 12, 14),
          plans: {dayPlanKey(DateTime(2026, 12, 15)): plan});
      expect(r.first.body, '2 stops today, starting with Deoksugung Palace.');
    });

    test('no dates, no reminders; the offer needs a morning ahead', () {
      final undated =
          sampleTrip(id: 'seoul', name: 'Seoul', start: tripDatesTbdAnchor);
      expect(undated.isUndated, isTrue);
      expect(remindersForTrip(undated, _places, now: DateTime(2026, 12, 1)),
          isEmpty);
      expect(
          tripRemindersWorthOffering(undated, DateTime(2026, 12, 1)), isFalse);
      expect(tripRemindersWorthOffering(_seoul, DateTime(2026, 12, 17, 7)),
          isTrue);
      expect(tripRemindersWorthOffering(_seoul, DateTime(2026, 12, 17, 9)),
          isFalse);
    });

    test('only trips with them on, nearest first, at most 30', () {
      final long = sampleTrip(
          id: 'long', name: 'Japan', start: DateTime(2027, 1, 1), days: 40);
      final daily = [
        for (var i = 0; i < 40; i++)
          _stop('j$i', 'Stop $i', DateTime(2027, 1, 1 + i), tripId: 'long'),
      ];
      final both = remindersToSchedule(
        trips: [long, _seoul],
        onTripIds: {'seoul', 'long'},
        places: [..._places, ...daily],
        now: DateTime(2026, 12, 14),
      );
      expect(both.length, maxTripReminders);
      expect(both.first.title, 'Seoul · Day 1');
      expect(both[2].title, 'Japan · Day 1');
      final seoulOff = remindersToSchedule(
        trips: [long, _seoul],
        onTripIds: {'long'},
        places: [..._places, ...daily],
        now: DateTime(2026, 12, 14),
      );
      expect(seoulOff.any((r) => r.tripId == 'seoul'), isFalse);
    });

    test('a reminder keeps its number', () {
      final day = DateTime(2026, 12, 16);
      expect(tripReminderId('seoul', day), tripReminderId('seoul', day));
      expect(tripReminderId('seoul', day),
          isNot(tripReminderId('seoul', DateTime(2026, 12, 17))));
      expect(tripReminderId('seoul', day), greaterThanOrEqualTo(0));
      expect(tripReminderId('seoul', day), lessThan(1 << 31));
    });
  });

  group('a tap opens what it talks about', () {
    test("a reminder: the trip on its day", () {
      final r =
          remindersForTrip(_seoul, _places, now: DateTime(2026, 12, 15, 22))
              .single;
      final t = notificationOpenTarget(_decode(r.payload));
      expect(t?.tripId, 'seoul');
      expect(t?.day, DateTime(2026, 12, 16));
      expect(t?.locationId, isNull);
    });

    test("the server's day-of nudge: its day; other nudges: the trip", () {
      expect(
          notificationOpenTarget({
            'type': 'trip_nudge',
            'trip_id': 'seoul',
            'stage': 'day_of:2026-12-16',
          })?.day,
          DateTime(2026, 12, 16));
      final pre = notificationOpenTarget(
          {'type': 'trip_nudge', 'trip_id': 'seoul', 'stage': 'pre_trip'});
      expect(pre?.tripId, 'seoul');
      expect(pre?.day, isNull);
    });

    test('pushes about a place still open the place; others open nothing', () {
      final t = notificationOpenTarget({
        'type': 'location_added',
        'trip_id': 'seoul',
        'location_id': 'bukchon',
      });
      expect(t?.locationId, 'bukchon');
      expect(notificationOpenTarget({'type': 'promo', 'trip_id': 'seoul'}),
          isNull);
      expect(notificationOpenTarget({'type': 'trip_reminder'}), isNull);
    });
  });

  testWidgets('the offer shows the first reminder and answers', (tester) async {
    final preview =
        remindersForTrip(_seoul, _places, now: DateTime(2026, 12, 15, 22))
            .first;
    bool? answer;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async => answer = await showRemindersOfferSheet(
                  context,
                  trip: _seoul,
                  preview: preview),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Remind me on the morning of each day?'), findsOneWidget);
    expect(find.text('Seoul · Day 2'), findsOneWidget);
    expect(find.text('Today: Gyeongbokgung Palace.'), findsOneWidget);
    expect(find.text('16 Dec, 8:00'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('reminders-no')));
    await tester.pumpAndSettle();
    expect(answer, isFalse);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reminders-yes')));
    await tester.pumpAndSettle();
    expect(answer, isTrue);
  });
}

Map<String, dynamic> _decode(String payload) =>
    Map<String, dynamic>.from(jsonDecode(payload) as Map);
