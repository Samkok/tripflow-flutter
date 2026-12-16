import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/core/theme.dart';
import 'package:voyza/models/day_plan.dart';
import 'package:voyza/widgets/share_trip_sheets.dart';

import '../helpers/fakes.dart';

/// Opens a sheet from a button and returns what it popped with.
Future<T?> _open<T>(
  WidgetTester tester,
  Future<T?> Function(BuildContext) show,
  Future<void> Function() act,
) async {
  T? result;
  var done = false;
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.lightTheme,
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () async {
              result = await show(context);
              done = true;
            },
            child: const Text('open'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  await act();
  await tester.pumpAndSettle();
  expect(done, isTrue, reason: 'the sheet should have closed');
  return result;
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final f = find.byKey(ValueKey(key));
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
}

void main() {
  setUp(() {
    // A phone-sized view so every row fits.
  });

  group('Share: three doors', () {
    for (final (key, door) in [
      ('door-plan-together', ShareDoor.planTogether),
      ('door-send-copy', ShareDoor.sendCopy),
      ('door-export', ShareDoor.export),
    ]) {
      testWidgets('$key opens $door', (tester) async {
        final picked = await _open<ShareDoor>(
          tester,
          (c) => showShareTripSheet(c, tripName: 'Kyoto'),
          () => _tapKey(tester, key),
        );
        expect(picked, door);
      });
    }

    testWidgets('the title names the trip; Close picks nothing',
        (tester) async {
      final picked = await _open<ShareDoor>(
        tester,
        (c) => showShareTripSheet(c, tripName: 'Kyoto'),
        () async {
          expect(find.text('SHARE KYOTO'), findsOneWidget);
          await _tapKey(tester, 'sheet-close');
        },
      );
      expect(picked, isNull);
    });

    testWidgets('a shut Send a copy says why and does nothing', (tester) async {
      final picked = await _open<ShareDoor>(
        tester,
        (c) => showShareTripSheet(c,
            tripName: 'Kyoto', sendCopyNote: "Copies aren't on."),
        () async {
          expect(find.text("Copies aren't on."), findsOneWidget);
          await _tapKey(tester, 'door-send-copy');
          await tester.pumpAndSettle();
          expect(find.text('SHARE KYOTO'), findsOneWidget,
              reason: 'still open');
          await _tapKey(tester, 'sheet-close');
        },
      );
      expect(picked, isNull);
    });
  });

  group('Send a copy', () {
    testWidgets('copies off: the owner gets Publish', (tester) async {
      final picked = await _open<SendCopyAction>(
        tester,
        (c) => showSendCopySheet(c, shareCode: null, isOwner: true),
        () async {
          expect(find.text('COPIES ARE OFF'), findsOneWidget);
          expect(find.byKey(const ValueKey('copy-link')), findsNothing);
          await _tapKey(tester, 'copy-publish');
        },
      );
      expect(picked, SendCopyAction.publish);
    });

    testWidgets('copies off: a member is told only the owner can',
        (tester) async {
      await _open<SendCopyAction>(
        tester,
        (c) => showSendCopySheet(c, shareCode: null, isOwner: false),
        () async {
          expect(find.text('Only the trip owner can turn copies on.'),
              findsOneWidget);
          expect(find.byKey(const ValueKey('copy-publish')), findsNothing);
          await _tapKey(tester, 'sheet-close');
        },
      );
    });

    for (final (key, action) in [
      ('copy-link', SendCopyAction.sendLink),
      ('copy-qr', SendCopyAction.showQr),
      ('copy-code', SendCopyAction.copyCode),
      ('copy-stop', SendCopyAction.stopCopies),
    ]) {
      testWidgets('copies on: $key asks for $action', (tester) async {
        final picked = await _open<SendCopyAction>(
          tester,
          (c) => showSendCopySheet(c, shareCode: 'TKY7DY', isOwner: true),
          () async {
            expect(find.text('TRIP-TKY7DY'), findsOneWidget);
            await _tapKey(tester, key);
          },
        );
        expect(picked, action);
      });
    }

    testWidgets('copies on: only the owner can stop them', (tester) async {
      await _open<SendCopyAction>(
        tester,
        (c) => showSendCopySheet(c, shareCode: 'TKY7DY', isOwner: false),
        () async {
          expect(find.byKey(const ValueKey('copy-link')), findsOneWidget);
          expect(find.byKey(const ValueKey('copy-stop')), findsNothing);
          await _tapKey(tester, 'sheet-close');
        },
      );
    });
  });

  group('Export', () {
    final d1 = DateTime(2026, 10, 5), d3 = DateTime(2026, 10, 7);

    testWidgets('PDF and spreadsheet', (tester) async {
      expect(
          (await _open<ExportChoice>(
            tester,
            (c) => showExportTripSheet(c, routedDays: const []),
            () => _tapKey(tester, 'export-pdf'),
          ))!
              .kind,
          ExportKind.pdf);
      expect(
          (await _open<ExportChoice>(
            tester,
            (c) => showExportTripSheet(c, routedDays: const []),
            () => _tapKey(tester, 'export-csv'),
          ))!
              .kind,
          ExportKind.csv);
    });

    testWidgets('no routed day: the route card asks for one first',
        (tester) async {
      await _open<ExportChoice>(
        tester,
        (c) => showExportTripSheet(c, routedDays: const []),
        () async {
          expect(find.textContaining('Optimize a day first.'), findsOneWidget);
          await _tapKey(tester, 'export-route-card');
          await tester.pumpAndSettle();
          expect(find.text('EXPORT'), findsOneWidget, reason: 'still open');
          await _tapKey(tester, 'sheet-close');
        },
      );
    });

    testWidgets('one routed day: the row makes its card', (tester) async {
      final picked = await _open<ExportChoice>(
        tester,
        (c) => showExportTripSheet(c,
            routedDays: [RouteCardDay(day: d1, label: 'Day 1')]),
        () => _tapKey(tester, 'export-route-card'),
      );
      expect(picked!.kind, ExportKind.routeCard);
      expect(picked.day, d1);
    });

    testWidgets('several routed days: pick one', (tester) async {
      final picked = await _open<ExportChoice>(
        tester,
        (c) => showExportTripSheet(c, routedDays: [
          RouteCardDay(day: d1, label: 'Day 1'),
          RouteCardDay(day: d3, label: 'Day 3'),
        ]),
        () => _tapKey(tester, 'route-card-Day 3'),
      );
      expect(picked!.kind, ExportKind.routeCard);
      expect(picked.day, d3);
    });
  });

  group('days that can make a route card', () {
    DayPlan plan(DateTime day, {bool routed = true, int stops = 3}) => DayPlan(
          tripId: 't1',
          day: day,
          routed: routed,
          stopOrder: [for (var i = 0; i < stops; i++) 's$i'],
        );

    test('routed days of two or more stops, inside the trip, in order', () {
      final trip = sampleTrip(start: DateTime(2026, 12, 18), days: 3);
      final days = routeCardDaysFor(trip, [
        plan(DateTime(2026, 12, 20)),
        plan(DateTime(2026, 12, 18)),
        plan(DateTime(2026, 12, 19), routed: false),
        plan(DateTime(2026, 12, 19, 9), stops: 1),
        plan(DateTime(2026, 12, 25)), // after the trip
      ]);
      expect(days.map((d) => d.label),
          ['Day 1 · Fri 18 Dec', 'Day 3 · Sun 20 Dec']);
      expect(days.first.day, DateTime(2026, 12, 18));
    });

    test('an undated trip says only the day number', () {
      final trip = sampleTrip(start: DateTime(2100, 1, 1), days: 3)
          .copyWith(datesTbd: true);
      final days = routeCardDaysFor(trip, [plan(DateTime(2100, 1, 2))]);
      expect(days.single.label, 'Day 2');
    });
  });
}
