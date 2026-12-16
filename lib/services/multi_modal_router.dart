import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../models/location_model.dart';
import '../models/stop_hold.dart';
import '../models/transit_fare.dart';
import '../utils/routing_place_id.dart';
import 'google_maps_service.dart';
import 'hold_planner.dart';
import 'timing_simulation.dart' show transitWait;

/// One routed leg of an itinerary, in whatever mode the ladder (or the user)
/// chose. `mode` ∈ drive | walk | bicycle | two_wheeler | transit | direct
/// ('direct' = no route found in any mode → straight-line fallback, so the
/// itinerary NEVER silently loses a leg — the Venice bug this replaces).
class LegRoute {
  const LegRoute({
    required this.points,
    required this.duration,
    required this.distance,
    required this.mode,
    this.transit,
    this.steps,
    this.departureTime,
    this.arrivalTime,
    this.description,
    this.fare,
  });

  final List<LatLng> points;
  final Duration duration;
  final double distance;
  final String mode;
  final List<Map<String, dynamic>>? transit;

  /// Transit legs only: drawable geometry runs ({mode: WALK|TRANSIT, points,
  /// lineColor?}) so the map styles the walking approach apart from the ride.
  final List<Map<String, dynamic>>? steps;
  final String? departureTime;
  final String? arrivalTime;

  /// The itinerary's price when Google publishes one (transit only).
  final TransitFare? fare;

  /// Route-options rows: Google's differentiator ("via Tai Po Rd").
  final String? description;
}

/// The routed itinerary in the exact shape trip_provider consumed from the
/// single-mode service — routePoints / legDetails / legPolylines — with the
/// legDetails maps carrying additive multi-modal keys:
///   mode, fromId, toId, transit (segment list), departureTime, arrivalTime.
class MultiModalRouter {
  MultiModalRouter._();

  // ── Ladder thresholds (meters) ──────────────────────────────────────────
  /// Straight-line shortcut below which walking always wins with no extra
  /// API call. DERIVED from the user's max-walk preference at ×0.8 (city
  /// routes run ~25% longer than the crow flies, so 0.8× straight ≈ the
  /// preferred routed maximum). This 800 is only the default-pref value.
  static const double walkAlwaysMeters = 800;

  /// In city (walk-anchored) trips, legs at/above this try transit.
  static const double transitFromMeters = 1200;

  /// A trip anchors to WALK when every consecutive hop is under this —
  /// the "walking city" signature (Venice, old towns).
  static const double cityHopMeters = 3000;

  /// Walking legs longer than this fall through to drive when transit
  /// found nothing — 45 min on foot is past most people's tolerance.
  static const Duration maxComfortableWalk = Duration(minutes: 45);

  /// In NON-walking styles a walk beyond this is "too long": the user
  /// picked transit/car precisely to avoid long walks. DEFAULT for the
  /// user-tunable "Max walk between stops" preference (LegModePrefs);
  /// the live value arrives via routeItinerary's [maxWalkMeters].
  static const double longWalkMeters = 1000;

  /// Free stops per Google request — the SEGMENT size, not a day cap. A
  /// day with more stops is routed as consecutive segments of this many
  /// (see [routeItinerary]); there is no limit on stops per day any more.
  static const int routeSegmentStops = GoogleMapsService.maxIntermediates;

  // ── Leg cache ───────────────────────────────────────────────────────────
  // Session-scoped: keyed by endpoints+mode (+30-min departure band for
  // transit, whose results are schedule-dependent). Re-optimizes and mode
  // experiments become free; capped LRU so memory stays bounded.
  static final LinkedHashMap<String, LegRoute> _cache = LinkedHashMap();
  static const int _maxCacheEntries = 300;

  static String _cacheKey(
    LatLng a,
    LatLng b,
    String mode,
    DateTime? dep, {
    String? aPlaceId,
    String? bPlaceId,
  }) {
    final band = (mode == 'transit' && dep != null)
        ? (dep.millisecondsSinceEpoch ~/ (30 * 60 * 1000)).toString()
        : '-';
    String pt(LatLng p) =>
        '${p.latitude.toStringAsFixed(5)},${p.longitude.toStringAsFixed(5)}';
    // Place ids are part of the key: the same coordinates route differently
    // with and without them (access point vs nearest road).
    return '${pt(a)}|${pt(b)}|$mode|$band|${aPlaceId ?? ''}>${bPlaceId ?? ''}';
  }

