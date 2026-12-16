import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/widgets/lines_calendar.dart';
import 'package:voyza/widgets/sign_up_required_sheet.dart';

import '../helpers/pump.dart';

class _Opener extends StatelessWidget {
  const _Opener(this.open);
  final Future<Object?> Function(BuildContext) open;
  static Object? result;

  @override
  Widget build(BuildContext context) => Center(
        child: TextButton(
          key: const Key('open'),
          onPressed: () async => result = await open(context),
          child: const Text('open'),
        ),
      );
}

Future<void> _open(
    WidgetTester tester, Future<Object?> Function(BuildContext) open) async {
  await useMockPrefs();
  _Opener.result = null;
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await pumpVoyza(tester, _Opener(open));
  await tester.tap(find.byKey(const Key('open')));
  await tester.pumpAndSettle();
}

Key _cal(String ymd) => Key('cal-$ymd');

void main() {
  group('range picker', () {
    final first = DateTime(2030, 4, 1);
    final last = DateTime(2031, 4, 1);

    testWidgets('start, then end, then save the range', (tester) async {
      await _open(
          tester,
          (c) => showLinesDateRangePicker(c,
              firstDate: first,
              lastDate: last,
              initial: DateTimeRange(
                  start: DateTime(2030, 4, 2), end: DateTime(2030, 4, 3))));
      expect(find.text('WHEN IS THE TRIP?'), findsOneWidget);
      expect(find.text('SAVE · 2–3 APR · 2 DAYS'), findsOneWidget);

      await tester.tap(find.byKey(_cal('2030-04-14')));
      await tester.pump();
      expect(find.text('NOW PICK THE LAST DAY'), findsOneWidget);
      // A day before the start starts again.
      await tester.tap(find.byKey(_cal('2030-04-12')));
      await tester.pump();
      await tester.tap(find.byKey(_cal('2030-04-15')));
      await tester.pump();
      expect(find.text('SAVE · 12–15 APR · 4 DAYS'), findsOneWidget);
      // The days between carry the band, full height.
      final band = find.descendant(
          of: find.byKey(_cal('2030-04-13')),
          matching: find.byType(ColoredBox));
      expect(band, findsWidgets);
      expect(tester.getSize(band.first).height, greaterThan(30));

      await tester.tap(find.byKey(const Key('range-save')));
      await tester.pumpAndSettle();
      expect(
          _Opener.result,
          DateTimeRange(
              start: DateTime(2030, 4, 12), end: DateTime(2030, 4, 15)));
    });

    testWidgets('one day: the same day twice', (tester) async {
      await _open(tester,
          (c) => showLinesDateRangePicker(c, firstDate: first, lastDate: last));
      await tester.tap(find.byKey(_cal('2030-04-05')));
      await tester.pump();
      await tester.tap(find.byKey(_cal('2030-04-05')));
      await tester.pump();
      expect(find.text('SAVE · 5 APR · 1 DAY'), findsOneWidget);
    });

    testWidgets('days outside the limits cannot be picked', (tester) async {
      await _open(
          tester,
          (c) => showLinesDateRangePicker(c,
              firstDate: DateTime(2030, 4, 10), lastDate: last));
      await tester.tap(find.byKey(_cal('2030-04-05')));
      await tester.pump();
      expect(find.text('NOW PICK THE LAST DAY'), findsNothing);
      final save = tester.widget<FilledButton>(find.descendant(
          of: find.byKey(const Key('range-save')),
          matching: find.byType(FilledButton)));
      expect(save.onPressed, isNull);
    });
  });

  group('single day', () {
    testWidgets('pages months and returns the picked day', (tester) async {
      await _open(
          tester,
          (c) => showLinesDatePicker(c,
              initialDate: DateTime(2030, 4, 15),
              firstDate: DateTime(2030, 4, 1),
              lastDate: DateTime(2030, 6, 30),
              marked: {DateTime(2030, 4, 16)},
              band: DateTimeRange(
                  start: DateTime(2030, 4, 14), end: DateTime(2030, 4, 17)),
              title: 'Move to which day?',
              confirmLabel: 'Move to'));
      expect(find.text('MOVE TO WHICH DAY?'), findsOneWidget);
      expect(find.text('APRIL 2030'), findsOneWidget);
      expect(find.text('Trip dates'), findsOneWidget);
      expect(find.text('Has places'), findsOneWidget);

      await tester.tap(find.byKey(const Key('cal-next')));
      await tester.pump();
      expect(find.text('MAY 2030'), findsOneWidget);
      await tester.tap(find.byKey(_cal('2030-05-02')));
      await tester.pump();
      expect(find.text('MOVE TO · THU 2 MAY'), findsOneWidget);
      await tester.tap(find.byKey(const Key('cal-pick')));
      await tester.pumpAndSettle();
      expect(_Opener.result, DateTime(2030, 5, 2));
    });
  });

  testWidgets('range labels', (tester) async {
    expect(linesRangeLabel(DateTime(2030, 4, 14), DateTime(2030, 4, 17)),
        '14–17 APR');
    expect(linesRangeLabel(DateTime(2030, 4, 28), DateTime(2030, 5, 2)),
        '28 APR – 2 MAY');
    expect(linesRangeLabel(DateTime(2030, 12, 30), DateTime(2031, 1, 2)),
        '30 DEC 2030 – 2 JAN 2031');
  });

  testWidgets('the sign-up sheet in Lines', (tester) async {
    await _open(
        tester,
        (c) => showSignUpRequiredSheet(c,
            title: 'Sign up to plan together',
            message: 'Inviting buddies needs a free account.',
            icon: Icons.group_add_rounded));
    expect(find.text('FREE ACCOUNT'), findsOneWidget);
    expect(find.text('SIGN UP TO PLAN TOGETHER'), findsOneWidget);
    expect(find.text('Inviting buddies needs a free account.'), findsOneWidget);
    expect(find.text('CONTINUE WITH EMAIL'), findsOneWidget);
    expect(find.text('I HAVE AN ACCOUNT · SIGN IN'), findsOneWidget);
    await tester.tap(find.byKey(const Key('lines-sheet-close')));
    await tester.pumpAndSettle();
    expect(find.text('SIGN UP TO PLAN TOGETHER'), findsNothing);
  });
}
