import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/day_plan.dart';
import '../repositories/day_plan_repository.dart';
import 'trip_listener_provider.dart';
import 'map_ui_state_provider.dart' show selectedDateProvider;

/// Saved day orders (flow plan, build step 2). One repository for the app:
/// it holds the phone copies and the live server rows.
final dayPlanRepositoryProvider =
    Provider<DayPlanRepository>((ref) => DayPlanRepository());

/// A trip's saved day plans by day key ('YYYY-MM-DD'). Live: a buddy's
/// change arrives here.
final dayPlansProvider = StreamProvider.autoDispose
    .family<Map<String, DayPlan>, String>((ref, tripId) {
  return ref.watch(dayPlanRepositoryProvider).watch(tripId);
});

/// The plans of the trip on the map; empty with no trip.
final mapTripDayPlansProvider = Provider<Map<String, DayPlan>>((ref) {
  final tripId =
      ref.watch(realtimeActiveTripProvider.select((t) => t.valueOrNull?.id));
  if (tripId == null) return const {};
  return ref.watch(dayPlansProvider(tripId)).valueOrNull ?? const {};
});

/// The plan of the day the map shows, if one was saved.
final selectedDayPlanProvider = Provider<DayPlan?>((ref) {
  final day = ref.watch(selectedDateProvider);
  return ref.watch(mapTripDayPlansProvider)[dayPlanKey(day)];
});
