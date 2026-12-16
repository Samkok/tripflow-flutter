import 'dart:math' as math;

import 'package:google_maps_flutter/google_maps_flutter.dart';

/// Where Optimize puts the stops held at a set time (flow plan, step 4).
///
/// Optimize orders the free stops first; each timed stop then goes into
/// that order where the traveller gets there by its time, as late in the
/// day as that still works: the stops before it fill the time until the
/// booking, the ones after it follow it. Travel between places is
/// estimated from the straight line here (no extra Google calls); the day
/// is then routed for real, and the result card says so if a set time is
/// missed after all.

/// A rough door-to-door time for [meters] of straight line: walking in a
/// city ([city]) up to 2 km, a ride beyond that; driving otherwise.
Duration estimateTravel(double meters, {required bool city}) {
  final road = meters * 1.3;
  final double minutes;
  if (city && road <= 2000) {
    minutes = road / 80; // ~4.8 km/h on foot
  } else if (city) {
    minutes = 6 + road / 250; // a ride, ~15 km/h with the waits
  } else {
    minutes = 4 + road / 500; // driving, ~30 km/h door to door
  }
  return Duration(minutes: minutes.ceil());
}

/// One stop held at a set time: [minute] after midnight.
typedef TimedStop<T> = ({T stop, int minute});

/// [sequence] with every [timed] stop put in, earliest time first.
///
/// The day starts at [origin] at [start]. A timed stop goes at a slot
/// from [minSlot] (1 when a first stop is held) up to [maxSlot] (where the
/// day's held end begins: its last stop, the stop it ends at, its stay);
/// a later booking never goes before an earlier one. It takes the latest
/// slot where it is reached by its time; when none is, the earliest, and
/// the routed day then shows the stop as late. Arriving early means
/// waiting: the day goes on from the set time.
List<T> insertTimedStops<T>({
  required List<T> sequence,
  required List<TimedStop<T>> timed,
  required LatLng origin,
  required DateTime start,
  required LatLng Function(T) at,
  required Duration Function(T) stay,
  required Duration Function(LatLng from, LatLng to) travel,
  int minSlot = 0,
  int? maxSlot,
}) {
  final out = List<T>.from(sequence);
  var top = math.min(maxSlot ?? out.length, out.length);
  var low = math.min(minSlot, top);
  final setAt = <int, int>{}; // index in [out] → minute, for the waits
  final sorted = List<TimedStop<T>>.from(timed)
    ..sort((a, b) => a.minute.compareTo(b.minute));
  final day = DateTime(start.year, start.month, start.day);

  for (final t in sorted) {
    final due = day.add(Duration(minutes: t.minute));
    var best = low;
    var cursor = start;
    var here = origin;
    for (var k = 0; k <= top; k++) {
      if (k >= low) {
        final arrival = cursor.add(travel(here, at(t.stop)));
        if (!arrival.isAfter(due)) best = k;
      }
      if (k == top) break;
      // Walk on to out[k]: travel, wait for its set time, stay.
      final next = out[k];
      var arrive = cursor.add(travel(here, at(next)));
      final minute = setAt[k];
      if (minute != null) {
        final booked = day.add(Duration(minutes: minute));
        if (arrive.isBefore(booked)) arrive = booked;
      }
      cursor = arrive.add(stay(next));
      here = at(next);
    }
    out.insert(best, t.stop);
    // Indices at or after the slot move up by one.
    final shifted = <int, int>{
      for (final e in setAt.entries)
        (e.key >= best ? e.key + 1 : e.key): e.value,
    };
    setAt
      ..clear()
      ..addAll(shifted)
      ..[best] = t.minute;
    top += 1;
    low = best + 1;
  }
  return out;
}
