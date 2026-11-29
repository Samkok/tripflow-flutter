import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/services/analytics_service.dart';
import 'package:voyza/widgets/add_trip_fab.dart';

import '../helpers/pump.dart';

void main() {
  final picked = <String>[];
  final events = <(String, Map<String, Object>?)>[];
  setUp(() {
    picked.clear();
    events.clear();
    AnalyticsService.debugOnFire = (name, p) {
      if (name != 'screen_view') events.add((name, p));
    };
  });
  tearDown(() => AnalyticsService.debugOnFire = null);

  Future<void> pumpFab(WidgetTester tester) async {
    await useMockPrefs();
    await pumpVoyza(
      tester,
      Stack(
        children: [
          Positioned(
            right: 16,
            bottom: 133,
            child: AddTripFab(
              hasTrips: false,
              onNewTrip: () => picked.add('new'),
              onCopyTrip: () => picked.add('copy'),
            ),
          ),
        ],
      ),
    );
  }

  testWidgets('Add trip opens a menu with both ways to get a trip',
      (tester) async {
    await pumpFab(tester);
    expect(find.text('Plan a new trip'), findsNothing);

    await tester.tap(find.text('Add trip'));
    await tester.pumpAndSettle();
    expect(find.text('Plan a new trip'), findsOneWidget);
    expect(find.text('Copy a trip with a code'), findsOneWidget);
    expect(find.text('Close'), findsOneWidget);
    expect(events.single.$1, 'add_trip_menu_opened');
    expect(events.single.$2, {'has_trips': 0});

    // The Close button lands exactly on the Add trip button.
    expect(tester.getRect(find.widgetWithText(FloatingActionButton, 'Close')),
        tester.getRect(find.widgetWithText(FloatingActionButton, 'Add trip')));

    await tester.tap(find.text('Plan a new trip'));
    await tester.pumpAndSettle();
    expect(picked, ['new']);
    expect(find.text('Plan a new trip'), findsNothing, reason: 'menu closed');

    await tester.tap(find.text('Add trip'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.content_paste_go_rounded));
    await tester.pumpAndSettle();
    expect(picked, ['new', 'copy']);
  });

  testWidgets('Close, a tap outside or Back picks nothing', (tester) async {
    await pumpFab(tester);

    await tester.tap(find.text('Add trip'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add trip'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(40, 200));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add trip'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('Plan a new trip'), findsNothing);
    expect(picked, isEmpty);
  });
}
