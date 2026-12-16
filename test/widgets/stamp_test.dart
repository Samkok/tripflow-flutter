import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/models/location_model.dart';
import 'package:voyza/models/saved_location.dart' show OpeningPeriod;
import 'package:voyza/providers/all_days_route_provider.dart';
import 'package:voyza/providers/local_active_trip_provider.dart';
import 'package:voyza/providers/trip_collaborator_provider.dart';
import 'package:voyza/providers/trip_listener_provider.dart';
import 'package:voyza/providers/trip_provider.dart';
import 'package:voyza/providers/user_trip_provider.dart';
import 'package:voyza/utils/next_stop.dart';
import 'package:voyza/utils/trip_dates.dart';
import 'package:voyza/utils/trip_day_labels.dart';
import 'package:voyza/widgets/optimized_location_card.dart';
import 'package:voyza/widgets/stamp_sheet.dart';
import 'package:voyza/widgets/stop_line.dart';

import '../helpers/fakes.dart';
import '../helpers/pump.dart';

// Kyoto, Gion: Kōdai-ji, Kennin-ji, Yasaka.
const _kodaiji = LatLng(35.0006, 135.7810);
const _kenninji = LatLng(35.0007, 135.7735);
const _yasaka = LatLng(35.0037, 135.7788);

final _now = DateTime.now();
final _today = DateTime(_now.year, _now.month, _now.day);
final _trip = sampleTrip(
    id: 't1', name: 'Kyoto', start: _today.subtract(const Duration(days: 1)));

LocationModel _stop(String id, String name, LatLng at,
        {bool done = false, List<OpeningPeriod>? hours}) =>
    LocationModel(
      id: id,
      name: name,
      address: '',
      coordinates: at,
      addedAt: _today,
      scheduledDate: _today,
      tripId: 't1',
      isDone: done,
      googleOpeningHours: hours,
    );

/// Records Done instead of writing it.
class _DoneRecorder extends FakeTripNotifier {
  _DoneRecorder(super.state);

  final marked = <String>[];
  final sources = <String>[];

  @override
  Future<void> markLocationsAsDone(Set<String> locationIds,
      {String source = 'card'}) async {
    marked.addAll(locationIds);
    sources.add(source);
  }
}

