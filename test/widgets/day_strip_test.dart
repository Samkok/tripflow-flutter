import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/core/theme.dart';
import 'package:voyza/widgets/day_strip.dart';

Future<void> _pump(WidgetTester tester, DayStrip strip) =>
    tester.pumpWidget(MaterialApp(
      theme: AppTheme.lightTheme,
      home: Scaffold(
        body: Padding(padding: const EdgeInsets.all(20), child: strip),
      ),
    ));

void main() {
  testWidgets('a routed day: numbers, travel over the gaps, short names',
      (tester) async {
    String? tapped;
    await _pump(
      tester,
      DayStrip(
        color: Colors.red,
        routed: true,
        onStopTap: (id) => tapped = id,
        stops: const [
          DayStripStop(id: 'a', name: 'Bukchon Hanok Village', number: 0),
          DayStripStop(
              id: 'b',
              name: 'Deoksugung Palace',
              number: 1,
              travelBefore: Duration(minutes: 14)),
          DayStripStop(
              id: 'c',
              name: 'N Seoul Tower',
              number: 2,
              travelBefore: Duration(minutes: 75)),
        ],
      ),
    );
    expect(find.byIcon(Icons.flag_rounded), findsOneWidget,
        reason: 'the route starts at stop 0');
    expect(find.text('1'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('14 min'), findsOneWidget);
    expect(find.text('1 h 15'), findsOneWidget);
    expect(find.text('Bukchon'), findsOneWidget);
    expect(find.text('Deoksugung'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('day-strip-stop-b')));
    expect(tapped, 'b');
  });

  testWidgets('before Optimize: empty circles, no times', (tester) async {
    await _pump(
      tester,
      const DayStrip(
        color: Colors.blue,
        routed: false,
        stops: [
          DayStripStop(id: 'a', name: 'Lisbon Cathedral'),
          DayStripStop(id: 'b', name: 'Belém Tower'),
        ],
      ),
    );
    expect(find.textContaining('min'), findsNothing);
    expect(find.text('1'), findsNothing);
    expect(find.text('Belém Tower'), findsOneWidget);
  });

  testWidgets('more than six stops scroll sideways', (tester) async {
    await _pump(
      tester,
      DayStrip(
        color: Colors.green,
        routed: true,
        stops: [
          for (var i = 1; i <= 9; i++)
            DayStripStop(id: '$i', name: 'Stop $i', number: i),
        ],
      ),
    );
    expect(find.byType(SingleChildScrollView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('with onAdd the line ends in a + stop (board UX-6b)',
      (tester) async {
    var adds = 0;
    await _pump(
      tester,
      DayStrip(
        color: Colors.red,
        routed: true,
        onAdd: () => adds++,
        stops: const [
          DayStripStop(id: 'a', name: 'Kiyomizu', number: 1),
          DayStripStop(id: 'b', name: 'Gion', number: 2),
        ],
      ),
    );
    expect(find.text('Add'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Add a place to this day')),
        findsOneWidget);
    // After the last stop.
    expect(
        tester.getCenter(find.byKey(const ValueKey('day-strip-add'))).dx,
        greaterThan(tester
            .getCenter(find.byKey(const ValueKey('day-strip-stop-b')))
            .dx));
    await tester.tap(find.byKey(const ValueKey('day-strip-add')));
    expect(adds, 1);
  });

  testWidgets('without onAdd there is no + stop', (tester) async {
    await _pump(
      tester,
      const DayStrip(
        color: Colors.red,
        routed: true,
        stops: [DayStripStop(id: 'a', name: 'Kiyomizu', number: 1)],
      ),
    );
    expect(find.byKey(const ValueKey('day-strip-add')), findsNothing);
  });

  test('short names', () {
    expect(shortStopName('Bukchon Hanok Village'), 'Bukchon');
    expect(shortStopName('Pontochō'), 'Pontochō');
    expect(shortStopName('N Seoul Tower'), 'N Seoul');
    expect(shortStopName('Fushimi Inari Taisha, Kyoto'), 'Fushimi');
  });
}
