import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/core/theme.dart';
import 'package:voyza/providers/all_days_route_provider.dart';
import 'package:voyza/utils/day_visibility.dart';
import 'package:voyza/widgets/day_legend.dart';

/// The day key (board App-21) lives in the map's top chrome, in flow under
/// the search column: a Positioned key painted past the chrome's box but
/// could not be tapped there. These tests build the same shape of tree.
void main() {
  final days = [for (var i = 0; i < 8; i++) DateTime(2026, 10, 5 + i)];

  ProviderContainer container() => ProviderContainer(overrides: [
        allDaysModeProvider.overrideWith((ref) => true),
        tripDayLegendProvider.overrideWith((ref) {
          final hidden =
              effectiveHiddenDays(ref.watch(hiddenTripDaysProvider), days);
          return [
            for (var i = 0; i < days.length; i++)
              DayLegendEntry(
                day: days[i],
                number: i + 1,
                color: kDayRouteColors[i],
                label: 'Day ${i + 1}',
                // Day 8 is empty.
                stops: i == 7 ? 0 : 3,
                visible: i != 7 && !hidden.contains(days[i]),
              ),
          ];
        }),
      ]);

  /// The chrome as the map screen lays it out: a short Stack (the chip +
  /// refresh column stands in as a 106 px box) with the legend beside it.
  Widget chrome(ProviderContainer c, {required bool inFlow}) {
    return UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Stack(
            children: [
              Positioned(
                top: 50,
                left: 16,
                right: 16,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        const SizedBox(height: 106, width: double.infinity),
                        if (inFlow)
                          const DayLegend()
                        else
                          const Positioned(left: 0, top: 0, child: DayLegend()),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Finder chip(int n) => find.byKey(ValueKey('day-key-$n'));

  testWidgets('every chip is a switch, the last one included', (tester) async {
    final c = container();
    addTearDown(c.dispose);
    await tester.pumpWidget(chrome(c, inFlow: true));

    // "[7] 3": the day's square and its count.
    expect(
        find.descendant(of: chip(7), matching: find.text('7')), findsOneWidget);
    expect(
        find.descendant(of: chip(7), matching: find.text('3')), findsOneWidget);

    await tester.tap(chip(7));
    await tester.pump();
    expect(c.read(hiddenTripDaysProvider), {days[6]});

    // Tapping it again shows it.
    await tester.tap(chip(7));
    await tester.pump();
    expect(c.read(hiddenTripDaysProvider), isEmpty);
  });

  testWidgets('an empty day shows 0 and is not a switch', (tester) async {
    final c = container();
    addTearDown(c.dispose);
    await tester.pumpWidget(chrome(c, inFlow: true));

    expect(
        find.descendant(of: chip(8), matching: find.text('0')), findsOneWidget);
    await tester.tap(chip(8));
    await tester.pump();
    expect(c.read(hiddenTripDaysProvider), isEmpty);
  });

  testWidgets('holding a chip shows only that day; SHOW ALL restores',
      (tester) async {
    final c = container();
    addTearDown(c.dispose);
    await tester.pumpWidget(chrome(c, inFlow: true));
    expect(find.text('SHOW ALL'), findsNothing);

    await tester.longPress(chip(6));
    await tester.pump();
    expect(c.read(hiddenTripDaysProvider), {...days.take(7)}..remove(days[5]));
    expect(find.text('SHOW ALL'), findsOneWidget);

    await tester.tap(find.text('SHOW ALL'));
    await tester.pump();
    expect(c.read(hiddenTripDaysProvider), isEmpty);
    expect(find.text('SHOW ALL'), findsNothing);
  });

  testWidgets('the last visible day cannot be hidden — it shows all instead',
      (tester) async {
    final c = container();
    addTearDown(c.dispose);
    await tester.pumpWidget(chrome(c, inFlow: true));

    await tester.longPress(chip(2));
    await tester.pump();
    await tester.tap(chip(2));
    await tester.pump();
    expect(c.read(hiddenTripDaysProvider), isEmpty);
  });
}
