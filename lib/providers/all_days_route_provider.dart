import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:intl/intl.dart';
import '../core/lines.dart';

import '../models/location_model.dart';
import '../utils/routing_place_id.dart';
import '../providers/map_ui_state_provider.dart';
import '../providers/theme_provider.dart';
import '../providers/trip_listener_provider.dart';
import '../providers/trip_provider.dart';
import 'unvisited_places_provider.dart';
import '../services/google_maps_service.dart';
import '../services/marker_cache_service.dart';
import '../utils/day_visibility.dart';
import '../utils/marker_utils.dart';
import '../utils/polyline_simplify.dart';
import '../utils/trip_dates.dart';
import 'trip_day_labeler_provider.dart';

/// "All days" mode for the map: instead of showing the selected date's route,
/// the map overlays every day of the active trip at once — one route per day,
/// each in its own color. Toggled by the "All" chip in the trip-plan sheet's
/// day strip.
final allDaysModeProvider = StateProvider<bool>((ref) => false);

DateTime _dayKey(DateTime d) => DateTime(d.year, d.month, d.day);

/// One colour per day, from the Lines look (lib/core/lines.dart): the light
/// set, as on paper and the PDF. On screen [tripDayColorsProvider] picks the
/// dark set when the phone is dark. Ten colours; longer trips repeat from
/// day 1, the least confusable reuse since the two days are far apart.
const kDayRouteColors = <Color>[
  Color(0xFFD7263D), // red
  Color(0xFF0057B8), // blue
  Color(0xFF007A53), // green
  Color(0xFFF2A900), // amber
  Color(0xFF6B3FA0), // purple
  Color(0xFF00788A), // teal
  Color(0xFFC2410C), // orange
  Color(0xFFB0246E), // magenta
  Color(0xFF5C6B12), // olive
  Color(0xFF8A5A00), // brown
];

/// The active trip's day axis — the same gap-free day list every other
/// surface uses ([contiguousTripDates]), derived from the trip's declared
/// range plus every location's scheduled dates.
final activeTripDayAxisProvider = Provider<List<DateTime>>((ref) {
  final trip = ref.watch(realtimeActiveTripProvider).valueOrNull;
  final locations = ref.watch(tripProvider.select((s) => s.pinnedLocations));
  if (trip == null && locations.isEmpty) return const <DateTime>[];
  return contiguousTripDates([
    trip?.startDate,
    trip?.endDate,
    for (final loc in locations) ...[
      // Unscheduled rows (null) don't stretch the axis — they live in the
      // bucket, not on a day. contiguousTripDates skips nulls.
      loc.scheduledDate,
      loc.scheduledEndDate,
    ],
  ]);
});

/// Color assignment for each day of the active trip.
///
/// Derived (not stored): the color of a day is its index in the trip's day
/// axis. Because this recomputes whenever the axis changes — a date created,
/// a trip's range updated, a stop rescheduled, a day deleted — the
/// "every day has a different color" invariant re-applies automatically after
/// any such change; there is no stale stored color to fix up.
final tripDayColorsProvider = Provider<Map<DateTime, Color>>((ref) {
  final axis = ref.watch(activeTripDayAxisProvider);
  final palette = ref.watch(themeProvider) == ThemeMode.dark
      ? LinesPalette.dark
      : LinesPalette.light;
  return {
    for (var i = 0; i < axis.length; i++) axis[i]: palette.day(i),
  };
});

