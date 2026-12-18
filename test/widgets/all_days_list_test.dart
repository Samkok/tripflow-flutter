import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/core/theme.dart';
import 'package:voyza/models/location_model.dart';
import 'package:voyza/providers/all_days_route_provider.dart';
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

final _start = DateTime(DateTime.now().year + 1, 3, 9);
final _day2 = DateTime(_start.year, _start.month, _start.day + 1);

LocationModel _place(String id, String name, DateTime day, int i) =>
    LocationModel(
      id: id,
      name: name,
      address: '',
      coordinates: LatLng(38.71 + i * 0.003, -9.14 + i * 0.004),
      addedAt: DateTime(2026, 1, 1, 0, i),
      scheduledDate: day,
      tripId: 'lisbon',
      stayDuration: const Duration(minutes: 30),
    );

/// Opening a day clears the route that was on the map.
class _Trip extends FakeTripNotifier {
  _Trip(super.state);

  @override
  void clearOptimizedRoute() {}
}

void main() {
  final out = Platform.environment['VOYZA_UX_SHOTS_OUT'];
  setUpAll(() async {
    if (out != null) await loadAppFonts();
  });

  // Day 2 is the day that was open before All days (Sam's capture
  // 2026-12-18: All days listed only its two stops).
  Future<void> pump(WidgetTester tester,
      {ThemeData? theme, GlobalKey? key}) async {
    await useMockPrefs();
    final sheet = DraggableScrollableController();
    addTearDown(sheet.dispose);
    final places = [
      _place('a', 'Castelo de São Jorge', _start, 0),
      _place('b', 'Lisbon Cathedral', _start, 1),
      _place('c', 'Jerónimos Monastery', _day2, 2),
      _place('d', 'Carmo Archaeological Museum', _day2, 3),
    ];
    await pumpVoyza(
      tester,
      TripBottomSheet(sheetController: sheet),
      theme: theme ?? AppTheme.lightTheme,
      boundaryKey: key,
      overrides: [
        tripProvider
            .overrideWith((ref) => _Trip(TripState(pinnedLocations: places))),
        realtimeActiveTripProvider.overrideWith((ref) =>
            Stream.value(sampleTrip(id: 'lisbon', start: _start, days: 3))),
        selectedDateProvider.overrideWith((ref) => _day2),
        allDaysModeProvider.overrideWith((ref) => true),
        dayPlanRepositoryProvider.overrideWithValue(
            DayPlanRepository(client: () => null, currentUserId: () => null)),
        isProProvider.overrideWithValue(true),
        isTripOwnerProvider.overrideWith((ref, id) async => true),
      ],
    );
    await tester.pumpAndSettle();
    sheet.jumpTo(0.9);
    await tester.pumpAndSettle();
  }

  testWidgets('All days lists every day, each under its own header',
      (tester) async {
    await pump(tester);
    expect(find.text('ALL DAYS'), findsOneWidget);
    expect(find.byKey(const ValueKey('all-days-day-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('all-days-day-2')), findsOneWidget);
    for (final name in [
      'CASTELO DE SÃO JORGE',
      'LISBON CATHEDRAL',
      'JERÓNIMOS MONASTERY',
      'CARMO ARCHAEOLOGICAL MUSEUM',
    ]) {
      expect(find.text(name), findsOneWidget, reason: name);
    }
    expect(find.text('STOPS · 4'), findsOneWidget);
    // Day 1's stops come before Day 2's.
    expect(
        tester.getTopLeft(find.text('LISBON CATHEDRAL')).dy,
        lessThan(tester
            .getTopLeft(find.byKey(const ValueKey('all-days-day-2')))
            .dy));
  });

  testWidgets("a day's header opens that day", (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('all-days-day-1')));
    await tester.pumpAndSettle();
    expect(find.text('ALL DAYS'), findsNothing);
    expect(find.text('CASTELO DE SÃO JORGE'), findsOneWidget);
    expect(find.text('JERÓNIMOS MONASTERY'), findsNothing);
  });

  if (out != null) {
    for (final t
        in {'light': AppTheme.lightTheme, 'dark': AppTheme.darkTheme}.entries) {
      testWidgets('shot ${t.key}', (tester) async {
        final key = GlobalKey();
        await pump(tester, theme: t.value, key: key);
        await exportShot(tester, key, '$out/all_days_${t.key}.png');
      });
    }
  }
}
