import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/providers/map_ui_state_provider.dart';
import 'package:voyza/providers/trip_provider.dart';
import 'package:voyza/widgets/optimize_day_button.dart';

final _day = DateTime(2100, 1, 2);

Future<int Function()> _pump(WidgetTester tester,
    {required int stops,
    required bool routed,
    int joined = 0,
    bool generating = false}) async {
  var taps = 0;
  await tester.pumpWidget(ProviderScope(
    overrides: [
      selectedDateProvider.overrideWith((ref) => _day),
      isGeneratingRouteProvider.overrideWith((ref) => generating),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: OptimizeDayButton(
          day: _day,
          dayLabel: 'Day 2',
          stopCount: stops,
          routed: routed,
          joinedSince: joined,
          onPressed: () => taps++,
        ),
      ),
    ),
  ));
  return () => taps;
}

void main() {
  testWidgets('a day that is not a route gets the full Optimize button',
      (tester) async {
    final taps = await _pump(tester, stops: 3, routed: false);
    expect(find.byKey(const Key('optimize-day-button')), findsOneWidget);
    expect(find.text('Optimize Day 2'), findsOneWidget);
    expect(find.byKey(const Key('reoptimize-chip')), findsNothing);
    await tester.tap(find.text('Optimize Day 2'));
    expect(taps(), 1);
  });

  testWidgets('a routed day gets a quiet Re-optimize chip instead',
      (tester) async {
    final taps = await _pump(tester, stops: 3, routed: true);
    expect(find.byKey(const Key('optimize-day-button')), findsNothing);
    expect(find.byKey(const Key('reoptimize-chip')), findsOneWidget);
    expect(find.text('Re-optimize'), findsOneWidget);
    await tester.tap(find.text('Re-optimize'));
    expect(taps(), 1);
  });

  testWidgets('places added since the route are counted on the chip',
      (tester) async {
    await _pump(tester, stops: 4, routed: true, joined: 1);
    expect(find.text('Re-optimize · 1 new place'), findsOneWidget);
    await _pump(tester, stops: 5, routed: true, joined: 2);
    expect(find.text('Re-optimize · 2 new places'), findsOneWidget);
  });

  testWidgets('while it runs the chip says so and cannot be pressed again',
      (tester) async {
    final taps = await _pump(tester,
        stops: 3, routed: true, joined: 1, generating: true);
    expect(find.text('Optimizing…'), findsOneWidget);
    await tester.tap(find.text('Optimizing…'));
    expect(taps(), 0);
  });

  testWidgets('one place asks for a second, none shows nothing',
      (tester) async {
    await _pump(tester, stops: 1, routed: false);
    expect(find.text('Add 1 more place to optimize'), findsOneWidget);
    await _pump(tester, stops: 0, routed: true);
    expect(find.byType(InkWell), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
  });
}