  static void _cachePut(String key, LegRoute leg) {
    _cache.remove(key);
    _cache[key] = leg;
    while (_cache.length > _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  static double _meters(LatLng a, LatLng b) => Geolocator.distanceBetween(
      a.latitude, a.longitude, b.latitude, b.longitude);

  // ── Single leg (also used by the per-leg override flow) ─────────────────
  static Future<LegRoute?> routeSingleLeg({
    required LatLng from,
    required LatLng to,
    required String mode,
    DateTime? departureTime,
    // Google place ids of the endpoints (see [routingPlaceId]); null
    // routes to the coordinates.
    String? fromPlaceId,
    String? toPlaceId,
  }) async {
    final key = _cacheKey(from, to, mode, departureTime,
        aPlaceId: fromPlaceId, bPlaceId: toPlaceId);
    final cached = _cache[key];
    if (cached != null) return cached;

    var leg = await _fetchSingle(from, to, mode, departureTime,
        fromPlaceId: fromPlaceId, toPlaceId: toPlaceId);

    // Transit schedule-miss retry: an itinerary whose clock has drifted
    // into the night (default stays add up) queries a REAL "no service at
    // 2 AM" answer — while the same pair rides fine at midday. In a
    // planner, a ride that exists beats "not found": retry once at a
    // neutral near-now departure. Whether the PLAN runs too late remains
    // the timing-warnings system's story to tell.
    if (leg == null && mode == 'transit' && departureTime != null) {
      final soon = DateTime.now().add(const Duration(minutes: 10));
      if (departureTime.difference(soon).abs() > const Duration(hours: 2)) {
        leg = await _fetchSingle(from, to, mode, soon,
            fromPlaceId: fromPlaceId, toPlaceId: toPlaceId);
      }
    }

    if (leg != null) _cachePut(key, leg);
    return leg;
  }

  static Future<LegRoute?> _fetchSingle(
    LatLng from,
    LatLng to,
    String mode,
    DateTime? departureTime, {
    String? fromPlaceId,
    String? toPlaceId,
  }) async {
    final res = await GoogleMapsService.getOptimizedRouteDetails(
      origin: from,
      originPlaceId: fromPlaceId,
      destination: LocationModel(
        id: '_leg_dest',
        name: '',
        address: '',
        coordinates: to,
        placeId: toPlaceId,
        addedAt: DateTime.fromMillisecondsSinceEpoch(0),
      ),
      optimizeWaypoints: false,
      mode: mode,
      departureTime: departureTime,
    );
    if (res['status'] != 'ok') return null;
    final details = res['legDetails'] as List<Map<String, dynamic>>;
    final polys = res['legPolylines'] as List<List<LatLng>>;
    if (details.isEmpty || polys.isEmpty || polys.first.isEmpty) return null;

    final transitLists = res['legTransit'] as List<List<Map<String, dynamic>>?>;
    final transit = transitLists.isEmpty ? null : transitLists.first;
    // A "transit" result with no ride is a walk in costume (even the
    // alternative-selection upstream found no vehicle). Returning null here
    // makes the ladder fall through honestly AND the leg sheet's
    // availability probe disable the Transit chip for this leg.
    if (mode == 'transit' && (transit == null || transit.isEmpty)) {
      return null;
    }
    final stepLists = res['legSteps'] as List<List<Map<String, dynamic>>?>?;
    final steps =
        (stepLists == null || stepLists.isEmpty) ? null : stepLists.first;
    final leg = LegRoute(
      points: polys.first,
      duration: details.first['duration'] as Duration,
      distance: (details.first['distance'] as num).toDouble(),
      mode: mode,
      transit: (transit == null || transit.isEmpty) ? null : transit,
      steps: (steps == null || steps.isEmpty) ? null : steps,
      departureTime:
          transit?.isNotEmpty == true ? transit!.first['departureTime'] : null,
      arrivalTime:
          transit?.isNotEmpty == true ? transit!.last['arrivalTime'] : null,
      fare: TransitFare.fromJson(details.first['fare']),
    );
    return leg;
  }

  // Route-options cache: the ranked alternatives list per (pair, mode,
  // departure band). Small — each entry is ≤4 routes; user-intent driven
  // (fetched only when the leg sheet opens).
  static final LinkedHashMap<String, List<LegRoute>> _altCache =
      LinkedHashMap();

  /// Ranked route OPTIONS for one leg in one mode: Google's default first
  /// (the recommended one), up to 3 alternates after. Transit keeps only
  /// vehicle-boarding options; the schedule-miss retry applies. Empty list
  /// = nothing routed (caller shows its quiet empty state).
  static Future<List<LegRoute>> fetchLegAlternatives({
    required LatLng from,
    required LatLng to,
    required String mode,
    DateTime? departureTime,
    String? fromPlaceId,
    String? toPlaceId,
    // true = ask Google again even when this leg was fetched a moment ago:
    // the sheet's refresh. Suggestions change with the clock (the next
    // departure, a disruption), and the half-hour cache band would
    // otherwise hand the old answer back.
    bool refresh = false,
  }) async {
    final key =
        'alt|${_cacheKey(from, to, mode, departureTime, aPlaceId: fromPlaceId, bPlaceId: toPlaceId)}';
    final cached = refresh ? null : _altCache[key];
    if (cached != null) return cached;

    Future<List<LegRoute>> fetch(DateTime? dep) async {
      final res = await GoogleMapsService.getOptimizedRouteDetails(
        origin: from,
        originPlaceId: fromPlaceId,
        destination: LocationModel(
          id: '_leg_dest',
          name: '',
          address: '',
          coordinates: to,
          placeId: toPlaceId,
          addedAt: DateTime.fromMillisecondsSinceEpoch(0),
        ),
        optimizeWaypoints: false,
        mode: mode,
        departureTime: dep,
        includeAlternatives: true,
      );
      if (res['status'] != 'ok') return const [];
      final raw =
          (res['alternativeRoutes'] as List?)?.cast<Map<String, dynamic>>() ??
              const [];
      final out = <LegRoute>[];
      // Transit "alternatives" are often the SAME journey at successive
      // departures (metro every 5 min = 3 identical rows shifted by
      // headway). Dedupe by journey identity — line + board/alight stops
      // per ride — keeping the first (Google's rank, earliest departure).
      // Roads dedupe by via-description + rounded facts.
      final seenSignatures = <String>{};
      for (final r in raw) {
        final transit = (r['transit'] as List?)?.cast<Map<String, dynamic>>();
        // Same honesty rule as single fetches: a "transit" option with no
        // ride is a walk in costume — not an option in this list.
        if (mode == 'transit' && (transit == null || transit.isEmpty)) {
          continue;
        }
        final signature = (transit != null && transit.isNotEmpty)
            ? transit
                .map((s) =>
                    '${s['lineShort']}|${s['boardStop']}|${s['alightStop']}')
                .join('>')
            : '${r['description'] ?? ''}|'
                '${(r['duration'] as Duration).inMinutes}|'
                '${(((r['distance'] as num) / 100)).round()}';
        if (!seenSignatures.add(signature)) continue;
        final steps = (r['steps'] as List?)?.cast<Map<String, dynamic>>();
        out.add(LegRoute(
          points: (r['points'] as List).cast<LatLng>(),
          duration: r['duration'] as Duration,
          distance: (r['distance'] as num).toDouble(),
          mode: mode,
          transit: (transit == null || transit.isEmpty) ? null : transit,
          steps: (steps == null || steps.isEmpty) ? null : steps,
          departureTime: transit?.isNotEmpty == true
              ? transit!.first['departureTime'] as String?
              : null,
          arrivalTime: transit?.isNotEmpty == true
              ? transit!.last['arrivalTime'] as String?
              : null,
          description: r['description'] as String?,
          fare: TransitFare.fromJson(r['fare']),
        ));
        if (out.length >= 4) break;
      }
      return out;
    }

    var options = await fetch(departureTime);
    if (options.isEmpty && mode == 'transit' && departureTime != null) {
      final soon = DateTime.now().add(const Duration(minutes: 10));
      if (departureTime.difference(soon).abs() > const Duration(hours: 2)) {
        options = await fetch(soon);
      }
    }

    _altCache[key] = options;
    while (_altCache.length > 60) {
      _altCache.remove(_altCache.keys.first);
    }
    return options;
  }

  /// One A→B leg through the AUTO ladder — used by the From→To route
  /// preview so it stops defaulting to the car. Honors a stored per-leg
  /// override first, then: trivial hop → walk; walk within the user's
  /// max-walk preference → walk; else transit → drive → whatever routed.
  /// Returns null only when nothing routes in any mode.
  static Future<LegRoute?> routeLegSmart({
    required LatLng from,
    required LatLng to,
    String? overrideMode,
    double maxWalkMeters = longWalkMeters,
    DateTime? departureTime,
    String? fromPlaceId,
    String? toPlaceId,
  }) async {
    Future<LegRoute?> f(String m) => routeSingleLeg(
          from: from,
          to: to,
          mode: m,
          departureTime: departureTime,
          fromPlaceId: fromPlaceId,
          toPlaceId: toPlaceId,
        ).catchError((Object e) {
          debugPrint('routeLegSmart $m failed: $e');
          return null;
        });

    if (overrideMode != null) {
      // Same rule as the itinerary ladder: a REMEMBERED transit override
      // only replays while its station walks fit the CURRENT max-walk
      // tolerance; past that the car takes the leg (choice kept, not
      // deleted — raising the slider re-honors it).
      if (overrideMode == 'transit') {
        final t = await f('transit');
        if (t != null && _transitWalkOk(t, maxWalkMeters)) return t;
        return await f('drive') ?? t ?? await f('walk');
      }
      return await f(overrideMode) ?? await f('drive') ?? await f('walk');
    }

    final d = _meters(from, to);
    final derivedWalkAlways = maxWalkMeters * 0.8;
    final walkAlwaysStraight = derivedWalkAlways < walkAlwaysMeters
        ? derivedWalkAlways
        : walkAlwaysMeters;
    if (d < walkAlwaysStraight) {
      return await f('walk') ?? await f('drive');
    }
    final walk = await f('walk');
    if (walk != null &&
        walk.distance <= maxWalkMeters &&
        walk.duration <= maxComfortableWalk) {
      return walk;
    }
    // Same rule as the itinerary ladder: a transit itinerary only wins
    // when its station access/egress walking also fits the tolerance —
    // otherwise drive, keeping the over-walk ride as a fallback.
    final transit = await f('transit');
    if (transit != null && _transitWalkOk(transit, maxWalkMeters)) {
      return transit;
    }
    return await f('drive') ?? transit ?? walk;
  }

  static LegRoute _directFallback(LatLng from, LatLng to) => LegRoute(
        points: [from, to],
        duration: Duration.zero,
        distance: _meters(from, to),
        mode: 'direct',
      );

  /// The longest single WALKING run inside a transit leg, in meters —
  /// measured from the run's own geometry (steps carry points, not
  /// distance; a polyline sum tracks the routed length closely enough for
  /// a tolerance check).
  static double _longestTransitWalkMeters(LegRoute leg) {
    var longest = 0.0;
    for (final run in leg.steps ?? const <Map<String, dynamic>>[]) {
      if (run['mode'] != 'WALK') continue;
      final pts = (run['points'] as List?)?.cast<LatLng>() ?? const <LatLng>[];
      var m = 0.0;
      for (var i = 1; i < pts.length; i++) {
        m += _meters(pts[i - 1], pts[i]);
      }
      if (m > longest) longest = m;
    }
    return longest;
  }

  /// Whether a transit itinerary's internal walking (station access,
  /// egress, transfers) respects the user's max-walk tolerance. A "ride"
  /// that opens with a 1.5 km march to the stop is a walk in costume —
  /// the ladder must judge that walk by the same rule it applies to whole
  /// walking legs, and prefer the car instead when it fails.
  ///
  /// Legs without step data pass: old cache entries carry no runs, and a
  /// missing field must not read as "too far".
  static bool _transitWalkOk(LegRoute leg, double maxWalkMeters) =>
      _longestTransitWalkMeters(leg) <= maxWalkMeters;

  // ── The itinerary pipeline ──────────────────────────────────────────────
  /// Routes the (already ordered — ordering is VoyZa's own optimizer) stops:
  ///  1. ONE chain call in the anchor mode gives every leg a baseline.
  ///  2. The ladder picks each leg's target mode (overrides win).
  ///  3. Only ladder-divergent legs get individual calls, cache-first, with
  ///     failure cascades so a leg always ends with SOME geometry.
  /// Sequential on purpose: transit departure times chain off cumulative
  /// arrival + stay, and n≤~15 legs keeps worst-case latency acceptable.
  static Future<Map<String, dynamic>> routeItinerary({
    required LatLng origin,
    required String originId,
    // The origin's Google place id when it is a saved place (null for the
    // device's position) — see [routingPlaceId].
    String? originPlaceId,
    required List<LocationModel> orderedStops,
    required String profile, // 'auto' | 'walk' | 'drive'
    required DateTime departureAnchor,
    // How long the day stays at its origin before the first leg: the start
    // stop's own visit when the day starts AT a stop still to see (the
    // list's times count it). Zero for the phone's position or a stop
    // already done. Transit departures are asked for from the end of it.
    Duration originStay = Duration.zero,
    Map<String, String> legModeOverrides = const {},
    bool transitEnabled = true,
    // The user's "Max walk between stops" preference, in ROUTED meters.
    // Governs every walking tolerance except the explicit walking style
    // (choosing to walk means walking) and per-leg manual overrides.
    double maxWalkMeters = longWalkMeters,
    // Loop home: when the day STARTS at the accommodation, it isn't in
    // [orderedStops] — this appends a final routed leg from the last stop
    // back to it. (An accommodation that IS a stop already gets pinned as
    // the destination by the scoring above — no return leg needed.)
    LocationModel? returnTo,
    // The user's explicit "end the day at" stop (must be in [orderedStops]):
    // visited LAST among the stops. With an accommodation ending still in
    // play (in-list accommodation or [returnTo]), the route continues from
    // it to the accommodation — "final, then home".
    String? finalStopId,
    // Whether an IN-LIST accommodation is pinned as the day's end. OFF =
    // the user chose not to return: it becomes an ordinary stop and the day
    // ends wherever the route does. (Callers also withhold [returnTo] when
    // OFF, so start-at-hotel days get no return leg either.)
    bool endAtAccommodation = true,
    // A saved order (flow plan, step 2): route the stops exactly as given.
    // No travel-time reordering, no far-point or accommodation ending:
    // the order already says where the day ends. Loop home ([returnTo])
    // still appends the ride back.
    bool keepOrder = false,
    // Stops held in place (flow plan, step 4), by location id: the first
    // stop, the last, or at a set time. The other stops are ordered around
    // them; see [_routeAroundHolds]. With [keepOrder] they move nothing,
    // but a set time still times the clock: a stop reached early is
    // waited for, as the list's times do.
    Map<String, StopHold> holds = const {},
    // Only the visit order: returns {'orderedStops': ...} once the stops
    // are ordered, without routing the legs (the holds path orders the
    // free stops this way, then routes the whole day once).
    bool orderOnly = false,
    void Function(int done, int total)? onLegProgress,
  }) async {
    // The walk-always shortcut LOWERS with a small max-walk preference but
    // never rises above its 800 m "trivial hop" meaning — a 3 km tolerance
    // must not make Road-trip mode walk 2.4 km hops (the preference is a
    // ceiling, not an eagerness to walk; long walking only extends through
    // the routed checks in the auto-city and transit ladders).
    final derivedWalkAlways = maxWalkMeters * 0.8;
    final walkAlwaysStraight = derivedWalkAlways < walkAlwaysMeters
        ? derivedWalkAlways
        : walkAlwaysMeters;
    if (orderedStops.isEmpty) {
      return {
        'routePoints': <LatLng>[],
        'waypointOrder': <int>[],
        'legDetails': <Map<String, dynamic>>[],
        'legPolylines': <List<LatLng>>[],
        'anchorMode': 'drive',
      };
    }

    // Anchor mode: explicit profile wins; auto sniffs the trip's scale.
    final probe = <LatLng>[origin, ...orderedStops.map((s) => s.coordinates)];
    final maxHop = [
      for (var i = 0; i < orderedStops.length; i++)
        _meters(probe[i], probe[i + 1])
    ].fold<double>(0, (m, d) => d > m ? d : m);
    final isCity = switch (profile) {
      'walk' => true,
      'drive' => false,
      _ => maxHop <= cityHopMeters,
    };
    final anchorMode = isCity ? 'walk' : 'drive';

    // The clock leaves the origin once its own visit is over, as the day's
    // times on the list do (timing_simulation.dart).
    final leaveOrigin = departureAnchor.add(originStay);

    if (!keepOrder && !orderOnly && holds.isNotEmpty) {
      final around = await _routeAroundHolds(
        origin: origin,
        originId: originId,
        originPlaceId: originPlaceId,
        orderedStops: orderedStops,
        holds: holds,
        profile: profile,
        departureAnchor: leaveOrigin,
        legModeOverrides: legModeOverrides,
        transitEnabled: transitEnabled,
        maxWalkMeters: maxWalkMeters,
        returnTo: returnTo,
        finalStopId: finalStopId,
        endAtAccommodation: endAtAccommodation,
        isCity: isCity,
        onLegProgress: onLegProgress,
      );
      if (around != null) return around;
    }

    // 1) ORDER + route in one call: Google's optimizeWaypointOrder is a
    //    real travel-time TSP (roads, rivers, one-ways), replacing the old
    //    client heuristic whose within-cluster order was just the order the
    //    user ADDED places ("visit 2 then walk back to 3"). The day is
    //    open-ended, and the API needs a fixed destination — the stop
    //    farthest from the start plays that role (days naturally end at
    //    the far point). The client heuristic's order remains the input —
    //    and the fallback when this call fails.
    var stops = List<LocationModel>.from(orderedStops);

    // ── The day's END sequence ("tail"), visited after the free stops ────
    //   [finalStop?] → [endAcc?] → (returnTo, appended by the loop-home block)
    // finalStop = the user's explicit last stop. endAcc = an in-list
    // accommodation when the day ends there (endAtAccommodation). Whichever
    // comes first in that sequence is the TSP destination; the rest are
    // appended as extra legs and resolved by the same per-leg ladder.
    LocationModel? finalStop;
    if (finalStopId != null && !keepOrder) {
      final i = stops.indexWhere((s) => s.id == finalStopId);
      if (i != -1) finalStop = stops.removeAt(i);
    }
    LocationModel? endAcc;
    if (endAtAccommodation && !keepOrder) {
      // Hotel-change day with two accommodations: the one farther from the
      // start is where the night is spent.
      var bestIdx = -1;
      var bestD = double.negativeInfinity;
      for (var i = 0; i < stops.length; i++) {
        if (!stops[i].isAccommodation) continue;
        final d = _meters(origin, stops[i].coordinates);
        if (d > bestD) {
          bestD = d;
          bestIdx = i;
        }
      }
      if (bestIdx != -1) endAcc = stops.removeAt(bestIdx);
    }
    // The TSP destination: the first element of the tail, if any.
    final pinnedDest = finalStop ?? endAcc;
    // Tail legs beyond the destination (only "final → accommodation").
    final tailRest = <LocationModel>[
      if (finalStop != null && endAcc != null) endAcc,
    ];
    if (pinnedDest != null) stops.add(pinnedDest);

    var legCount = stops.length;
    List<LegRoute?> chain = List.filled(legCount, null, growable: true);
    var chainMode = anchorMode;
    var chainReady = false;

    LegRoute legFrom(Map<String, dynamic> det, List<LatLng> pol, String m) =>
        LegRoute(
          points: pol,
          duration: det['duration'] as Duration,
          distance: (det['distance'] as num).toDouble(),
          mode: m,
        );

    // Fixed destination for the day: the ACCOMMODATION when there is one —
    // you end where you sleep — otherwise the stop farthest from the start
    // (open-ended days naturally end at the far point). On a hotel-change
    // day with two accommodations, the one farther from the start wins:
    // that's where the night is spent. Moving the chosen stop to the END of
    // the list makes every path honor it — the TSP call pins it as the
    // destination, and the fallback/2-stop chains simply route to it last.
    //
    // Skipped entirely on loop-home days (returnTo != null): the return
    // point IS the destination there, and pinning the far stop instead
    // froze the order into an open path with a stapled backtrack home
    // (Taiwan loop: …Kaohsiung → Taitung → Kenting → home instead of
    // …Kenting → Taitung → home up the other coast). The TSP below closes
    // the loop properly, with every stop free to move.
    //
    // An explicit end (the user's final stop, or the in-list accommodation
    // extracted above) already sits at stops.last — the far-point rule only
    // applies when nothing else decides the ending. Accommodations left in
    // the list (endAtAccommodation OFF) are ordinary stops here.
    final loopHome = returnTo != null;
    // Closed tour (every stop free, destination = home) only when nothing
    // pins an explicit end; with a final stop the day is an open path to it
    // and the loop-home block appends the ride home afterwards.
    final closedTour = loopHome && pinnedDest == null;
    if (!keepOrder && !loopHome && pinnedDest == null && stops.length >= 2) {
      var destIdx = 0;
      var destScore = double.negativeInfinity;
      for (var i = 0; i < stops.length; i++) {
        final score = _meters(origin, stops[i].coordinates);
        if (score > destScore) {
          destScore = score;
          destIdx = i;
        }
      }
      final chosen = stops.removeAt(destIdx);
      stops.add(chosen);
    }

    if (!keepOrder && (stops.length > 2 || (closedTour && stops.length == 2))) {
      // Closed tour: destination = home and EVERY stop is a free
      // intermediate, so Google solves the loop. Open day: the last stop
      // (final / accommodation / far point) is the pinned destination.
      final dest = closedTour ? returnTo : stops.last;
      final inter = closedTour ? stops : stops.sublist(0, stops.length - 1);
      // Google caps ONE request at [routeSegmentStops] free stops. Longer
      // days are routed as consecutive SEGMENTS along the client heuristic's
      // macro order (cluster → nearest neighbour): each segment's internal
      // order is still Google's travel-time TSP, and a segment's last stop
      // is pinned as its end so the segments chain seamlessly into the
      // next. One segment = the classic single call. This replaced the old
      // 25-stop refusal — a day can now hold any number of stops.
      const cap = routeSegmentStops;
      final segmentCount = inter.isEmpty ? 1 : (inter.length + cap - 1) ~/ cap;
      final orderedAll = <LocationModel>[];
      final legsAll = <LegRoute>[];
      var segOrigin = origin;
      var segOriginPlaceId = originPlaceId;
      var allOk = true;
      for (var c = 0; c < segmentCount && allOk; c++) {
        final segEnd =
            (c + 1) * cap > inter.length ? inter.length : (c + 1) * cap;
        final segment = inter.sublist(c * cap, segEnd);
        final isLast = c == segmentCount - 1;
        // Last segment: the day's real destination (open day: the pinned
        // last stop; closed tour: home). Earlier segments: their own last
        // stop, so the next segment starts exactly where this one ends.
        final LocationModel segDest = isLast ? dest : segment.last;
        final segInter =
            isLast ? segment : segment.sublist(0, segment.length - 1);
        final res = await GoogleMapsService.getOptimizedRouteDetails(
          origin: segOrigin,
          originPlaceId: segOriginPlaceId,
          destination: segDest,
          waypoints: segInter,
          optimizeWaypoints: true,
          mode: anchorMode,
        );
        if (res['status'] != 'ok') {
          allOk = false;
          break;
        }
        final det = res['legDetails'] as List<Map<String, dynamic>>;
        final pol = res['legPolylines'] as List<List<LatLng>>;
        final order = (res['waypointOrder'] as List).cast<int>();
        if (det.length != segInter.length + 1 ||
            order.length != segInter.length) {
          allOk = false;
          break;
        }
        // Closed tour, last segment: the response's LAST leg (final stop →
        // accommodation) is deliberately not kept — the dedicated return-leg
        // block below re-routes it with the full ladder/override/clock
        // treatment. Only the ORDER (and the stop-to-stop leg geometry)
        // comes from this call.
        final keepDest = !(isLast && closedTour);
        final segOrdered = <LocationModel>[
          for (final k in order) segInter[k],
          if (keepDest) segDest,
        ];
        for (var i = 0; i < segOrdered.length; i++) {
          legsAll.add(legFrom(det[i], pol[i], anchorMode));
        }
        orderedAll.addAll(segOrdered);
        final segLast = segOrdered.isNotEmpty ? segOrdered.last : segDest;
        segOrigin = segLast.coordinates;
        segOriginPlaceId = routingPlaceId(segLast);
      }
      if (allOk) {
        stops = orderedAll;
        chain = legsAll;
        chainReady = true;
      }
    }

    if (orderOnly)
      return {
        'orderedStops': [...stops, ...tailRest]
      };

    // Fallback chain (and the ≤2-stop case, where order is trivial): route
    // along the given order; anchor fails wholesale (drive in Venice / walk
    // across a bay) → try the opposite base mode before going leg-by-leg.
    if (!chainReady) {
      Future<bool> tryChain(String m) async {
        final res = await GoogleMapsService.getOptimizedRouteDetails(
          origin: origin,
          originPlaceId: originPlaceId,
          destination: stops.last,
          waypoints: legCount > 1 ? stops.sublist(0, legCount - 1) : const [],
          optimizeWaypoints: false,
          mode: m,
        );
        if (res['status'] != 'ok') return false;
        final det = res['legDetails'] as List<Map<String, dynamic>>;
        final pol = res['legPolylines'] as List<List<LatLng>>;
        if (det.length != legCount) return false;
        chain = [for (var i = 0; i < legCount; i++) legFrom(det[i], pol[i], m)];
        return true;
      }

      chainMode = anchorMode;
      if (!await tryChain(anchorMode)) {
        chainMode = anchorMode == 'walk' ? 'drive' : 'walk';
        if (!await tryChain(chainMode)) {
          chain = List.filled(legCount, null); // full per-leg routing below
          chainMode = anchorMode;
        }
      }
    }

    // Tail legs beyond the TSP destination ("final → accommodation"): no
    // chain geometry yet — the per-leg ladder below routes them like any
    // other leg (overrides honored, clock-chained).
    if (tailRest.isNotEmpty) {
      stops = [...stops, ...tailRest];
      chain = [...chain, for (final _ in tailRest) null];
    }

    // Leg endpoints reflect the FINAL order: origin → s0 → s1 → …
    final points = <LatLng>[origin, ...stops.map((s) => s.coordinates)];
    final ids = <String>[originId, ...stops.map((s) => s.id)];
    final placeIds = <String?>[originPlaceId, ...stops.map(routingPlaceId)];
    legCount = stops.length;

    // 2+3) Resolve each leg. Cumulative clock feeds transit departures.
    final resolved = <LegRoute>[];
    var clock = leaveOrigin;
    final setMinutes = {
      for (final e in holds.entries)
        if (e.value.kind == HoldKind.time && e.value.minute != null)
          e.key: e.value.minute!,
    };
    final dayStart = DateTime(
        departureAnchor.year, departureAnchor.month, departureAnchor.day);
    for (var i = 0; i < legCount; i++) {
      final from = points[i];
      final to = points[i + 1];
      final d = _meters(from, to);
      final overrideMode = legModeOverrides['${ids[i]}>${ids[i + 1]}'];
      final base = chain[i];

      Future<LegRoute?> fetch(String m) => routeSingleLeg(
            from: from,
            to: to,
            mode: m,
            departureTime: clock,
            fromPlaceId: placeIds[i],
            toPlaceId: placeIds[i + 1],
          ).catchError((Object e) {
            debugPrint('leg $i $m failed: $e');
            return null;
          });

      LegRoute? leg;
      if (overrideMode == 'transit') {
        // A REMEMBERED transit choice replays on every re-optimize — but it
        // predates the user's CURRENT max-walk setting, and honoring it
        // blindly resurrects itineraries whose station walks the slider now
        // forbids (tap Transit once while testing, and 572 m marches ignore
        // a 200 m limit forever). Replay it only while its walking still
        // fits; otherwise the car takes the leg this run. The stored choice
        // is NOT deleted — raise the slider and it resumes. A fresh tap in
        // the leg sheet still applies immediately (overrideLegMode), so an
        // explicit in-the-moment pick keeps working.
        final t = transitEnabled ? await fetch('transit') : null;
        if (t != null && _transitWalkOk(t, maxWalkMeters)) {
          leg = t;
        } else {
          leg = (chainMode == 'drive' ? base : null) ??
              await fetch('drive') ??
              t ??
              base;
        }
      } else if (overrideMode != null) {
        // The user chose this leg's mode — honor it, cascade only on failure.
        leg = overrideMode == chainMode
            ? (base ?? await fetch(overrideMode))
            : await fetch(overrideMode);
        leg ??= base ?? await fetch(chainMode == 'walk' ? 'drive' : 'walk');
      } else if (d < walkAlwaysStraight) {
        leg = chainMode == 'walk' ? base : await fetch('walk');
        leg ??= base ?? await fetch('drive');
      } else if (profile == 'transit') {
        // Public-transport style: walk the short hops (handled above),
        // RIDE whenever a real ride exists — even when walking would be
        // quicker, riding is the point of this style — and fall back to
        // a reasonable walk, then car, only when no ride pans out.
        //
        // "Real ride" includes the walk TO it: an itinerary whose station
        // access/egress walk exceeds the user's max-walk tolerance is a
        // walk in costume (500 m tolerance, 1.5 km march to the stop) —
        // treat it like no ride and let the car cover the leg instead.
        final transitLeg = transitEnabled ? await fetch('transit') : null;
        if (transitLeg != null && _transitWalkOk(transitLeg, maxWalkMeters)) {
          leg = transitLeg;
        } else {
          // No acceptable ride. This is a non-walking style, so a walk
          // only stands in when it's short — otherwise the car covers it.
          // An over-walk ride survives as the very last resort: it still
          // beats a straight line.
          final walk =
              (chainMode == 'walk' ? base : null) ?? await fetch('walk');
          final walkAcceptable = walk != null &&
              walk.distance <= maxWalkMeters &&
              walk.duration <= maxComfortableWalk;
          leg = walkAcceptable
              ? walk
              : ((chainMode == 'drive' ? base : null) ??
                  await fetch('drive') ??
                  transitLeg ??
                  walk);
        }
      } else if (isCity || (profile == 'auto' && d <= maxWalkMeters)) {
        // City ladder — judged on the walk's REAL route distance, not the
        // straight line (which undersells city walks by ~25% and let a
        // "1.2 km · 17 min" walk sneak under a 1.2 km crow-flight gate).
        //
        // AUTO also enters here on a NON-city day (one long hop makes
        // [isCity] false for the whole day) whenever this particular leg is
        // still inside the user's max-walk tolerance: "auto" means decide
        // per leg, so a 1.2 km hop must not be driven just because another
        // leg of the day is 40 km away. The crow-flight pre-check is what
        // keeps it cheap — routed distance ≥ straight line, so a leg already
        // beyond the tolerance can never qualify and never costs a probe.
        final walkLeg =
            (chainMode == 'walk' ? base : null) ?? await fetch('walk');
        final walkIsShort = walkLeg != null &&
            walkLeg.distance <= maxWalkMeters &&
            walkLeg.duration <= maxComfortableWalk;
        if (profile == 'walk') {
          // EXPLICIT walking style: the user chose to walk — do, unless
          // transit clearly rescues an unreasonable slog.
          if (d < transitFromMeters) {
            leg = walkLeg ?? await fetch('drive');
          } else {
            final transitLeg = transitEnabled ? await fetch('transit') : null;
            if (transitLeg != null &&
                (walkLeg == null ||
                    walkLeg.duration > maxComfortableWalk ||
                    transitLeg.duration < walkLeg.duration)) {
              leg = transitLeg;
            } else {
              leg = walkLeg;
            }
            leg ??= await fetch('drive');
          }
        } else {
          // AUTO: a hop within the user's max-walk tolerance walks; past it
          // prefer a RIDE — transit first, car when there's none. A transit
          // itinerary only counts when its OWN walking (to/from stations)
          // also respects the tolerance; otherwise the car takes the leg
          // and the over-walk ride drops to a fallback. The long walk
          // survives only as the very last resort.
          if (walkIsShort) {
            leg = walkLeg;
          } else {
            final transitLeg = transitEnabled ? await fetch('transit') : null;
            final transitOk =
                transitLeg != null && _transitWalkOk(transitLeg, maxWalkMeters);
            leg = transitOk
                ? transitLeg
                : ((chainMode == 'drive' ? base : null) ??
                    await fetch('drive') ??
                    transitLeg ??
                    walkLeg);
          }
        }
      } else {
        // Road-trip ladder: drive, with transit/walk as recovery only.
        leg = base ?? await fetch('drive');
        if (leg == null && transitEnabled) leg = await fetch('transit');
        leg ??= await fetch('walk');
      }

      leg ??= _directFallback(from, to);
      resolved.add(leg);

      // Advance the clock as the list's times do: a wait for the first
      // ride, the travel, a wait for a set time reached early, then the
      // stop's own stay (its real one, even zero; it used to be a flat
      // hour when zero).
      clock = clock
          .add(transitWait(leg.departureTime, leg.steps, clock))
          .add(leg.duration);
      final setMinute = setMinutes[stops[i].id];
      if (setMinute != null) {
        final due = dayStart.add(Duration(minutes: setMinute));
        if (clock.isBefore(due)) clock = due;
      }
      clock = clock.add(stops[i].stayDuration);
      onLegProgress?.call(i + 1, legCount);
    }

    // Loop home: one more routed leg from the day's last stop back to the
    // accommodation the day started from. Same brain as everything else
    // (override honored, auto ladder, max-walk preference), clock-chained
    // so a transit ride home gets evening schedules. Never silently lost:
    // worst case it's a straight-line 'direct' leg.
    if (returnTo != null && stops.isNotEmpty && stops.last.id != returnTo.id) {
      final from = points.last;
      final to = returnTo.coordinates;
      var homeLeg = await routeLegSmart(
        from: from,
        to: to,
        fromPlaceId: placeIds.last,
        toPlaceId: routingPlaceId(returnTo),
        overrideMode: legModeOverrides['${ids.last}>${returnTo.id}'],
        maxWalkMeters: maxWalkMeters,
        departureTime: clock,
      ).catchError((Object e) {
        debugPrint('return leg failed: $e');
        return null;
      });
      homeLeg ??= _directFallback(from, to);
      resolved.add(homeLeg);
      ids.add(returnTo.id);
      onLegProgress?.call(resolved.length, resolved.length);
    }

    return {
      'routePoints': resolved.expand((l) => l.points).toList(growable: false),
      'waypointOrder':
          List<int>.generate(legCount > 1 ? legCount - 1 : legCount, (i) => i),
      'legDetails': [
        for (var i = 0; i < resolved.length; i++)
          {
            'duration': resolved[i].duration,
            'distance': resolved[i].distance,
            'mode': resolved[i].mode,
            'fromId': ids[i],
            'toId': ids[i + 1],
            if (resolved[i].transit != null) 'transit': resolved[i].transit,
            if (resolved[i].fare != null) 'fare': resolved[i].fare!.toJson(),
            if (resolved[i].steps != null) 'transitSteps': resolved[i].steps,
            if (resolved[i].departureTime != null)
              'departureTime': resolved[i].departureTime,
            if (resolved[i].arrivalTime != null)
              'arrivalTime': resolved[i].arrivalTime,
          }
      ],
      'legPolylines': [for (final l in resolved) l.points],
      'hasReturnLeg': resolved.length == legCount + 1,
      'anchorMode': anchorMode,
      // The FINAL visit order (Google's TSP when it succeeded, the client
      // heuristic otherwise) — trip_provider must adopt it so numbering,
      // cards and travel-time attribution match the legs.
      'orderedStops': stops,
    };
  }

  /// Optimize with stops held in place (flow plan, step 4). Null when none
  /// of [holds] is on the day, so the usual path runs.
  ///
  /// 1. The free stops are ordered from the held first stop (or the day's
  ///    start) to the held last stop (or the stop the day ends at), as an
  ///    ordinary Optimize would: one ordering call, no legs routed.
  /// 2. The held first stop leads; the stop the day ends at comes right
  ///    after the held last one.
  /// 3. Stops held at a set time go where they are reached by their time
  ///    ([insertTimedStops]), before the day's held end.
  /// 4. The day is routed once along that order, as a saved order is.
  static Future<Map<String, dynamic>?> _routeAroundHolds({
    required LatLng origin,
    required String originId,
    String? originPlaceId,
    required List<LocationModel> orderedStops,
    required Map<String, StopHold> holds,
    required String profile,
    required DateTime departureAnchor,
    required Map<String, String> legModeOverrides,
    required bool transitEnabled,
    required double maxWalkMeters,
    LocationModel? returnTo,
    String? finalStopId,
    required bool endAtAccommodation,
    required bool isCity,
    void Function(int done, int total)? onLegProgress,
  }) async {
    LocationModel? first;
    LocationModel? last;
    final timed = <TimedStop<LocationModel>>[];
    final rest = <LocationModel>[];
    for (final s in orderedStops) {
      final hold = holds[s.id];
      if (hold?.kind == HoldKind.first && first == null) {
        first = s;
      } else if (hold?.kind == HoldKind.last && last == null) {
        last = s;
      } else if (hold?.kind == HoldKind.time) {
        timed.add((stop: s, minute: hold!.minute!));
      } else {
        rest.add(s);
      }
    }
    if (first == null && last == null && timed.isEmpty) return null;

    // The stop the person said the day ends at stays the end; a held last
    // stop comes just before it.
    LocationModel? endStop;
    if (finalStopId != null) {
      final i = rest.indexWhere((s) => s.id == finalStopId);
      if (i != -1) endStop = rest.removeAt(i);
    }

    // 1. The free stops in order.
    final tail = last ?? endStop;
    final toOrder = [...rest, if (tail != null) tail];
    var ordered = toOrder;
    if (toOrder.length >= 2) {
      final res = await routeItinerary(
        origin: first?.coordinates ?? origin,
        originId: first?.id ?? originId,
        originPlaceId: first != null ? routingPlaceId(first) : originPlaceId,
        orderedStops: toOrder,
        profile: profile,
        departureAnchor: departureAnchor,
        legModeOverrides: legModeOverrides,
        transitEnabled: transitEnabled,
        maxWalkMeters: maxWalkMeters,
        returnTo: returnTo,
        finalStopId: tail?.id,
        endAtAccommodation: endAtAccommodation,
        orderOnly: true,
      );
      final o = res['orderedStops'];
      if (o is List<LocationModel> && o.length == toOrder.length) ordered = o;
    }

    // 2. The whole order.
    final sequence = <LocationModel>[if (first != null) first, ...ordered];
    if (last != null && endStop != null) {
      sequence.insert(sequence.indexOf(last) + 1, endStop);
    }

    // 3. The timed stops, before the day's held end (its last stop, the
    //    stop it ends at, or the stay it ends at).
    if (timed.isNotEmpty) {
      var maxSlot = sequence.length;
      final ends = {if (last != null) last.id, if (endStop != null) endStop.id};
      final i = sequence.indexWhere((s) => ends.contains(s.id));
      if (i != -1) {
        maxSlot = i;
      } else if (endAtAccommodation &&
          sequence.isNotEmpty &&
          sequence.last.isAccommodation) {
        maxSlot = sequence.length - 1;
      }
      final placed = insertTimedStops<LocationModel>(
        sequence: sequence,
        timed: timed,
        origin: origin,
        start: departureAnchor,
        at: (s) => s.coordinates,
        stay: (s) => s.stayDuration,
        travel: (a, b) => estimateTravel(_meters(a, b), city: isCity),
        minSlot: first != null ? 1 : 0,
        maxSlot: maxSlot,
      );
      sequence
        ..clear()
        ..addAll(placed);
    }

    // 4. The day along that order.
    return routeItinerary(
      origin: origin,
      originId: originId,
      originPlaceId: originPlaceId,
      orderedStops: sequence,
      profile: profile,
      departureAnchor: departureAnchor,
      legModeOverrides: legModeOverrides,
      transitEnabled: transitEnabled,
      maxWalkMeters: maxWalkMeters,
      returnTo: returnTo,
      endAtAccommodation: endAtAccommodation,
      keepOrder: true,
      // Set times time the clock (the anchor already left the origin).
      holds: holds,
      onLegProgress: onLegProgress,
    );
  }
}
