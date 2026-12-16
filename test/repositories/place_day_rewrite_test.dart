import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:voyza/main.dart' show SharedPrefsCache;
import 'package:voyza/models/saved_location.dart';
import 'package:voyza/repositories/location_repository.dart';

/// The first launch after the update rewrites every place that has a day,
/// so Hive keeps the day as a calendar day from then on and no later
/// timezone change can move it. Nothing is marked for upload: the day
/// itself doesn't change.
void main() {
  late Directory dir;

  SavedLocation place(String id, DateTime? day) => SavedLocation(
        id: id,
        userId: 'guest-device',
        name: 'Place $id',
        lat: 38.7139,
        lng: -9.1334,
        createdAt: DateTime(2026, 4, 20, 9, 30),
        fingerprint: 'fp-$id',
        source: 'local',
        tripId: 'lisbon-trip',
        isSynced: true,
        scheduledDate: day,
      );

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    // The older one-time repairs have run; only the new rewrite is under test.
    await prefs.setBool('unscheduled_backfill_v1', true);
    await prefs.setBool('location_sync_flag_repair_v1', true);
    SharedPrefsCache.debugSetInstance(prefs);
    // Nothing listens here: any request would fail, and so fail the test.
    await Supabase.initialize(
      url: 'http://127.0.0.1:9',
      anonKey: 'test-anon-key',
      authOptions: const FlutterAuthClientOptions(
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
    );
    dir = await Directory.systemTemp.createTemp('voyza_place_day_rewrite');
    Hive.init(dir.path);
    Hive.registerAdapter(OpeningPeriodAdapter());
  });

  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test('older rows are rewritten once as calendar days', () async {
    // What an older build left behind: local moments, one of them written
    // while the phone was an hour further east.
    Hive.registerAdapter(SavedLocationAdapter(), override: true);
    final old = await Hive.openBox<SavedLocation>('locations');
    await old.putAll({
      'a': place('a', DateTime(2026, 5, 2)),
      'b': place('b', DateTime(2026, 5, 2, 23)),
      'c': place('c', null),
    });
    await old.close();

    Hive.registerAdapter(SavedLocationHiveAdapter(), override: true);
    final repo = LocationRepository();
    await repo.init();
    final box = Hive.box<SavedLocation>('locations');
    expect(box.get('a')!.scheduledDate, DateTime(2026, 5, 2));
    expect(box.get('b')!.scheduledDate, DateTime(2026, 5, 3));
    expect(box.get('c')!.scheduledDate, isNull);
    expect(box.values.every((l) => l.isSynced), isTrue,
        reason: 'the rewrite must not queue uploads');
    expect(SharedPrefsCache.instance.getBool('place_days_as_calendar_days_v1'),
        isTrue);

    // On disk the days are now UTC calendar days.
    await box.close();
    Hive.registerAdapter(SavedLocationAdapter(), override: true);
    final raw = await Hive.openBox<SavedLocation>('locations');
    expect(raw.get('a')!.scheduledDate, DateTime.utc(2026, 5, 2));
    expect(raw.get('b')!.scheduledDate, DateTime.utc(2026, 5, 3));
    expect(raw.get('c')!.scheduledDate, isNull);
    await raw.close();
    Hive.registerAdapter(SavedLocationHiveAdapter(), override: true);
  });
}
