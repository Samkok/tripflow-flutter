import 'package:flutter/foundation.dart';

import '../models/day_plan.dart';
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
