import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:voyza/main.dart' show SharedPrefsCache;
import 'package:voyza/models/saved_location.dart';
import 'package:voyza/repositories/location_repository.dart';

/// A guest (no Supabase session) deletes a trip. Their places live only in
/// Hive, so nothing may reach the server: before the fix "Delete Trip &
/// Locations" sent `user_id = ''`, the server refused it and the app said
/// "check your connection".
void main() {
  late Directory dir;
  late LocationRepository repo;
  late Box<SavedLocation> box;

  SavedLocation place(String id, String? tripId) => SavedLocation.fromJson({
        'id': id,
        'user_id': 'guest-device',
        'name': 'Place $id',
        'lat': 48.86,
        'lng': 2.35,
        'created_at': '2026-11-29T10:00:00.000',
        'fingerprint': 'fp-$id',
        'trip_id': tripId,
        'source': 'local',
      });

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    SharedPrefsCache.debugSetInstance(await SharedPreferences.getInstance());
    // Nothing listens here: any request would fail, and so fail the test.
    await Supabase.initialize(
      url: 'http://127.0.0.1:9',
      anonKey: 'test-anon-key',
      authOptions: const FlutterAuthClientOptions(
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
    );
    dir = await Directory.systemTemp.createTemp('voyza_guest_delete');
    Hive.init(dir.path);
    Hive.registerAdapter(OpeningPeriodAdapter());
    Hive.registerAdapter(SavedLocationHiveAdapter());
    repo = LocationRepository();
    await repo.init();
    box = Hive.box<SavedLocation>('locations');
  });

  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  setUp(() async {
    await box.clear();
    await box.putAll({
      'a': place('a', 't1'),
      'b': place('b', 't1'),
      'c': place('c', 't2'),
      'd': place('d', null),
    });
  });

  test('deleting a trip and its places stays on the device', () async {
    expect(Supabase.instance.client.auth.currentUser, isNull);
    await repo.deleteLocationsByTripId('t1');
    expect(box.keys.toSet(), {'c', 'd'});
  });

  test('keeping the places unlinks them from the deleted trip', () async {
    await repo.detachLocationsFromTrip('t1');
    expect(box.get('a')!.tripId, isNull);
    expect(box.get('b')!.tripId, isNull);
    expect(box.get('c')!.tripId, 't2', reason: 'other trips untouched');
    expect(box.length, 4, reason: 'nothing deleted');
    expect(box.get('a')!.source, 'local', reason: 'still uploads at sign-in');
  });
}
