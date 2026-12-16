import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/core/lines.dart';
import 'package:voyza/core/theme.dart';
import 'package:voyza/models/location_model.dart';
import 'package:voyza/providers/local_active_trip_provider.dart';
import 'package:voyza/providers/map_ui_state_provider.dart';
import 'package:voyza/providers/trip_collaborator_provider.dart';
import 'package:voyza/providers/trip_provider.dart';
import 'package:voyza/utils/trip_day_labels.dart';
import 'package:voyza/widgets/optimize_day_button.dart';
import 'package:voyza/widgets/optimized_location_card.dart';
import 'package:voyza/widgets/stop_line.dart';

import '../helpers/fakes.dart';
import '../helpers/pump.dart';

const _red = Color(0xFFD7263D);
const _amber = Color(0xFFF2A900);

Future<void> _circle(WidgetTester tester, StopCircle circle) =>
    tester.pumpWidget(MaterialApp(
      theme: AppTheme.lightTheme,
      home: Scaffold(body: Center(child: circle)),
    ));

Color _ring(WidgetTester tester) {
  final box = tester
      .widget<Container>(find.descendant(
          of: find.byType(StopCircle), matching: find.byType(Container)))
      .decoration as BoxDecoration;
  return (box.border as Border).top.color;
}

final _past = DateTime(2020, 1, 1);
final _trip = sampleTrip(id: 't1', start: DateTime(2020, 1, 1), days: 3000);

LocationModel _loc({bool done = false, DateTime? doneAt}) => LocationModel(
      id: 'l1',
      name: 'Kiyomizu-dera',
      address: 'Higashiyama',
      coordinates: const LatLng(34.995, 135.785),
      addedAt: _past,
      scheduledDate: _past,
      tripId: 't1',
      isDone: done,
      doneAt: doneAt,
    );