/// The active trip's stops grouped per day. ONLY skipped stops are excluded —
/// a done stop is still part of the trip's story, so the whole-trip overview
/// keeps showing it (on the map and in its day's route). Multi-day stays
/// appear on every day they span.
final allDayStopsProvider = Provider<Map<DateTime, List<LocationModel>>>((ref) {
  final axis = ref.watch(activeTripDayAxisProvider);
  final locations = ref.watch(tripProvider.select((s) => s.pinnedLocations));
  // The optimized day keeps its ROUTE order, so its numbers match the
  // single-day map and list; every other day is unordered (and unnumbered).
  final optimized = ref
      .watch(tripProvider.select((s) => s.optimizedLocationsForSelectedDate));
  final optimizedDay =
      optimized.isEmpty ? null : _dayKey(ref.watch(selectedDateProvider));
  // An ended trip's unvisited places are off every day — unless the
  // preview is on, when they are the only stops shown.
  final leftoverIds = ref.watch(endedTripUnvisitedIdsProvider);
  final previewOn = ref.watch(unvisitedPreviewActiveProvider);
  final byDay = <DateTime, List<LocationModel>>{};
  for (final day in axis) {
    final stops = locations
        .where((l) =>
            !l.isSkipped &&
            leftoverIds.contains(l.id) == previewOn &&
            l.isActiveOnDate(day))
        .toList();
    if (optimizedDay != null && day == optimizedDay) {
      final rank = {
        for (var i = 0; i < optimized.length; i++) optimized[i].id: i
      };
      stops.sort(
          (a, b) => (rank[a.id] ?? 1 << 20).compareTo(rank[b.id] ?? 1 << 20));
    }
    if (stops.isNotEmpty) byDay[day] = stops;
  }
  return byDay;
});

/// Days the Entire-trip overlay is NOT drawing — toggled from the map's day
/// legend. Empty = every day. Rebuilt (→ empty) whenever All-days mode flips,
/// so the overview always opens complete and leaving it forgets the
/// selection. Read it through [effectiveHiddenDays]: the map never goes
/// blank.
final hiddenTripDaysProvider = StateProvider<Set<DateTime>>((ref) {
  ref.watch(allDaysModeProvider);
  return const <DateTime>{};
});

/// One row of the map's day legend: a day that has stops, its colour, its
/// label and whether the overlay currently draws it.
class DayLegendEntry {
  final DateTime day;

  /// 1-based position in the trip.
  final int number;
  final Color color;

  /// "Oct 6: 4 places". A trip without dates has nothing but the day
  /// number to tell its days apart, so there it reads "Day 2: 4 places".
  final String label;
  final int stops;
  final bool visible;

  const DayLegendEntry({
    required this.day,
    required this.number,
    required this.color,
    required this.label,
    required this.stops,
    required this.visible,
  });
}

/// The map's day legend, in trip order. Only days that have stops appear —
/// an empty day draws nothing, so there is nothing to toggle.
final tripDayLegendProvider = Provider<List<DayLegendEntry>>((ref) {
  final axis = ref.watch(activeTripDayAxisProvider);
  final stopsByDay = ref.watch(allDayStopsProvider);
  final colors = ref.watch(tripDayColorsProvider);
  final undated = ref.watch(activeTripDayLabelerProvider).tbd;
  final hidden =
      effectiveHiddenDays(ref.watch(hiddenTripDaysProvider), stopsByDay.keys);
  return [
    for (var i = 0; i < axis.length; i++)
      if (stopsByDay[axis[i]] case final stops?)
        DayLegendEntry(
          day: axis[i],
          number: i + 1,
          color: colors[axis[i]] ?? kDayRouteColors[i % kDayRouteColors.length],
          label: [
            undated ? 'Day ${i + 1}' : DateFormat('MMM d').format(axis[i]),
            '${stops.length} ${stops.length == 1 ? 'place' : 'places'}',
          ].join(': '),
          stops: stops.length,
          visible: !hidden.contains(axis[i]),
        ),
  ];
});

/// [allDayStopsProvider] minus the legend-hidden days — what the map, the
/// fit and the share capture actually work with.
final visibleAllDayStopsProvider =
    Provider<Map<DateTime, List<LocationModel>>>((ref) {
  final all = ref.watch(allDayStopsProvider);
  final hidden =
      effectiveHiddenDays(ref.watch(hiddenTripDaysProvider), all.keys);
  if (hidden.isEmpty) return all;
  return {
    for (final e in all.entries)
      if (!hidden.contains(e.key)) e.key: e.value,
  };
});

