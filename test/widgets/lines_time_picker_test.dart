import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/widgets/lines_time_picker.dart';

import '../helpers/pump.dart';

void main() {
  /// Opens the picker at [initial]; the future completes with its answer.
  Future<Future<TimeOfDay?>> open(WidgetTester tester, TimeOfDay initial,
      {bool h24 = false}) async {
    late Future<TimeOfDay?> result;
    // The phone's own setting, as the sheet reads it above the page.
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = h24;
    addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
    await pumpVoyza(
      tester,
      Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () => result = showLinesTimePicker(context,
                initial: initial,
                eyebrow: 'Kiyomizu-dera',
                title: 'Be there at'),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return result;
  }

  Future<void> tapRow(WidgetTester tester, String wheel, String row) async {
    await tester.tap(find.descendant(
        of: find.byKey(Key('lines-time-$wheel')), matching: find.text(row)));
    await tester.pumpAndSettle();
  }

  testWidgets('opens on the time it was given, in the Lines frame',
      (tester) async {
    final result = await open(tester, const TimeOfDay(hour: 19, minute: 30));
    expect(find.text('BE THERE AT'), findsOneWidget);
    expect(find.text('KIYOMIZU-DERA'), findsOneWidget);
    expect(find.text('SET 7:30 PM'), findsOneWidget);
    await tester.tap(find.byKey(const Key('lines-time-set')));
    await tester.pumpAndSettle();
    expect(await result, const TimeOfDay(hour: 19, minute: 30));
  });

  testWidgets('a tap on a row picks it; the button follows', (tester) async {
    final result = await open(tester, const TimeOfDay(hour: 19, minute: 30));
    await tapRow(tester, 'minute', '40');
    expect(find.text('SET 7:40 PM'), findsOneWidget);
    await tapRow(tester, 'hour', '9');
    expect(find.text('SET 9:40 PM'), findsOneWidget);
    await tapRow(tester, 'period', 'AM');
    expect(find.text('SET 9:40 AM'), findsOneWidget);
    await tester.tap(find.byKey(const Key('lines-time-set')));
    await tester.pumpAndSettle();
    expect(await result, const TimeOfDay(hour: 9, minute: 40));
  });

  testWidgets('a drag turns the wheel', (tester) async {
    final result = await open(tester, const TimeOfDay(hour: 12, minute: 0));
    // Two rows up: 12 → 2.
    await tester.drag(
        find.byKey(const Key('lines-time-hour')), const Offset(0, -96));
    await tester.pumpAndSettle();
    expect(find.text('SET 2:00 PM'), findsOneWidget);
    await tester.tap(find.byKey(const Key('lines-time-set')));
    await tester.pumpAndSettle();
    expect(await result, const TimeOfDay(hour: 14, minute: 0));
  });

  testWidgets('a 24-hour phone gets 00-23 and no AM/PM', (tester) async {
    final result =
        await open(tester, const TimeOfDay(hour: 19, minute: 30), h24: true);
    expect(find.byKey(const Key('lines-time-period')), findsNothing);
    expect(find.text('SET 19:30'), findsOneWidget);
    await tester.tap(find.byKey(const Key('lines-time-set')));
    await tester.pumpAndSettle();
    expect(await result, const TimeOfDay(hour: 19, minute: 30));
  });

  testWidgets('a time off the five-minute step keeps its own row',
      (tester) async {
    final result = await open(tester, const TimeOfDay(hour: 7, minute: 3));
    expect(find.text('SET 7:03 AM'), findsOneWidget);
    await tester.tap(find.byKey(const Key('lines-time-set')));
    await tester.pumpAndSettle();
    expect(await result, const TimeOfDay(hour: 7, minute: 3));
  });

  testWidgets('closing the sheet sets nothing', (tester) async {
    final result = await open(tester, const TimeOfDay(hour: 9, minute: 0));
    await tester.tap(find.byKey(const Key('lines-sheet-close')));
    await tester.pumpAndSettle();
    expect(await result, isNull);
  });
}