void main() {
  group('the circle on a day line', () {
    testWidgets('a routed stop shows its number in a ring of the day colour',
        (tester) async {
      await _circle(
          tester,
          const StopCircle(
              line: StopLine(color: _red, routed: true), number: 3));
      expect(find.text('3'), findsOneWidget);
      expect(_ring(tester), _red);
    });

    testWidgets('before Optimize the ring is pale and empty', (tester) async {
      await _circle(
          tester,
          const StopCircle(
              line: StopLine(color: _red, routed: false), number: 3));
      expect(find.text('3'), findsNothing);
      expect(_ring(tester), _red.withValues(alpha: 0.42));
    });

    testWidgets('the start shows a flag, a done stop a tick', (tester) async {
      await _circle(
          tester,
          const StopCircle(
              line: StopLine(color: _red, routed: true), number: 0));
      expect(find.byIcon(Icons.flag_rounded), findsOneWidget);
      await _circle(
          tester,
          const StopCircle(
              line: StopLine(color: _red, routed: true),
              number: 2,
              done: true));
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
      expect(find.text('2'), findsNothing);
    });
  });

  test('the line is solid and full once routed, dashed and pale before', () {
    const routed = StopLine(color: _red, routed: true);
    const loose = StopLine(color: _red, routed: false);
    expect(routed.lineColor, _red);
    expect(loose.lineColor, _red.withValues(alpha: 0.42));
    expect(
        const StopLinePainter(routed)
            .shouldRepaint(const StopLinePainter(loose)),
        isTrue);
  });

  testWidgets('a stop on its line: name in capitals, number in the circle',
      (tester) async {
    await useMockPrefs();
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final container = await pumpVoyza(
      tester,
      SingleChildScrollView(
        child: OptimizedLocationCard(
          location: _loc(),
          number: 2,
          scrollController: scroll,
          sheetController: null,
          onLocationTap: null,
          tripId: 't1',
          day: DateTime.now(),
          labeler: DayLabeler.forTrip(_trip),
          line: const StopLine(color: _red, routed: true),
        ),
      ),
      theme: AppTheme.lightTheme,
      overrides: [
        tripProvider.overrideWith(
            (ref) => FakeTripNotifier(TripState(pinnedLocations: [_loc()]))),
        hasWriteAccessProvider.overrideWith((ref, id) async => true),
        localActiveTripIdProvider
            .overrideWith((ref) => FakeLocalActiveTripNotifier('t1')),
      ],
    );
    container.read(selectedDateProvider.notifier).state = DateTime.now();
    await container.read(hasWriteAccessProvider('t1').future);
    await tester.pumpAndSettle();

    expect(find.text('KIYOMIZU-DERA'), findsOneWidget);
    expect(find.text('2. Kiyomizu-dera', findRichText: true), findsNothing);
    expect(
        find.descendant(of: find.byType(StopCircle), matching: find.text('2')),
        findsOneWidget);
    // A lean row (boards App-06 / App-09): what it is and how long you
    // stay; the buttons live in the place sheet's ⋯.
    expect(find.byKey(const ValueKey('stop-line-l1')), findsOneWidget);
    expect(find.text('Done'), findsNothing);
    expect(find.text('Options'), findsNothing);
  });

  testWidgets('a visited stop says when: "Visited 09:34" (board App-11)',
      (tester) async {
    await useMockPrefs();
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final visited = _loc(
        done: true,
        doneAt: DateTime(_past.year, _past.month, _past.day, 9, 34));
    await pumpVoyza(
      tester,
      MediaQuery(
        data: const MediaQueryData(alwaysUse24HourFormat: true),
        child: SingleChildScrollView(
          child: OptimizedLocationCard(
            location: visited,
            number: -2,
            scrollController: scroll,
            sheetController: null,
            onLocationTap: null,
            tripId: 't1',
            day: _past,
            labeler: DayLabeler.forTrip(_trip),
            line: const StopLine(color: _red, routed: true),
          ),
        ),
      ),
      theme: AppTheme.lightTheme,
      overrides: [
        tripProvider.overrideWith(
            (ref) => FakeTripNotifier(TripState(pinnedLocations: [visited]))),
        hasWriteAccessProvider.overrideWith((ref, id) async => true),
        localActiveTripIdProvider
            .overrideWith((ref) => FakeLocalActiveTripNotifier('t1')),
      ],
    );
    await tester.pumpAndSettle();
    final line =
        tester.widget<Text>(find.byKey(const ValueKey('stop-line-l1')));
    expect(line.data, 'Visited 09:34');
  });

  group('Optimize in the day colour', () {
    Future<void> pump(WidgetTester tester, Color color,
        {bool routed = false, int joined = 0}) {
      final day = DateTime(2100, 1, 2);
      return tester.pumpWidget(ProviderScope(
        overrides: [
          selectedDateProvider.overrideWith((ref) => day),
          isGeneratingRouteProvider.overrideWith((ref) => false),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: OptimizeDayButton(
              day: day,
              dayLabel: 'Day 2',
              stopCount: 3,
              routed: routed,
              joinedSince: joined,
              onPressed: () {},
              color: color,
            ),
          ),
        ),
      ));
    }

    testWidgets('the button is filled with the day colour, label to match',
        (tester) async {
      await pump(tester, _red);
      final button = tester.widget<ButtonStyleButton>(
          find.byKey(const Key('optimize-day-button')));
      expect(button.style!.backgroundColor!.resolve({}), _red);
      final label = tester.widget<Text>(find.text('OPTIMIZE DAY 2'));
      expect(label.style!.color, Colors.white);

      await pump(tester, _amber);
      final amberLabel = tester.widget<Text>(find.text('OPTIMIZE DAY 2'));
      expect(amberLabel.style!.color, LinesPalette.light.onDay(_amber));
    });

    testWidgets('the chip is quiet until places join, then takes the colour',
        (tester) async {
      await pump(tester, _red, routed: true);
      Material chip() =>
          tester.widget<Material>(find.byKey(const Key('reoptimize-chip')));
      expect(chip().color, Colors.transparent);
      await pump(tester, _red, routed: true, joined: 1);
      expect(chip().color, _red);
      expect(find.text('RE-OPTIMIZE · 1 NEW PLACE'), findsOneWidget);
    });
  });
}
