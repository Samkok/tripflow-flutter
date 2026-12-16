import 'package:flutter/foundation.dart';

import '../models/day_plan.dart';
import '../models/optimize_result.dart';
import '../models/stop_hold.dart';
import '../repositories/day_plan_repository.dart';
import 'analytics_service.dart';

/// Changes to a day's saved order made by hand (flow plan, step 3). Both
/// screens use these, for the trip on the map or any other trip; the map
/// redraws a routed day when its plan changes.

/// Saves a stop dropped next to [targetId] (after it when [after]) in
/// [shown], the day's whole order as the person saw it, done and skipped
/// stops included. Returns the saved plan, or null when nothing moved.
Future<DayPlan?> saveDayReorder(
  DayPlanRepository repo, {
  required String tripId,
  required DateTime day,
  required List<String> shown,
  required String movedId,
  required String targetId,
  required bool after,
  required String screen,
}) async {
  final next = moveNextTo(shown, movedId, targetId, after: after);
  if (listEquals(next, shown)) return null;
  final old = await repo.get(tripId, day);
  final plan = reorderedPlan(
      old: old, tripId: tripId, day: day, shown: shown, next: next);
  await repo.save(plan);
  AnalyticsService.instance.dayReordered(screen: screen, routed: plan.routed);
  return plan;
}

/// Puts back the order the day had before its last change. False when
/// there is nothing to undo.
Future<bool> undoDayOrder(
  DayPlanRepository repo, {
  required String tripId,
  required DateTime day,
  required String source,
}) async {
  final old = await repo.get(tripId, day);
  if (old == null) return false;
  final undone = undonePlan(old);
  if (undone == null) return false;
  await repo.save(undone);
  AnalyticsService.instance.dayOrderUndone(source);
  return true;
}

/// "Keep my order" on the card after Optimize: the day goes back to the
/// order it had, its start first, and stays a route, so its numbers and
/// line follow that order. The route Optimize found is kept for Undo.
/// False when the day has no plan any more.
Future<bool> keepYourOrder(
    DayPlanRepository repo, OptimizeResult result) async {
  final plan = await repo.get(result.tripId, result.day);
  if (plan == null) return false;
  await repo.save(plan.withOrder(result.yourOrder, routed: true));
  AnalyticsService.instance.optimizeChoice(
      choice: 'your_order',
      screen: result.screen,
      minutesSaved: result.saved.inMinutes);
  return true;
}

/// Holds [locationId] in place on the day (flow plan, step 4), or lets it
/// go when [hold] is null. A day without a saved plan gets one, with the
/// order it shows unchanged. [screen] = trip_page or map.
Future<DayPlan> saveStopHold(
  DayPlanRepository repo, {
  required String tripId,
  required DateTime day,
  required String locationId,
  required StopHold? hold,
  required String screen,
}) async {
  final old = await repo.get(tripId, day);
  final plan =
      withHold(old ?? DayPlan(tripId: tripId, day: day), locationId, hold);
  await repo.save(plan);
  AnalyticsService.instance
      .stopHeld(kind: hold?.kind.name ?? 'none', screen: screen);
  return plan;
}
