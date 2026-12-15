import 'dart:async';

import 'package:flutter/material.dart' show TimeOfDay;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voyza/main.dart' show SharedPrefsCache;
import 'package:voyza/models/saved_location.dart';
import 'package:voyza/models/trip.dart';
import 'package:voyza/providers/day_plan_provider.dart';
import 'package:voyza/providers/location_provider.dart';
import 'package:voyza/providers/map_ui_state_provider.dart';
import 'package:voyza/providers/trip_collaborator_provider.dart';
import 'package:voyza/providers/trip_listener_provider.dart';
import 'package:voyza/providers/trip_provider.dart';
import 'package:voyza/providers/trip_simulation_provider.dart';
import 'package:voyza/repositories/day_plan_repository.dart';

/// Flow plan step 3: the start time picked behind "More options" is
/// remembered with the day (for everyone who can edit), and the day's
/// times are planned from it.

final _day = DateTime(2027, 4, 10);

ProviderContainer _container(DayPlanRepository repo, {required bool canEdit}) {
  final rows = StreamController<List<SavedLocation>>.broadcast();
  addTearDown(rows.close);
  final c = ProviderContainer(overrides: [
    realtimeActiveTripProvider.overrideWith((ref) => Stream.value(Trip(
          id: 'kyoto',
          userId: 'owner',
          name: 'Kyoto',
          createdAt: DateTime(2027),
          updatedAt: DateTime(2027),
        ))),
    isTripOwnerProvider.overrideWith((ref, id) async => canEdit),
    userTripPermissionProvider.overrideWith((ref, id) async => 'read'),
    filteredLocationsForMapProvider.overrideWith((ref) => rows.stream),
    dayPlanRepositoryProvider.overrideWithValue(repo),
    selectedDateProvider.overrideWith((ref) => _day),
  ]);
  addTearDown(c.dispose);
  c.read(tripProvider);
  c.listen(selectedDayPlanProvider, (_, __) {});
  c.listen(effectiveTripStartTimeProvider, (_, __) {});
  return c;
}

Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    SharedPrefsCache.debugSetInstance(await SharedPreferences.getInstance());
  });

  test('an editor\'s start time is saved with the day and plans it', () async {
    final repo =
        DayPlanRepository(client: () => null, currentUserId: () => null);
    final c = _container(repo, canEdit: true);
    await _settle();

    await c.read(tripProvider.notifier).setDayStart(8 * 60 + 30);
    await _settle();
    expect((await repo.get('kyoto', _day))?.startMinute, 510);
    expect(c.read(tripStartTimeOverrideProvider), isNull);
    final start = c.read(effectiveTripStartTimeProvider);
    expect([start.hour, start.minute], [8, 30]);

    // "Reset to now" clears it for the day.
    await c.read(tripProvider.notifier).setDayStart(null);
    await _settle();
    expect((await repo.get('kyoto', _day))?.startMinute, isNull);
  });

  test('a view-only member\'s pick stays on their phone for the session',
      () async {
    final repo =
        DayPlanRepository(client: () => null, currentUserId: () => null);
    final c = _container(repo, canEdit: false);
    await _settle();

    await c.read(tripProvider.notifier).setDayStart(10 * 60);
    await _settle();
    expect(await repo.get('kyoto', _day), isNull);
    expect(c.read(tripStartTimeOverrideProvider),
        const TimeOfDay(hour: 10, minute: 0));
    final start = c.read(effectiveTripStartTimeProvider);
    expect([start.hour, start.minute], [10, 0]);
  });
}
