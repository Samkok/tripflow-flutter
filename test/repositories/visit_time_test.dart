import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:voyza/main.dart' show SharedPrefsCache;
import 'package:voyza/models/saved_location.dart';
import 'package:voyza/repositories/location_repository.dart';

/// "Visited 09:34": the tick carries its moment, on the device first (a
/// guest, or a tick made offline, keeps its own time).
void main() {
  late Directory dir;
  late LocationRepository repo;
  late Box<SavedLocation> box;

  SavedLocation place(String id, {bool done = false, DateTime? doneAt}) =>
      SavedLocation(
        id: id,
        userId: 'guest-device',
        name: 'Place $id',
        lat: 38.71,
        lng: -9.14,
        createdAt: DateTime(2027, 4, 1),
        fingerprint: 'fp-$id',
        source: 'local',
        isDone: done,
        doneAt: doneAt,
      );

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
    dir = await Directory.systemTemp.createTemp('voyza_visit_time');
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

  setUp(() => box.clear());

  test('marking a stop visited stamps the moment of the tick', () async {
    await box.put('a', place('a'));
    final before = DateTime.now();
    await repo.updateLocation('a', {'is_done': true});
    final row = box.get('a')!;
    expect(row.isDone, isTrue);
    expect(row.doneAt, isNotNull);
    expect(row.doneAt!.isBefore(before), isFalse);
    expect(row.doneAt!.isAfter(DateTime.now()), isFalse);
  });

  test('an explicit time wins', () async {
    await box.put('a', place('a'));
    final at = DateTime(2027, 4, 15, 9, 34);
    await repo.updateLocation('a', {'is_done': true, 'done_at': at});
    expect(box.get('a')!.doneAt, at);
  });

  test('ticking a stop that was already visited keeps its time', () async {
    final at = DateTime(2027, 4, 15, 9, 34);
    await box.put('a', place('a', done: true, doneAt: at));
    await repo.updateLocation('a', {'is_done': true});
    expect(box.get('a')!.doneAt, at);
  });

  test('un-marking clears the time', () async {
    await box.put('a', place('a', done: true, doneAt: DateTime(2027, 4, 15)));
    await repo.updateLocation('a', {'is_done': false});
    final row = box.get('a')!;
    expect(row.isDone, isFalse);
    expect(row.doneAt, isNull);
  });

  test('the time survives a restart (the Hive adapter stores it)', () async {
    final at = DateTime(2027, 4, 15, 9, 34);
    final other = await Hive.openBox<SavedLocation>('visit_time_reopen');
    await other.put('a', place('a', done: true, doneAt: at));
    await other.close();
    final reopened = await Hive.openBox<SavedLocation>('visit_time_reopen');
    expect(reopened.get('a')!.doneAt, at);
    await reopened.close();
  });
}
