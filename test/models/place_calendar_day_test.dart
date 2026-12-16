import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:voyza/models/saved_location.dart';

/// A place's day must not move when the phone's timezone does. Hive used to
/// keep it as a moment (local midnight where it was written), so after a
/// move west it read back as the evening before: an undated Kyoto trip
/// showed its only place on "Day 0".
void main() {
  group('placeCalendarDay', () {
    test('local midnight is its own day', () {
      expect(placeCalendarDay(DateTime(2026, 5, 2)), DateTime(2026, 5, 2));
    });

    test('a midnight from a timezone to the east rounds up', () {
      // Midnight in Hong Kong, read in Phnom Penh.
      expect(placeCalendarDay(DateTime(2026, 5, 1, 23)), DateTime(2026, 5, 2));
      expect(
          placeCalendarDay(DateTime(2026, 5, 1, 21, 30)), DateTime(2026, 5, 2));
      expect(
          placeCalendarDay(DateTime(2026, 12, 31, 23)), DateTime(2027, 1, 1));
    });

    test('a midnight from a timezone to the west rounds down', () {
      expect(placeCalendarDay(DateTime(2026, 5, 2, 5)), DateTime(2026, 5, 2));
      expect(
          placeCalendarDay(DateTime(2026, 5, 2, 0, 45)), DateTime(2026, 5, 2));
    });

    test('a real clock time keeps its own day', () {
      expect(placeCalendarDay(DateTime(2026, 5, 1, 23, 12, 7, 481)),
          DateTime(2026, 5, 1));
      expect(placeCalendarDay(DateTime(2026, 5, 1, 18, 0, 0, 0, 12)),
          DateTime(2026, 5, 1));
    });

    test('a UTC value is a stored calendar day, handed back as local', () {
      final day = placeCalendarDay(DateTime.utc(2026, 5, 2));
      expect(day, DateTime(2026, 5, 2));
      expect(day.isUtc, isFalse);
    });
  });

  group('Hive storage', () {
    late Directory dir;

    SavedLocation place(
      String id, {
      DateTime? day,
      DateTime? endDay,
    }) =>
        SavedLocation(
          id: id,
          userId: 'guest-device',
          name: 'Kiyomizu-dera $id',
          lat: 34.9949,
          lng: 135.7850,
          createdAt: DateTime(2026, 4, 20, 9, 30),
          fingerprint: 'fp-$id',
          source: 'local',
          tripId: 'kyoto-trip',
          scheduledDate: day,
          scheduledEndDate: endDay,
        );

    // What older builds registered, used here to write and read the raw form.
    void useGeneratedAdapter() =>
        Hive.registerAdapter(SavedLocationAdapter(), override: true);
    void useAppAdapter() =>
        Hive.registerAdapter(SavedLocationHiveAdapter(), override: true);

    Future<SavedLocation?> reopen(String box, String id) async {
      await Hive.box<SavedLocation>(box).close();
      final b = await Hive.openBox<SavedLocation>(box);
      return b.get(id);
    }

    setUpAll(() {
      dir = Directory.systemTemp.createTempSync('voyza_place_days');
      Hive.init(dir.path);
      Hive.registerAdapter(OpeningPeriodAdapter());
      useAppAdapter();
    });

    tearDown(useAppAdapter);

    tearDownAll(() async {
      await Hive.close();
      dir.deleteSync(recursive: true);
    });

    test('days are stored as UTC calendar days and read back as local',
        () async {
      final box = await Hive.openBox<SavedLocation>('stored');
      await box.put('p1',
          place('p1', day: DateTime(2026, 5, 2), endDay: DateTime(2026, 5, 4)));

      useGeneratedAdapter();
      final raw = await reopen('stored', 'p1');
      expect(raw!.scheduledDate, DateTime.utc(2026, 5, 2));
      expect(raw.scheduledDate!.isUtc, isTrue);
      expect(raw.scheduledEndDate, DateTime.utc(2026, 5, 4));

      useAppAdapter();
      final read = await reopen('stored', 'p1');
      expect(read!.scheduledDate, DateTime(2026, 5, 2));
      expect(read.scheduledDate!.isUtc, isFalse);
      expect(read.scheduledEndDate, DateTime(2026, 5, 4));
      expect(read.name, 'Kiyomizu-dera p1');
      expect(read.createdAt, DateTime(2026, 4, 20, 9, 30));
    });

    test('a day an older build wrote in another timezone comes back on its day',
        () async {
      // Older build, phone one hour east: its midnight reads as 23:00 here.
      useGeneratedAdapter();
      final box = await Hive.openBox<SavedLocation>('legacy');
      await box.put(
          'p1',
          place('p1',
              day: DateTime(2026, 5, 1, 23), endDay: DateTime(2026, 5, 3, 23)));
      final before = await reopen('legacy', 'p1');
      // The bug: the old reading put the place a day early.
      expect(
          DateTime(before!.scheduledDate!.year, before.scheduledDate!.month,
              before.scheduledDate!.day),
          DateTime(2026, 5, 1));

      useAppAdapter();
      final read = await reopen('legacy', 'p1');
      expect(read!.scheduledDate, DateTime(2026, 5, 2));
      expect(read.scheduledEndDate, DateTime(2026, 5, 4));
      expect(read.isActiveOnDate(DateTime(2026, 5, 1)), isFalse);
      expect(read.isActiveOnDate(DateTime(2026, 5, 2)), isTrue);
      // A guest who makes an account uploads the right day.
      final json = read.toJson();
      expect(json['scheduled_date'], '2026-05-02T00:00:00.000');
      expect(json['scheduled_end_date'], '2026-05-04T00:00:00.000');
    });

    test('an older row with a real clock time keeps its day', () async {
      useGeneratedAdapter();
      final box = await Hive.openBox<SavedLocation>('clock');
      await box.put(
          'p1', place('p1', day: DateTime(2026, 5, 1, 23, 12, 7, 481)));

      useAppAdapter();
      final read = await reopen('clock', 'p1');
      expect(read!.scheduledDate, DateTime(2026, 5, 1));
    });

    test('a place with no day stays unscheduled', () async {
      final box = await Hive.openBox<SavedLocation>('unscheduled');
      await box.put('p1', place('p1'));
      final read = await reopen('unscheduled', 'p1');
      expect(read!.scheduledDate, isNull);
      expect(read.scheduledEndDate, isNull);
    });
  });
}