void main() {
  group('words', () {
    test('the stamp counts the day', () {
      expect(stampCountLine(3, 5), '3 of 5 today. Two more to go.');
      expect(stampCountLine(4, 5), '4 of 5 today. One more to go.');
      expect(stampCountLine(5, 5), "5 of 5 today. That's the day.");
      expect(stampCountLine(1, 14), '1 of 14 today. 13 more to go.');
    });

    test('how far: minutes on foot, km past an hour', () {
      expect(awayLabel(_yasaka, _kodaiji), '6 min away');
      expect(awayLabel(_yasaka, _yasaka), '1 min away');
      expect(
          awayLabel(_yasaka, const LatLng(35.0487, 135.7788)), '5.0 km away');
      expect(awayLabel(_yasaka, const LatLng(35.1, 135.7788)), '11 km away');
    });

    test('leg time by mode', () {
      expect(legTimeText('walk', const Duration(minutes: 13)), '13 min walk');
      expect(legTimeText('transit', const Duration(minutes: 10)),
          '10 min by transit');
      expect(legTimeText('drive', const Duration(minutes: 75)),
          '1 h 15 min drive');
      expect(
          legTimeText('bicycle', const Duration(seconds: 20)), '1 min by bike');
    });

    test('open until, for the period holding now', () {
      // Monday 15 April 2024 11:47; Google's Monday is 1.
      final now = DateTime(2024, 4, 15, 11, 47);
      const day = OpeningPeriod(
          openDay: 1,
          openMinutes: 9 * 60,
          closeDay: 1,
          closeMinutes: 17 * 60 + 30);
      expect(openUntilOn(const [day], now), 'open until 17:30');
      expect(openUntilOn(null, now), isNull);
      expect(
          openUntilOn(const [OpeningPeriod(openDay: 0, openMinutes: 0)], now),
          'open 24 hours');
      expect(
          openUntilOn(const [
            OpeningPeriod(
                openDay: 2, openMinutes: 600, closeDay: 2, closeMinutes: 900)
          ], now),
          'might be closed today');
      expect(
          openUntilOn(const [
            OpeningPeriod(
                openDay: 1,
                openMinutes: 13 * 60,
                closeDay: 1,
                closeMinutes: 18 * 60)
          ], now),
          'opens 13:00, until 18:00');
      expect(
          openUntilOn(const [
            OpeningPeriod(
                openDay: 1,
                openMinutes: 7 * 60,
                closeDay: 1,
                closeMinutes: 10 * 60)
          ], now),
          'closed for today');
    });

    test('a trip is under way from its first day to its last', () {
      final days = [
        DateTime(2026, 4, 14),
        DateTime(2026, 4, 15),
        DateTime(2026, 4, 16),
      ];
      expect(tripUnderWay(days, DateTime(2026, 4, 14, 8)), isTrue,
          reason: 'day 1 counts (it used to wait for day 2)');
      expect(tripUnderWay(days, DateTime(2026, 4, 16, 23)), isTrue);
      expect(tripUnderWay(days, DateTime(2026, 4, 13, 23)), isFalse);
      expect(tripUnderWay(days, DateTime(2026, 4, 17)), isFalse);
      expect(tripUnderWay(const [], DateTime(2026, 4, 14)), isFalse);
    });

    test("the map's day follows its trip when the dates are set", () {
      final anchor = DateTime(2100, 1, 1);
      final end = DateTime(2100, 1, 3);
      final start = DateTime(2026, 12, 15);
      expect(dayAfterTripShift(anchor, anchor, end, start), start);
      expect(dayAfterTripShift(DateTime(2100, 1, 2, 9), anchor, end, start),
          DateTime(2026, 12, 16));
      expect(
          dayAfterTripShift(DateTime(2026, 12, 1), anchor, end, start), isNull,
          reason: 'a day outside the trip stays where it is');
    });
  });

  group('stamp page', () {
    Future<void> pumpStamp(WidgetTester tester,
        {LocationModel? next, required List<bool> dots}) async {
      await useMockPrefs();
      await pumpVoyza(
        tester,
        StampPage(
          run: DayRun(
            tripName: 'Kyoto',
            dayNumber: 2,
            color: Colors.blue,
            stops: const [],
            legs: {
              if (next != null)
                next.id: const PlannedLeg(
                    fromId: 'k', mode: 'walk', time: Duration(minutes: 13)),
            },
          ),
          stamped: _stop('k', 'Kōdai-ji', _kodaiji),
          at: DateTime(2024, 4, 15, 11, 49),
          done: dots.where((d) => d).length,
          total: dots.length,
          dots: dots,
          next: next,
        ),
        scaffold: false,
      );
      await tester.pump(const Duration(milliseconds: 600));
    }

    testWidgets('the count, the stamp, the next stop and Go', (tester) async {
      await pumpStamp(tester,
          next: _stop('n', 'Kennin-ji', _kenninji, hours: const [
            OpeningPeriod(
                openDay: 1, openMinutes: 600, closeDay: 1, closeMinutes: 990)
          ]),
          dots: [true, true, true, false, false]);
      expect(find.text('Stamped'), findsOneWidget);
      expect(find.text('3 of 5 today. Two more to go.'), findsOneWidget);
      expect(find.text('KŌDAI-JI'), findsOneWidget);
      expect(find.text('KYOTO · DAY 2'), findsOneWidget);
      expect(find.byKey(const ValueKey('stamp-dots')), findsOneWidget);
      expect(find.text('Kennin-ji'), findsOneWidget);
      expect(find.text('13 min walk · open until 16:30'), findsOneWidget);
      expect(find.text('Go to Kennin-ji'), findsOneWidget);
    });

    testWidgets('the last stop of the day: no Go, the day is done',
        (tester) async {
      await pumpStamp(tester, dots: [true, true]);
      expect(find.text("2 of 2 today. That's the day."), findsOneWidget);
      expect(find.text('Every stop for today is done.'), findsOneWidget);
      expect(find.byKey(const ValueKey('stamp-go')), findsNothing);
    });
  });

  group("I'm here on the next stop", () {
    Future<_DoneRecorder> pumpCard(WidgetTester tester) async {
      await useMockPrefs();
      final day = [
        _stop('y', 'Yasaka', _yasaka, done: true),
        _stop('k', 'Kōdai-ji', _kodaiji),
        _stop('n', 'Kennin-ji', _kenninji),
      ];
      final notifier = _DoneRecorder(
          TripState(pinnedLocations: day, currentLocation: _yasaka));
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      final container = await pumpVoyza(
        tester,
        SingleChildScrollView(
          child: OptimizedLocationCard(
            location: day[1],
            number: 2,
            scrollController: scroll,
            sheetController: null,
            onLocationTap: null,
            tripId: 't1',
            day: _today,
            labeler: DayLabeler.forTrip(_trip),
            siblings: day,
            line: const StopLine(color: Colors.blue, routed: true),
            isNextStop: true,
          ),
        ),
        overrides: [
          tripProvider.overrideWith((ref) => notifier),
          hasWriteAccessProvider.overrideWith((ref, id) async => true),
          localActiveTripIdProvider
              .overrideWith((ref) => FakeLocalActiveTripNotifier('t1')),
          realtimeActiveTripProvider.overrideWith((ref) => Stream.value(_trip)),
          userTripsProvider.overrideWith((ref) async => [_trip]),
          tripDayColorsProvider.overrideWith((ref) => const {}),
        ],
      );
      await container.read(hasWriteAccessProvider('t1').future);
      await container.read(userTripsProvider.future);
      await tester.pumpAndSettle();
      return notifier;
    }

    testWidgets('framed as the next stop, with how far it is', (tester) async {
      await pumpCard(tester);
      expect(find.byKey(const ValueKey('next_stop_k')), findsOneWidget);
      expect(find.text('NEXT STOP'), findsOneWidget);
      expect(find.text('6 MIN AWAY'), findsOneWidget);
      // In capitals on the day's line (board App-11).
      expect(find.text("I'M HERE"), findsOneWidget);
      expect(find.text('GO'), findsOneWidget);
      expect(find.text('Done'), findsNothing);
      expect(find.byIcon(Icons.map_rounded), findsNothing,
          reason: 'the next stop keeps to its buttons');
    });

    testWidgets('marks it and a stamp lands with the next stop',
        (tester) async {
      final notifier = await pumpCard(tester);
      await tester.tap(find.text("I'M HERE"));
      await tester.pumpAndSettle();
      expect(notifier.marked, ['k']);
      expect(notifier.sources, ['here']);
      expect(find.text('2 of 3 today. One more to go.'), findsOneWidget);
      expect(find.text('KŌDAI-JI'), findsOneWidget);
      expect(find.text('Go to Kennin-ji'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('stamp-close')));
      await tester.pumpAndSettle();
      expect(find.text('Stamped'), findsNothing);
    });
  });
}