/// Process-lifetime cache of fetched day-route geometry, keyed by the day's
/// stop signature. Bounded so a long session can't grow it unboundedly.
final Map<String, List<LatLng>> _dayRouteCache = {};

/// Road geometry through [stops] (≥2), in segments of at most
/// [GoogleMapsService.maxIntermediates] free stops per request so days of
/// any length draw. Each segment is optimized internally and ends at a
/// fixed stop the next segment starts from. Empty on any failure — the
/// caller falls back to straight lines.
Future<List<LatLng>> _fetchDayGeometry(List<LocationModel> stops) async {
  const cap = GoogleMapsService.maxIntermediates;
  final out = <LatLng>[];
  var from = stops.first;
  var i = 1;
  while (i < stops.length) {
    final end = i + cap + 1 > stops.length ? stops.length : i + cap + 1;
    final segment = stops.sublist(i, end); // ≤cap intermediates + destination
    final details = await GoogleMapsService.getOptimizedRouteDetails(
      origin: from.coordinates,
      originPlaceId: routingPlaceId(from),
      destination: segment.last,
      waypoints: segment.length > 1
          ? segment.sublist(0, segment.length - 1)
          : const <LocationModel>[],
      optimizeWaypoints: true,
    );
    final pts = (details['routePoints'] as List<LatLng>?) ?? const <LatLng>[];
    if (pts.isEmpty) return const <LatLng>[];
    out.addAll(pts);
    from = segment.last;
    i = end;
  }
  return out;
}

String _daySignature(DateTime day, List<LocationModel> stops) {
  final ids = stops
      .map((l) =>
          '${l.id}:${l.coordinates.latitude.toStringAsFixed(5)},${l.coordinates.longitude.toStringAsFixed(5)}')
      .join('|');
  return '${day.toIso8601String()}#$ids';
}

/// Road-following route geometry for every day of the active trip, fetched
/// when All-days mode is on. Per day:
///   * 0–1 stops → no polyline (markers only),
///   * the currently-optimized day → reuses the in-memory optimized geometry
///     (identical to what the user just saw), and
///   * other days → one Directions call (waypoints optimized, purely visual —
///     nothing is written back), cached by stop signature so re-toggling the
///     mode or unrelated rebuilds never re-bill the API.
/// A failed fetch falls back to straight lines between the day's stops so the
/// overview still reads offline.
final allDayRoutesProvider =
    FutureProvider<Map<DateTime, List<LatLng>>>((ref) async {
  final enabled = ref.watch(allDaysModeProvider);
  if (!enabled) return const {};
  final stopsByDay = ref.watch(allDayStopsProvider);
  if (stopsByDay.isEmpty) return const {};

  // Read (not watch): legPolylines churn is excluded from TripState equality,
  // and we only need a point-in-time snapshot for the reuse check below.
  final tripState = ref.read(tripProvider);
  final optimizedDay = _dayKey(ref.read(selectedDateProvider));
  final hasOptimized =
      tripState.optimizedRoute.isNotEmpty && tripState.legPolylines.isNotEmpty;

  if (_dayRouteCache.length > 48) _dayRouteCache.clear();

  final results = <DateTime, List<LatLng>>{};
  await Future.wait(stopsByDay.entries.map((entry) async {
    final day = entry.key;
    final stops = entry.value;
    if (stops.length < 2) return; // single stop: marker only, no route line

    final signature = _daySignature(day, stops);
    final cached = _dayRouteCache[signature];
    if (cached != null) {
      results[day] = cached;
      return;
    }

    // Reuse the freshly-optimized geometry for the day the user optimized.
    if (hasOptimized && day == optimizedDay) {
      final merged =
          tripState.legPolylines.expand((leg) => leg).toList(growable: false);
      if (merged.isNotEmpty) {
        _dayRouteCache[signature] = merged;
        results[day] = merged;
        return;
      }
    }

    // Days with more stops than one request allows are fetched as
    // consecutive segments in list order — the overview only needs road
    // geometry, not a re-ordering across segments.
    var points = await _fetchDayGeometry(stops);
    if (points.isEmpty) {
      // Offline / API failure: straight segments through the stops.
      points = stops.map((l) => l.coordinates).toList(growable: false);
    }
    _dayRouteCache[signature] = points;
    results[day] = points;
  }));

  return results;
});

