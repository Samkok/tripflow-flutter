import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/utils/transit_line_style.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/core/theme.dart';
import 'package:voyza/models/location_model.dart';
import 'package:voyza/widgets/leg_rail.dart';
import 'package:voyza/widgets/stop_line.dart';

/// The plan list's line badge is filled with the line's own colour. Its
/// label was always white, so a yellow line (Hong Kong's N11) showed a
/// blank yellow box. These tests read the label's colour off the widget.
void main() {
  LocationModel place(String id) => LocationModel(
        id: id,
        name: id,
        address: '',
        coordinates: const LatLng(22.28, 114.18),
        addedAt: DateTime(2026),
      );

  /// A walk → ride → walk transit leg whose ride is [ride].
  Widget rail(Map<String, dynamic> ride, {Map<String, dynamic>? fare}) {
    return ProviderScope(
      child: MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: LegRail(
            legIndex: 0,
            from: place('a'),
            to: place('b'),
            legData: {
              'mode': 'transit',
              'distance': 3700.0,
              'duration': const Duration(minutes: 18),
              if (fare != null) 'fare': fare,
              'transitSteps': [
                const {'mode': 'WALK', 'durationSeconds': 180},
                {'mode': 'TRANSIT', 'durationSeconds': 660, ...ride},
                const {'mode': 'WALK', 'durationSeconds': 240},
              ],
            },
          ),
        ),
      ),
    );
  }

  Color? labelColor(WidgetTester tester, String label) =>
      tester.widget<Text>(find.text(label)).style?.color;

  testWidgets('a yellow line is labelled in black', (tester) async {
    await tester.pumpWidget(rail({'lineShort': 'N11', 'lineColor': '#e9f10c'}));
    expect(labelColor(tester, 'N11'), Colors.black);
  });

  testWidgets('a red line is still labelled in white', (tester) async {
    await tester
        .pumpWidget(rail({'lineShort': 'N619', 'lineColor': '#e60012'}));
    expect(labelColor(tester, 'N619'), Colors.white);
  });

  testWidgets("the feed's navy is kept on a yellow line", (tester) async {
    await tester.pumpWidget(rail({
      'lineShort': 'Circle',
      'lineColor': '#ffd300',
      'lineTextColor': '#113b92',
    }));
    expect(labelColor(tester, 'Circle'), const Color(0xFF113B92));
  });

  testWidgets('black from a blank feed does not darken a red line',
      (tester) async {
    await tester.pumpWidget(rail({
      'lineShort': 'N680',
      'lineColor': '#e60012',
      'lineTextColor': '#000000',
    }));
    expect(labelColor(tester, 'N680'), Colors.white);
  });

  testWidgets('a line with no colour sits on the shared transit blue, in white',
      (tester) async {
    // The same blue the map line and the chip badge fall back to — one
    // colour for one ride, wherever it is drawn.
    await tester.pumpWidget(rail({'lineShort': '87'}));
    expect(labelColor(tester, '87'), Colors.white);
    final box = tester.widget<Container>(find
        .ancestor(of: find.text('87'), matching: find.byType(Container))
        .first);
    expect((box.decoration as BoxDecoration).color, defaultTransitLineColor);
  });

  testWidgets('a priced leg closes its stack with the fare', (tester) async {
    await tester.pumpWidget(
        rail({'lineShort': '87'}, fare: {'currency': 'HKD', 'amount': 6.5}));
    expect(find.text('HK\$6.50'), findsOneWidget);
  });

  testWidgets('an unpriced leg shows no fare row', (tester) async {
    await tester.pumpWidget(rail({'lineShort': '87'}));
    expect(find.textContaining('HK\$'), findsNothing);
  });

  group('on the day\'s line', () {
    final leave = DateTime(2027, 3, 1, 9, 30);

    Widget linesRail({required String departs, DateTime? leaveAt}) =>
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: LegRail(
                legIndex: 0,
                from: place('a'),
                to: place('b'),
                line: const StopLine(color: Colors.red, routed: true),
                leaveAt: leaveAt,
                legData: {
                  'mode': 'transit',
                  'distance': 3700.0,
                  'duration': const Duration(minutes: 18),
                  'fare': const {'currency': 'EUR', 'amount': 1.8},
                  'transit': [
                    {
                      'lineShort': '206',
                      'vehicleType': 'BUS',
                      'departureTime': departs,
                      'headwaySeconds': 480,
                    },
                  ],
                  'transitSteps': const [
                    {'mode': 'WALK', 'durationSeconds': 180},
                    {
                      'mode': 'TRANSIT',
                      'durationSeconds': 660,
                      'lineShort': '206',
                    },
                    {'mode': 'WALK', 'durationSeconds': 240},
                  ],
                },
              ),
            ),
          ),
        );

    testWidgets('keeps each step, the departure and the fare', (tester) async {
      await tester.pumpWidget(linesRail(
          departs: DateTime(2027, 3, 1, 9, 36).toIso8601String(),
          leaveAt: leave));
      expect(find.text('BUS 206 · 18 MIN'), findsOneWidget);
      expect(find.byKey(const ValueKey('leg-steps-a-b')), findsOneWidget);
      expect(find.text('3 min'), findsOneWidget);
      expect(find.text('206'), findsOneWidget);
      expect(find.text('4 min'), findsOneWidget);
      final line = tester
          .widget<Text>(find.byKey(const ValueKey('leg-departs-a-b')))
          .data!;
      expect(line, startsWith('Departs 9:36'));
      expect(line, endsWith('€1.80'));
    });

    testWidgets('a departure before the plan leaves gives way to how often',
        (tester) async {
      await tester.pumpWidget(linesRail(
          departs: DateTime(2027, 3, 1, 9, 14).toIso8601String(),
          leaveAt: leave));
      final line = tester
          .widget<Text>(find.byKey(const ValueKey('leg-departs-a-b')))
          .data!;
      expect(line, 'Every 8 min · €1.80');
    });
  });
}
