import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/core/theme.dart';
import 'package:voyza/models/location_model.dart';
import 'package:voyza/providers/day_plan_provider.dart';
import 'package:voyza/providers/map_ui_state_provider.dart';
import 'package:voyza/providers/subscription_provider.dart';
import 'package:voyza/providers/trip_collaborator_provider.dart';
import 'package:voyza/providers/trip_listener_provider.dart';
import 'package:voyza/providers/trip_provider.dart';
import 'package:voyza/repositories/day_plan_repository.dart';
import 'package:voyza/widgets/trip_bottom_sheet.dart';

import '../helpers/fakes.dart';
import '../helpers/pump.dart';
import '../helpers/shots.dart';

final _future = DateTime(DateTime.now().year + 1, 3, 9);

/// Yesterday, on a trip that is still going (an ended trip's past days
/// hand their places to "Not visited" instead).
final _past =
    DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day - 1);

LocationModel _place(String id, String name, DateTime day, int i,
        {bool skipped = false}) =>
    LocationModel(
      id: id,
      name: name,
      address: '',
      coordinates: LatLng(25.03 + i * 0.003, 121.50 + i * 0.004),
      addedAt: DateTime(2026, 1, 1, 0, i),
      scheduledDate: day,
      tripId: 'taipei',
      stayDuration: const Duration(minutes: 45),
      isSkipped: skipped,
    );

/// Records the bulk "Mark as done".
class _Trip extends FakeTripNotifier {
  _Trip(super.state);

  final done = <Set<String>>[];

  @override
  void clearOptimizedRoute() {}

  @override
  Future<void> markLocationsAsDone(Set<String> ids,
          {String source = 'card'}) async =>
      done.add(ids);
}