/// Styled polylines for All-days mode — every day's route in its assigned
/// color (shadow + main line, mirroring the single-day route styling).
/// Because this watches [tripDayColorsProvider], any color reassignment
/// (day created/updated/removed) restyles the routes automatically.
final allDaysPolylinesProvider = Provider<Set<Polyline>>((ref) {
  if (!ref.watch(allDaysModeProvider)) return const {};
  final routes = ref.watch(allDayRoutesProvider).valueOrNull ?? const {};
  final colors = ref.watch(tripDayColorsProvider);
  final axis = ref.watch(activeTripDayAxisProvider);
  // Legend-hidden days keep their fetched geometry in the cache; they are
  // simply not drawn, so re-showing one costs nothing.
  final shown = ref.watch(visibleAllDayStopsProvider);

  final polylines = <Polyline>{};
  for (final day in axis) {
    if (!shown.containsKey(day)) continue;
    final points = routes[day];
    if (points == null || points.isEmpty) continue;
    final color = colors[day] ?? kDayRouteColors.first;
    final dayId = day.toIso8601String();
    final zBase = 2 * (axis.indexOf(day) + 1);

    // Display-only thinning + no geodesic interpolation: a whole day's
    // road geometry per day, several days at once — every vertex is SDK
    // work on each zoom frame.
    final drawn = simplifyForDisplay(points);
    polylines.add(Polyline(
      polylineId: PolylineId('all_day_${dayId}_shadow'),
      points: drawn,
      color: Colors.black.withValues(alpha: 0.12),
      width: 8,
      startCap: Cap.roundCap,
      endCap: Cap.roundCap,
      jointType: JointType.round,
      geodesic: false,
      zIndex: zBase,
    ));
    polylines.add(Polyline(
      polylineId: PolylineId('all_day_$dayId'),
      points: drawn,
      color: color.withValues(alpha: 0.9),
      width: 6,
      startCap: Cap.roundCap,
      endCap: Cap.roundCap,
      jointType: JointType.round,
      geodesic: false,
      zIndex: zBase + 1,
    ));
  }
  return polylines;
});

/// Separator for all-days marker ids: `allday|<day iso>|<location id>`.
/// '|' can't appear in an ISO date or a UUID, so [locationIdFromAllDaysMarker]
/// can parse the location back out for tap handling.
const kAllDaysMarkerIdPrefix = 'allday|';

String? locationIdFromAllDaysMarker(String markerId) {
  if (!markerId.startsWith(kAllDaysMarkerIdPrefix)) return null;
  final parts = markerId.split('|');
  return parts.length == 3 ? parts[2] : null;
}

/// The day (as the ISO string the id was built with) of an all-days marker.
String? dayIsoFromAllDaysMarker(String markerId) {
  if (!markerId.startsWith(kAllDaysMarkerIdPrefix)) return null;
  final parts = markerId.split('|');
  return parts.length == 3 ? parts[1] : null;
}

