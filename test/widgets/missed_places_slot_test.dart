import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/core/theme.dart';
import 'package:voyza/models/saved_location.dart';
import 'package:voyza/models/trip.dart';
import 'package:voyza/providers/location_provider.dart';
import 'package:voyza/repositories/location_repository.dart';
import 'package:voyza/services/missed_places.dart';

import '../helpers/pump.dart';
import '../helpers/shots.dart';

// Flow A, boards A6 and A7: on top of today's list on the Map tab,
// yesterday's missed places with Add to today; after the move, "Do this
// each morning by itself?" in the same place.

final _now = DateTime.now();
DateTime _day(int offset) => DateTime(_now.year, _now.month, _now.day + offset);

final _trip = Trip(
  id: 'kyoto',
  userId: 'u1',
  name: 'Kyoto',
  startDate: _day(-1),
  endDate: _day(2),
  createdAt: _day(-20),
  updatedAt: _day(-1),
);

SavedLocation _place(String id, String name, DateTime day, double lat,
        {bool done = false}) =>
    SavedLocation.fromJson({
      'id': id,
      'user_id': 'u1',
      'name': name,
      'lat': lat,
      'lng': 135.77,
      'created_at': DateTime.utc(2026, 1, 1).toIso8601String(),
      'fingerprint': 'fp$id',
      'trip_id': 'kyoto',
      'scheduled_date': day.toIso8601String(),
      'is_done': done,
    });

final _places = [
  _place('y1', 'Tofuku-ji', _day(-1), 34.97),
  _place('y2', 'Sanjusangen-do', _day(-1), 34.99),
  _place('y3', 'Nijo Castle', _day(-1), 35.01, done: true),
  _place('t1', 'Kinkaku-ji', _day(0), 35.04),
];

class _Repo extends Fake implements LocationRepository {
  final batches = <Map<String, Map<String, dynamic>>>[];
  @override
  Future<void> updateLocationsBatch(
      Map<String, Map<String, dynamic>> updatesById) async {
    batches.add(updatesById);
  }
}

Future<_Repo> _pump(WidgetTester tester,
    {bool isOwner = true, ThemeData? theme, GlobalKey? boundaryKey}) async {
  await tester.runAsync(loadAppFonts);
  await useMockPrefs();
  final repo = _Repo();
  await pumpVoyza(
    tester,
    Padding(
      padding: const EdgeInsets.all(16),
      child: Column(children: [
        MissedPlacesSlot(trip: _trip, canEdit: true, isOwner: isOwner),
      ]),
    ),
    theme: theme ?? AppTheme.lightTheme,
    boundaryKey: boundaryKey,
    overrides: [
      savedLocationsProvider.overrideWith((ref) => Stream.value(_places)),
      locationRepositoryProvider.overrideWithValue(repo),
    ],
  );
  for (var i = 0; i < 3; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
  return repo;
}

void main() {
  testWidgets("yesterday's missed places: Add to today, then the offer",
      (tester) async {
    final repo = await _pump(tester);
    expect(find.text('FROM YESTERDAY · 2 NOT VISITED'), findsOneWidget);
    expect(find.text('Tofuku-ji · Sanjusangen-do'), findsOneWidget);

    await tester.tap(find.byKey(const Key('missed-band-today')));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(repo.batches.single.keys.toSet(), {'y1', 'y2'});
    expect(find.byKey(const Key('missed-band')), findsNothing);
    expect(find.byKey(const Key('auto-roll-offer')), findsOneWidget);
  });

  testWidgets('a buddy moves them too, without the owner-only offer',
      (tester) async {
    await _pump(tester, isOwner: false);
    await tester.tap(find.byKey(const Key('missed-band-today')));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byKey(const Key('auto-roll-offer')), findsNothing);
  });

  testWidgets('closing it leaves the places where they are', (tester) async {
    final repo = await _pump(tester);
    await tester.tap(find.byKey(const Key('missed-band-close')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('missed-band')), findsNothing);
    expect(repo.batches, isEmpty);
  });

  testWidgets('shots', (tester) async {
    final out = Platform.environment['VOYZA_TRIP_PAGE_SHOTS_OUT'];
    if (out == null) return;
    for (final (name, theme) in [
      ('light', AppTheme.lightTheme),
      ('dark', AppTheme.darkTheme),
    ]) {
      final key = GlobalKey();
      await _pump(tester, theme: theme, boundaryKey: key);
      await exportShot(tester, key, '$out/missed-band-$name.png');
      await tester.tap(find.byKey(const Key('missed-band-today')));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      await exportShot(tester, key, '$out/missed-offer-$name.png');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    }
  });
}
