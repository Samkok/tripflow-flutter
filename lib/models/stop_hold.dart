import 'package:flutter/foundation.dart';

import 'day_plan.dart';

/// How a stop is held in place for Optimize (flow plan, step 4).
enum HoldKind { first, last, time }

/// A stop held in place: the day's first stop, its last, or at a set time
/// (a booked dinner, a timed ticket). Optimize arranges the other stops
/// around it. Saved in the day's plan (`holds`, keyed by location id) and
/// shared like the order; members who can edit set it.
@immutable
class StopHold {
  final HoldKind kind;

  /// Minutes after midnight, for [HoldKind.time].
  final int? minute;

  const StopHold.first()
      : kind = HoldKind.first,
        minute = null;
  const StopHold.last()
      : kind = HoldKind.last,
        minute = null;
  const StopHold.at(int this.minute) : kind = HoldKind.time;

  /// Null for anything that is not a hold this build understands, so a
  /// newer build's kinds are ignored rather than misread.
  static StopHold? fromJson(Object? json) {
    if (json is! Map) return null;
    switch (json['kind']) {
      case 'first':
        return const StopHold.first();
      case 'last':
        return const StopHold.last();
      case 'time':
        final m = json['minute'];
        if (m is num && m >= 0 && m < 24 * 60) return StopHold.at(m.toInt());
        return null;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        if (kind == HoldKind.time) 'minute': minute,
      };

  /// "First stop", "Last stop", "At 7:30 PM". [clock] writes a minute of
  /// the day the way the phone shows times.
  String label(String Function(int minute) clock) => switch (kind) {
        HoldKind.first => 'First stop',
        HoldKind.last => 'Last stop',
        HoldKind.time => 'At ${clock(minute!)}',
      };

  @override
  bool operator ==(Object other) =>
      other is StopHold && other.kind == kind && other.minute == minute;

  @override
  int get hashCode => Object.hash(kind, minute);
}

/// The day's holds by location id. With [onDay], only the places still on
/// the day: a hold stays in the plan when its place moves away, and counts
/// again if it comes back.
Map<String, StopHold> holdsOf(DayPlan? plan, {Iterable<String>? onDay}) {
  if (plan == null || plan.holds.isEmpty) return const {};
  final keep = onDay?.toSet();
  return {
    for (final e in plan.holds.entries)
      if (keep == null || keep.contains(e.key))
        if (StopHold.fromJson(e.value) case final hold?) e.key: hold,
  };
}

/// [plan] with [locationId] held by [hold], or let go when null. A day has
/// one first stop and one last stop: holding another takes the mark from
/// the one that had it. The order does not change, so the Undo of an
/// earlier reorder is dropped (it would undo the wrong change).
DayPlan withHold(DayPlan plan, String locationId, StopHold? hold) {
  final next = <String, dynamic>{};
  for (final e in plan.holds.entries) {
    if (e.key == locationId) continue;
    final other = StopHold.fromJson(e.value);
    if (hold != null &&
        hold.kind != HoldKind.time &&
        other?.kind == hold.kind) {
      continue;
    }
    next[e.key] = e.value;
  }
  if (hold != null) next[locationId] = hold.toJson();
  return plan.copyWith(holds: next, previousOrder: null, previousRouted: null);
}

/// Whether [order] (a day's visit order, its start first) keeps [holds]:
/// a stop held first comes first after the start (or is the start), one
/// held last comes last. A stop held at a set time never counts as kept:
/// an order made without it was not fitted to the time.
bool heldOrderKept(List<String> order, Map<String, StopHold> holds) {
  for (final e in holds.entries) {
    final i = order.indexOf(e.key);
    if (i == -1) continue;
    switch (e.value.kind) {
      case HoldKind.first:
        if (i > 1) return false;
      case HoldKind.last:
        if (i != order.length - 1) return false;
      case HoldKind.time:
        return false;
    }
  }
  return true;
}

/// The day's holds as one string, the same whatever order they were
/// saved in: tells whether the holds changed since something was worked
/// out with them (the Optimize result card).
String holdsKeyOf(DayPlan? plan) {
  final holds = holdsOf(plan);
  final ids = holds.keys.toList()..sort();
  return [
    for (final id in ids)
      '$id=${holds[id]!.kind.name}${holds[id]!.minute ?? ''}',
  ].join(',');
}