/// Markers for All-days mode: the same numbered, name-labeled marker style as
/// single-day view (bitmaps via [MarkerCacheService]), tinted per day. The
/// place name is BAKED INTO the bitmap, so it's always visible next to the
/// pin — independent of the "show place names" info-window toggle. Numbering
/// restarts per day (1..n within each day's stops).
final allDaysMarkersProvider = FutureProvider<Set<Marker>>((ref) async {
  if (!ref.watch(allDaysModeProvider)) return const {};
  final stopsByDay = ref.watch(allDayStopsProvider);
  final colors = ref.watch(tripDayColorsProvider);
  final axis = ref.watch(activeTripDayAxisProvider);
  final isDarkMode = ref.watch(themeProvider) == ThemeMode.dark;

  final markerCache = MarkerCacheService();
  // Numbers only on the day whose route has been optimized (its stops are
  // in route order, see allDayStopsProvider); every other day's pins carry
  // a plain dot — an unordered day has no "stop 3".
  final routeActive =
      ref.watch(tripProvider.select((s) => s.optimizedRoute.isNotEmpty));
  final optimizedDay =
      routeActive ? _dayKey(ref.watch(selectedDateProvider)) : null;

  // Numbering is order-dependent per day → compute all specs synchronously,
  // THEN rasterize every bitmap in PARALLEL. The serial awaits here were
  // why tapping "All" left the map bare for seconds: every location of
  // every day queued one-by-one through the canvas→PNG pipeline.
  final specs = <({
    LocationModel loc,
    DateTime day,
    int number,
    Color color,
    String dayLabel,
  })>[];
  final undated = ref.watch(activeTripDayLabelerProvider).tbd;
  for (final entry in stopsByDay.entries) {
    final day = entry.key;
    final color = colors[day] ?? kDayRouteColors.first;
    final dayIndex = axis.indexOf(day) + 1;
    final dayLabel = undated
        ? 'Day $dayIndex'
        : 'Day $dayIndex · ${DateFormat('MMM d').format(day)}';
    // Done stops render with the done treatment (marker number -2, matching
    // the single-day map) and don't consume a sequence number, so the
    // remaining stops still read 1..n.
    var seq = 0;
    for (final loc in entry.value) {
      if (!loc.isDone) seq++;
      specs.add((
        loc: loc,
        day: day,
        number: loc.isDone ? -2 : seq,
        color: color,
        dayLabel: dayLabel,
      ));
    }
  }

  final results = await Future.wait(specs.map((spec) {
    // Amber + caution line when Google lists no hours for that weekday —
    // a "might", never a verdict (Places hours are often stale).
    final mightBeClosed =
        !undated && !spec.loc.isDone && spec.loc.mightBeClosedOn(spec.day);
    return markerCache.getNumberedMarker(
      isStart: false,
      number: spec.number,
      showNumber: optimizedDay != null && spec.day == optimizedDay,
      name: spec.loc.name,
      backgroundColor: mightBeClosed ? MarkerUtils.warningAmber : spec.color,
      textColor: Colors.white,
      isDarkMode: isDarkMode,
      isSkipped: false,
      isDone: spec.loc.isDone,
      // Day colour wins over status here: a done stop keeps its day's tint
      // (with the check glyph) instead of turning green.
      statusColors: false,
      warningLine:
          mightBeClosed ? 'Might be closed on this date — please check' : null,
    );
  }));

  final markers = <Marker>{};
  for (var i = 0; i < specs.length; i++) {
    final spec = specs[i];
    final result = results[i];
    markers.add(Marker(
      markerId: MarkerId('$kAllDaysMarkerIdPrefix${spec.day.toIso8601String()}'
          '|${spec.loc.id}'),
      position: spec.loc.coordinates,
      icon: result.bitmap,
      anchor: result.anchor,
      infoWindow: InfoWindow(title: spec.loc.name, snippet: spec.dayLabel),
    ));
  }
  return markers;
});

/// The All-days markers for the days the legend shows. Bitmaps are built for
/// every day once ([allDaysMarkersProvider]); hiding a day only filters
/// here, so a toggle is instant and never re-rasterises a pin.
final visibleAllDaysMarkersProvider = Provider<Set<Marker>>((ref) {
  final markers =
      ref.watch(allDaysMarkersProvider).valueOrNull ?? const <Marker>{};
  final all = ref.watch(allDayStopsProvider);
  final hidden =
      effectiveHiddenDays(ref.watch(hiddenTripDaysProvider), all.keys);
  if (hidden.isEmpty) return markers;
  final hiddenIso = {for (final d in hidden) d.toIso8601String()};
  final shown = <Marker>{};
  for (final m in markers) {
    final iso = dayIsoFromAllDaysMarker(m.markerId.value);
    if (iso != null && hiddenIso.contains(iso)) continue;
    shown.add(m);
  }
  return shown;
});