void main() {
  final out = Platform.environment['VOYZA_UX_SHOTS_OUT'];
  setUpAll(() async {
    if (out != null) await loadAppFonts();
  });

  late _Trip trips;

  Future<void> pump(WidgetTester tester,
      {DateTime? day, ThemeData? theme, GlobalKey? key}) async {
    await useMockPrefs();
    // The tab bar under the sheet, as on a phone (the collapsed sheet's
    // height counts it).
    tester.view.padding = const FakeViewPadding(bottom: 92 * 3);
    addTearDown(tester.view.resetPadding);
    final sheet = DraggableScrollableController();
    addTearDown(sheet.dispose);
    final d = day ?? _future;
    trips = _Trip(TripState(pinnedLocations: [
      _place('a', 'Ximending', d, 0),
      _place('b', 'Bopiliao Historic Block', d, 1),
      _place('c', 'Longshan Temple', d, 2),
      _place('s', 'Dihua Street', d, 3, skipped: true),
    ]));
    await pumpVoyza(
      tester,
      TripBottomSheet(sheetController: sheet),
      theme: theme ?? AppTheme.lightTheme,
      boundaryKey: key,
      overrides: [
        tripProvider.overrideWith((ref) => trips),
        realtimeActiveTripProvider.overrideWith((ref) => Stream.value(
            sampleTrip(id: 'taipei', start: d, days: 5, name: 'Taipei'))),
        selectedDateProvider.overrideWith((ref) => d),
        dayPlanRepositoryProvider.overrideWithValue(
            DayPlanRepository(client: () => null, currentUserId: () => null)),
        isProProvider.overrideWithValue(true),
        isTripOwnerProvider.overrideWith((ref, id) async => true),
        hasActiveTripWriteAccessProvider.overrideWith((ref) async => true),
      ],
    );
    await tester.pumpAndSettle();
    sheet.jumpTo(0.9);
    await tester.pumpAndSettle();
  }

  ProviderContainer container(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(TripBottomSheet)));

  testWidgets('skipped places sit under the day in the Lines look',
      (tester) async {
    // Sam, 2026-12-19: the "Skipped Locations" cards were the old design.
    await pump(tester);
    expect(find.text('Skipped Locations'), findsNothing);
    expect(find.text('SKIPPED · 1'), findsOneWidget);
    expect(find.text('DIHUA STREET'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const ValueKey('stop-line-s'))).data,
        contains('Not visited'));
    // Below the day's stops.
    expect(tester.getTopLeft(find.text('DIHUA STREET')).dy,
        greaterThan(tester.getTopLeft(find.text('LONGSHAN TEMPLE')).dy));
  });

  testWidgets('SELECT picks places, ALL takes every one, X ends it',
      (tester) async {
    // Sam, 2026-12-19: places could not be picked several at a time on
    // the map's sheet.
    await pump(tester);
    expect(find.text('Search places in this trip'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sheet-select')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('map-select-bar')), findsOneWidget);
    expect(find.text('TAP PLACES'), findsOneWidget);
    expect(find.text('Search places in this trip'), findsNothing,
        reason: 'the bar stands where the search was');
    expect(find.byKey(const ValueKey('sheet-select')), findsNothing);
    expect(find.byKey(const ValueKey('select-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('select-s')), findsOneWidget,
        reason: 'skipped places can be picked too');

    // A tap on a row picks it instead of opening the place.
    await tester.tap(find.text('XIMENDING'));
    await tester.pumpAndSettle();
    expect(find.text('1 SELECTED'), findsOneWidget);
    expect(find.text('STOP'), findsNothing, reason: 'no place sheet');
    await tester.tap(find.byKey(const ValueKey('select-b')));
    await tester.pumpAndSettle();
    expect(find.text('2 SELECTED'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('map-select-all')));
    await tester.pumpAndSettle();
    expect(find.text('4 SELECTED'), findsOneWidget);
    expect(find.text('NONE'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('map-select-all')));
    await tester.pumpAndSettle();
    expect(find.text('TAP PLACES'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('map-select-cancel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('map-select-bar')), findsNothing);
    expect(find.text('Search places in this trip'), findsOneWidget);
    expect(find.byKey(const ValueKey('select-a')), findsNothing);
    expect(container(tester).read(isSelectionModeProvider), isFalse);
  });

  testWidgets('⋯ holds the rest in a Lines list; done clears the pick',
      (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('sheet-select')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('select-a')));
    await tester.tap(find.byKey(const ValueKey('select-c')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('map-select-more')));
    await tester.pumpAndSettle();
    expect(find.text('2 PLACES'), findsOneWidget);
    for (final a in ['move', 'done', 'skip', 'copy', 'move_trip', 'delete']) {
      expect(find.byKey(Key('lines-action-$a')), findsOneWidget, reason: a);
    }
    await tester.tap(find.byKey(const Key('lines-action-done')));
    await tester.pumpAndSettle();
    expect(trips.done, [
      {'a', 'c'}
    ]);
    expect(find.byKey(const ValueKey('map-select-bar')), findsNothing);
  });

  testWidgets('another day ends the selection', (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('sheet-select')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('select-a')));
    await tester.pumpAndSettle();

    container(tester).read(selectedDateProvider.notifier).state =
        _future.add(const Duration(days: 1));
    await tester.pumpAndSettle();
    final c = container(tester);
    expect(c.read(isSelectionModeProvider), isFalse);
    expect(c.read(mapListSelectingProvider), isFalse);
    expect(c.read(selectedLocationsProvider), isEmpty);
  });

  testWidgets('a past day says so in a Lines strip, and cannot move places',
      (tester) async {
    await pump(tester, day: _past);
    expect(find.text('Viewing Past Trip (Read-Only)'), findsNothing);
    expect(find.byKey(const ValueKey('sheet-past-day')), findsOneWidget);
    expect(find.textContaining('PAST DAY', findRichText: true), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('sheet-select')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('select-a')));
    await tester.pumpAndSettle();
    final move = tester
        .widget<FilledButton>(find.byKey(const ValueKey('map-select-move')));
    expect(move.onPressed, isNull, reason: 'past days keep their places');
  });

  if (out != null) {
    for (final t
        in {'light': AppTheme.lightTheme, 'dark': AppTheme.darkTheme}.entries) {
      testWidgets('shots ${t.key}', (tester) async {
        final key = GlobalKey();
        await pump(tester, theme: t.value, key: key);
        await exportShot(tester, key, '$out/sheet_skipped_${t.key}.png');
        await tester.tap(find.byKey(const ValueKey('sheet-select')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('select-a')));
        await tester.tap(find.byKey(const ValueKey('select-c')));
        await tester.pumpAndSettle();
        await exportShot(tester, key, '$out/sheet_select_${t.key}.png');
      });
      testWidgets('past day shot ${t.key}', (tester) async {
        final key = GlobalKey();
        await pump(tester, day: _past, theme: t.value, key: key);
        await exportShot(tester, key, '$out/sheet_past_${t.key}.png');
      });
    }
  }
}
