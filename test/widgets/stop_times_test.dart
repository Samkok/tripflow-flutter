import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/core/theme.dart';
import 'package:voyza/models/location_model.dart';
import 'package:voyza/models/saved_location.dart' show OpeningPeriod;
import 'package:voyza/providers/local_active_trip_provider.dart';
import 'package:voyza/providers/map_ui_state_provider.dart';
import 'package:voyza/providers/trip_collaborator_provider.dart';
import 'package:voyza/providers/trip_provider.dart';
import 'package:voyza/services/timing_simulation.dart';
import 'package:voyza/utils/leg_card_text.dart';
import 'package:voyza/utils/stop_times_text.dart';
import 'package:voyza/utils/trip_day_labels.dart';
import 'package:voyza/widgets/optimized_location_card.dart';
import 'package:voyza/widgets/stop_line.dart';

import '../helpers/fakes.dart';
import '../helpers/pump.dart';

// A Thursday in Kyoto (board App-09).
final _day = DateTime(DateTime.now().year + 1, 4, 15);
DateTime _at(int h, [int m = 0]) =>
    DateTime(_day.year, _day.month, _day.day, h, m);
String _clock(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// Open 9:00–16:00 every day.
LocationModel _temple({String id = 'k1', bool done = false}) => LocationModel(
      id: id,
      name: 'Tōfuku-ji',
      address: '',
      coordinates: const LatLng(34.976, 135.774),
      addedAt: DateTime(2026),
      scheduledDate: _day,
      tripId: 'kyoto',
      isDone: done,
      stayDuration: const Duration(minutes: 40),
      googleOpeningHours: [
        for (var d = 0; d < 7; d++)
          OpeningPeriod(
              openDay: d, openMinutes: 9 * 60, closeDay: d, closeMinutes: 960),
      ],
    );

StopTiming _timing(DateTime arrival, Duration stay,
        [List<TimingWarning> warnings = const []]) =>
    StopTiming(
      locationId: 'k1',
      arrival: arrival,
      departure: arrival.add(stay),
      warnings: warnings,
    );

void main() {
  group('the chip beside a stop', () {
    test('closing within an hour of leaving: "Closes 16:00" in yellow', () {
      final c = stopTimingChip(
        stop: _temple(),
        timing: _timing(_at(15), const Duration(minutes: 40)),
        clock: _clock,
      );
      expect(c?.label, 'Closes 16:00');
      expect(c?.tone, StopChipTone.warn);
    });

    test('closing long after you leave: no chip', () {
      expect(
          stopTimingChip(
            stop: _temple(),
            timing: _timing(_at(10), const Duration(minutes: 40)),
            clock: _clock,
          ),
          isNull);
    });

    test('a stay past closing, and a place closed on arrival, in red', () {
      final over = stopTimingChip(
        stop: _temple(),
        timing: _timing(_at(15, 40), const Duration(minutes: 40), const [
          TimingWarning(
              kind: WarningKind.willOverrunClose,
              message: '',
              overrun: Duration(minutes: 20)),
        ]),
        clock: _clock,
      );
      expect(over?.label, 'Closes 16:00');
      expect(over?.tone, StopChipTone.alert);
      final shut = stopTimingChip(
        stop: _temple(),
        timing: _timing(_at(16, 30), const Duration(minutes: 40), const [
          TimingWarning(
              kind: WarningKind.closedOnArrival,
              message: '',
              overrun: Duration(minutes: 30)),
        ]),
        clock: _clock,
      );
      expect(shut?.label, 'Closes 16:00');
      expect(shut?.tone, StopChipTone.alert);
    });

    test('a wait for opening in yellow; late for a held time in red', () {
      final wait = stopTimingChip(
        stop: _temple(),
        timing: _timing(_at(8, 30), const Duration(minutes: 40), const [
          TimingWarning(
              kind: WarningKind.notOpenYet,
              message: '',
              wait: Duration(minutes: 30)),
        ]),
        clock: _clock,
      );
      expect(wait?.label, 'Opens 09:00');
      expect(wait?.tone, StopChipTone.warn);
      final late = stopTimingChip(
        stop: _temple(),
        timing: _timing(_at(11), const Duration(minutes: 40), const [
          TimingWarning(
              kind: WarningKind.missesSetTime,
              message: '',
              overrun: Duration(minutes: 15)),
        ]),
        clock: _clock,
      );
      expect(late?.label, 'Late by 15 min');
    });

    test('closed all day says it once ("Might be closed" already does)', () {
      const closed = [
        TimingWarning(kind: WarningKind.closedAllDay, message: ''),
      ];
      final t = _timing(_at(11), const Duration(minutes: 40), closed);
      expect(stopTimingChip(stop: _temple(), timing: t, clock: _clock)?.label,
          'Closed this day');
      expect(
          stopTimingChip(
              stop: _temple(),
              timing: t,
              clock: _clock,
              closedAllDayShown: true),
          isNull);
    });
  });

  test('a leg on the list is one line', () {
    expect(
        legListLabel(
            mode: 'walk',
            rides: null,
            duration: const Duration(minutes: 20),
            metres: 1500),
        '20 MIN WALK');
    expect(
        legListLabel(
            mode: 'transit',
            rides: const [
              {'vehicleType': 'BUS', 'lineShort': '206'}
            ],
            duration: const Duration(minutes: 15),
            metres: 4000),
        'BUS 206 · 15 MIN');
    expect(
        legListLabel(
            mode: 'drive',
            rides: null,
            duration: const Duration(minutes: 65),
            metres: 30000),
        '1 H 5 MIN DRIVE');
    expect(
        legListLabel(mode: 'direct', rides: null, duration: null, metres: 168),
        'NO ROUTE · 168 M');
  });

  testWidgets('a done stop is grey with a tick (board App-11)', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.lightTheme,
      home: const Scaffold(
        body: Center(
          child: StopCircle(
              line: StopLine(color: Color(0xFF0B7A4B), routed: true),
              number: 1,
              done: true),
        ),
      ),
    ));
    final box = tester
        .widget<Container>(find.descendant(
            of: find.byType(StopCircle), matching: find.byType(Container)))
        .decoration as BoxDecoration;
    expect(box.color, kPastLineGrey);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
  });

  testWidgets('a stop with its times: arrival, "to" and the closing chip',
      (tester) async {
    await useMockPrefs();
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final trip = sampleTrip(id: 'kyoto', start: _day, days: 5);
    final container = await pumpVoyza(
      tester,
      SingleChildScrollView(
        child: OptimizedLocationCard(
          location: _temple(),
          number: 2,
          scrollController: scroll,
          sheetController: null,
          onLocationTap: null,
          tripId: 'kyoto',
          day: _day,
          labeler: DayLabeler.forTrip(trip),
          line: const StopLine(
              color: Color(0xFF0B7A4B), routed: true, inset: kStopTimeColumn),
          timing: _timing(_at(15), const Duration(minutes: 40)),
        ),
      ),
      theme: AppTheme.lightTheme,
      overrides: [
        tripProvider.overrideWith(
            (ref) => FakeTripNotifier(TripState(pinnedLocations: [_temple()]))),
        hasWriteAccessProvider.overrideWith((ref, id) async => true),
        localActiveTripIdProvider
            .overrideWith((ref) => FakeLocalActiveTripNotifier('kyoto')),
      ],
    );
    container.read(selectedDateProvider.notifier).state = _day;
    await tester.pumpAndSettle();

    final column = find.byKey(const ValueKey('stop-time-k1'));
    expect(column, findsOneWidget);
    expect(find.descendant(of: column, matching: find.textContaining('3:00')),
        findsOneWidget);
    expect(
        find.descendant(of: column, matching: find.textContaining('to 3:40')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('stop-time-chip-k1')), findsOneWidget);
    expect(find.textContaining('Closes 4:00'), findsOneWidget);
    // The column sits left of the line: the circle moved right by it.
    expect(tester.getTopLeft(find.byType(StopCircle)).dx,
        greaterThan(kStopTimeColumn));
  });
}
