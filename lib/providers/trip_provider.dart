import 'dart:developer';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show TimeOfDay;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:uuid/uuid.dart';
import 'package:voyza/core/haptics.dart';
import 'package:voyza/providers/map_ui_state_provider.dart';
import 'package:geolocator/geolocator.dart';
import '../models/location_model.dart';
import '../models/day_plan.dart';
import '../models/stop_hold.dart';
import '../models/day_route_summary.dart';
import '../models/optimize_result.dart';
import '../repositories/day_route_summary_store.dart';
import 'day_plan_provider.dart';
import 'optimize_progress_provider.dart';
import '../utils/routing_place_id.dart';
import '../models/trip_model.dart';
import '../models/trip.dart';
import '../services/leg_mode_prefs.dart';
import '../utils/unvisited_places.dart';
import '../services/multi_modal_router.dart';
import '../services/places_service.dart';
import 'trip_simulation_provider.dart'
    show
        effectiveTripStartTimeProvider,
        tripSimulationProvider,
        tripStartTimeOverrideProvider;
import '../services/analytics_service.dart';
import 'subscription_provider.dart';
import '../services/review_prompt_service.dart';
import '../services/storage_service.dart';
import '../services/time_saved_ledger_service.dart';
import '../providers/debounced_settings_provider.dart';
import '../utils/geo_utils.dart';
import '../utils/isolate_utils.dart';
import '../models/saved_location.dart';
import 'location_provider.dart';
import 'trip_listener_provider.dart';
import '../utils/trip_times.dart';
import '../utils/same_day_place_guard.dart';
import '../utils/trip_dates.dart';
import '../services/day_distribution/distribution_models.dart';
import '../services/day_distribution/model_bridge.dart';
import 'trip_collaborator_provider.dart';
import 'onboarding_checklist_provider.dart';
import 'passport_provider.dart';
import 'user_trip_provider.dart';
import '../services/traveller_milestones.dart';

class TripState {
  final List<LocationModel> pinnedLocations;
  final List<LocationModel>
      optimizedLocationsForSelectedDate; // New field for the optimized order

  /// The selected date's stops in the USER'S order as they stood when the
  /// current optimized route was generated (start anchor excluded). Powers the
  /// honest "before" panel of the shareable route card; refreshed on every
  /// successful optimize alongside [optimizedLocationsForSelectedDate].
  final List<LocationModel> originalOrderForSelectedDate;
  final List<LatLng> optimizedRoute;

  /// True while [optimizedLocationsForSelectedDate] holds a two-stop
  /// point-to-point PREVIEW (previewRouteBetween) rather than a real
  /// optimized day. The map's marker source uses this to keep every other
  /// location of the day visible around the previewed pair.
  final bool isRoutePreview;
  final List<List<LatLng>> legPolylines;
  final List<Map<String, dynamic>> legDetails;
  final LatLng? currentLocation;
  final Duration totalTravelTime;
  final double? currentHeading;
  final double totalDistance;

  /// Travel time the optimization saved vs routing the SAME stops in the
  /// user's original order (pure travel legs — stay durations cancel out).
  /// [Duration.zero] means "none or unknown" (baseline call skipped/failed);
  /// only meaningful while an optimized route is present, and refreshed on
  /// every successful optimize. This is the product's story kernel — surface
  /// it only when ≥ ~5 minutes so the claim always stays defensible.
  final Duration timeSaved;
  String startLocationId;

  /// The user's optional "end the day at" stop for the last optimize
  /// ('' = let the optimizer decide). Re-runs (timing-warning fixes) read
  /// it back so the choice survives.
  String finalLocationId;
  final int? selectedLegIndex;

  TripState({
    this.pinnedLocations = const [],
    this.optimizedLocationsForSelectedDate = const [],
    this.originalOrderForSelectedDate = const [],
    this.optimizedRoute = const [],
    this.isRoutePreview = false,
    this.legPolylines = const [],
    this.legDetails = const [],
    this.currentLocation,
    this.totalTravelTime = Duration.zero,
    this.currentHeading,
    this.totalDistance = 0.0,
    this.timeSaved = Duration.zero,
    this.startLocationId = '',
    this.finalLocationId = '',
    this.selectedLegIndex,
  });

  TripState copyWith({
    List<LocationModel>? pinnedLocations,
    List<LocationModel>? optimizedLocationsForSelectedDate,
    List<LocationModel>? originalOrderForSelectedDate,
    List<LatLng>? optimizedRoute,
    bool? isRoutePreview,
    List<List<LatLng>>? legPolylines,
    List<Map<String, dynamic>>? legDetails,
    LatLng? currentLocation,
    Duration? totalTravelTime,
    double? currentHeading,
    double? totalDistance,
    Duration? timeSaved,
    String? startLocationId,
    String? finalLocationId,
    int? selectedLegIndex,
  }) {
    return TripState(
      pinnedLocations: pinnedLocations ?? this.pinnedLocations,
      optimizedLocationsForSelectedDate: optimizedLocationsForSelectedDate ??
          this.optimizedLocationsForSelectedDate,
      originalOrderForSelectedDate:
          originalOrderForSelectedDate ?? this.originalOrderForSelectedDate,
      optimizedRoute: optimizedRoute ?? this.optimizedRoute,
      isRoutePreview: isRoutePreview ?? this.isRoutePreview,
      legPolylines: legPolylines ?? this.legPolylines,
      legDetails: legDetails ?? this.legDetails,
      currentLocation: currentLocation ?? this.currentLocation,
      totalTravelTime: totalTravelTime ?? this.totalTravelTime,
      currentHeading: currentHeading ?? this.currentHeading,
      totalDistance: totalDistance ?? this.totalDistance,
      timeSaved: timeSaved ?? this.timeSaved,
      startLocationId: startLocationId ?? this.startLocationId,
      finalLocationId: finalLocationId ?? this.finalLocationId,
      selectedLegIndex: selectedLegIndex, // Allow setting to null
    );
  }

  // PERFORMANCE: Add equality checking to prevent unnecessary rebuilds
  // Riverpod uses == to determine if state changed
  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;

    return other is TripState &&
        _listEquals(other.pinnedLocations, pinnedLocations) &&
        _listEquals(other.optimizedLocationsForSelectedDate,
            optimizedLocationsForSelectedDate) &&
        _listEquals(other.optimizedRoute, optimizedRoute) &&
        other.currentLocation == currentLocation &&
        other.totalTravelTime == totalTravelTime &&
        other.totalDistance == totalDistance &&
        other.timeSaved == timeSaved &&
        other.selectedLegIndex == selectedLegIndex;
    // Note: Deliberately excluding legPolylines and legDetails from equality to keep the check fast. They change together with optimizedRoute anyway.
  }

  @override
  int get hashCode {
    return Object.hash(
      Object.hashAll(pinnedLocations),
      Object.hashAll(optimizedLocationsForSelectedDate),
      Object.hashAll(optimizedRoute),
      currentLocation,
      totalTravelTime,
      totalDistance,
      timeSaved,
      selectedLegIndex,
    );
  }

  bool _listEquals<T>(List<T> a, List<T> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

class TripNotifier extends StateNotifier<TripState> {
  final Ref _ref;

  // OPTIMIZATION: Debounce timer for route generation to prevent excessive recalculation
  Timer? _routeOptimizationDebounceTimer;

  // OPTIMIZATION: Cache for today's date to avoid repeated DateTime calculations
  late DateTime _cachedToday;
  DateTime? _cachedTodayDate;

  TripNotifier(this._ref) : super(TripState()) {
    _initSyncListener();
    _updateCachedToday();
  }

  /// Get today's date, cached and updated only when needed
  DateTime get today {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    // Invalidate cache if day has changed
    if (_cachedTodayDate != today) {
      _cachedToday = today;
      _cachedTodayDate = today;
    }
    return _cachedToday;
  }

  void _updateCachedToday() {
    final now = DateTime.now();
    _cachedToday = DateTime(now.year, now.month, now.day);
    _cachedTodayDate = _cachedToday;
  }

  /// Check if user has write access to the active trip
  /// Returns true if no trip is active (user can edit their own locations)
  /// or if user is owner/has write permission on the active trip
  Future<bool> _hasWriteAccess() async {
    final activeTripAsync = _ref.read(realtimeActiveTripProvider);
    final activeTrip = activeTripAsync.valueOrNull;

    // No active trip - user can edit their own non-trip locations
    if (activeTrip == null) return true;

    // Check if user is owner
    final isOwner = await _ref.read(isTripOwnerProvider(activeTrip.id).future);
    if (isOwner) return true;

    // Check if user has write permission
    final permission =
        await _ref.read(userTripPermissionProvider(activeTrip.id).future);
    return permission == 'write';
  }

  /// Content fingerprint of the last pinnedLocations sync. The locations
  /// stream re-emits on background syncs that change NOTHING (cold start:
  /// fetchRemoteLocations re-puts identical rows into Hive) — and clearing
  /// the optimized route on those no-op emissions was the "first optimize
  /// after a cold start never appears" bug: the route landed, then the
  /// sync's re-emission wiped it seconds later.
  String? _lastPinnedFingerprint;

  // ── Saved day order (flow plan, build step 2) ──────────────────────────
  // A routed day's route is drawn along its saved order whenever the day,
  // its places or its plan change: on opening the map, switching day or
  // trip, after Done and after an add. Optimize saves its result as the
  // day's order. Nothing about Google's route is stored; only the order.

  /// Inputs of the route drawn last (plan content + the stops it covers);
  /// a sync with the same inputs does nothing.
  String? _savedRouteInputKey;

  /// '<trip id>|<day key>' of the route on the map, or null.
  String? _drawnRouteFor;

  /// Inputs whose route the user cleared without being able to change the
  /// plan (a view-only member): not drawn again until something changes.
  String? _hiddenRouteKey;

  Timer? _savedRouteTimer;
  int _savedRouteRun = 0;

  @override
  void dispose() {
    _savedRouteTimer?.cancel();
    _routeOptimizationDebounceTimer?.cancel();
    super.dispose();
  }

  bool get _keepDrawnRoute {
    final plan = _ref.read(selectedDayPlanProvider);
    return plan != null &&
        plan.routed &&
        state.optimizedRoute.isNotEmpty &&
        !state.isRoutePreview &&
        _drawnRouteFor == '${plan.tripId}|${plan.key}';
  }

  /// The day's stops still to visit, in the saved order.
  List<LocationModel> _remainingInOrder(DateTime day, DayPlan? plan) =>
      orderByPlan(
        state.pinnedLocations
            .where((l) => !l.isSkipped && !l.isDone && l.isActiveOnDate(day))
            .toList(),
        id: (l) => l.id,
        addedAt: (l) => l.addedAt,
        plan: plan,
      );

  String _savedRouteKey(DayPlan plan, List<LocationModel> remaining) =>
      '${plan.tripId}|${plan.key}|${plan.contentKey}|'
      '${remaining.map((l) => l.id).join(',')}';

  void _scheduleSavedRouteSync() {
    if (!mounted) return;
    _savedRouteTimer?.cancel();
    _savedRouteTimer = Timer(
        const Duration(milliseconds: 250), () => unawaited(_syncSavedRoute()));
  }

  Future<void> _syncSavedRoute() async {
    if (!mounted) return;
    if (_ref.read(isGeneratingRouteProvider)) return;
    if (state.isRoutePreview) return;
    final day = _ref.read(selectedDateProvider);
    final plan = _ref.read(selectedDayPlanProvider);
    if (plan == null || !plan.routed) return;
    final remaining = _remainingInOrder(day, plan);
    final key = _savedRouteKey(plan, remaining);
    final dayId = '${plan.tripId}|${plan.key}';
    if (key == _hiddenRouteKey) return;
    if (key == _savedRouteInputKey &&
        state.optimizedRoute.isNotEmpty &&
        _drawnRouteFor == dayId) {
      return;
    }
    _savedRouteInputKey = key;
    if (remaining.isEmpty) {
      clearOptimizedRoute();
      return;
    }
    await _routeAlongSavedOrder(day, plan, remaining, key, dayId);
  }

  /// Draws [plan]'s day as a route along its saved order: no reordering.
  Future<void> _routeAlongSavedOrder(DateTime day, DayPlan plan,
      List<LocationModel> remaining, String key, String dayId) async {
    final run = ++_savedRouteRun;
    var stops = List<LocationModel>.from(remaining);
    final current = state.currentLocation;
    LatLng origin;
    String? originPlaceId;
    String originId;
    LocationModel? startStop;
    // The start stop's own visit, before the first leg (the list's times
    // count it when the day starts at a stop still to see).
    var originStay = Duration.zero;
    final startRef = plan.startRef;
    final startElsewhere = startRef == null || startRef == 'current_location'
        ? null
        : state.pinnedLocations
            .where((l) => l.id == startRef && !stops.any((s) => s.id == l.id))
            .firstOrNull;
    if (startRef == 'current_location' &&
        current != null &&
        minMetersToAny(current, stops.map((l) => l.coordinates)) <=
            kForeignFallbackMeters) {
      origin = current;
      originId = 'current_location';
    } else if (startElsewhere != null) {
      // Started from a done or skipped stop ("plan the rest from here").
      startStop = startElsewhere;
      origin = startElsewhere.coordinates;
      originPlaceId = routingPlaceId(startElsewhere);
      originId = startElsewhere.id;
    } else {
      startStop = stops.removeAt(0);
      origin = startStop.coordinates;
      originPlaceId = routingPlaceId(startStop);
      originId = startStop.id;
      originStay = startStop.stayDuration;
    }
    if (stops.isEmpty) {
      clearOptimizedRoute();
      _savedRouteInputKey = key;
      return;
    }

    try {
      final tripId = plan.tripId;
      final profile =
          plan.travelStyle ?? await LegModePrefs.travelProfile(tripId);
      final overrides = {
        ...await LegModePrefs.overridesForTrip(tripId),
        ...plan.legModes,
      };
      final maxWalk = plan.maxWalkM ?? await LegModePrefs.maxWalkMeters();
      final returnToAcc = await LegModePrefs.returnToAccommodation(tripId);
      LocationModel? returnTo;
      if (returnToAcc && startStop != null && startStop.isAccommodation) {
        returnTo = startStop;
      }
      final result = await MultiModalRouter.routeItinerary(
        origin: origin,
        originPlaceId: originPlaceId,
        originId: originId,
        orderedStops: stops,
        profile: profile,
        departureAnchor: _ref.read(effectiveTripStartTimeProvider),
        originStay: originStay,
        legModeOverrides: overrides,
        maxWalkMeters: maxWalk.toDouble(),
        returnTo: returnTo,
        endAtAccommodation: returnToAcc,
        keepOrder: true,
        // Set times only time the clock here: the order is kept.
        holds: holdsOf(plan, onDay: stops.map((l) => l.id)),
      ).timeout(const Duration(seconds: 45));

      // A newer sync, an Optimize or another day took over meanwhile.
      if (!mounted ||
          run != _savedRouteRun ||
          _ref.read(isGeneratingRouteProvider) ||
          state.isRoutePreview ||
          _savedRouteInputKey != key) {
        return;
      }
      final routePoints = result['routePoints'] as List<LatLng>;
      final legDetails = result['legDetails'] as List<Map<String, dynamic>>;
      final legPolylines = result['legPolylines'] as List<List<LatLng>>;
      if (routePoints.isEmpty || legDetails.isEmpty) {
        // Offline or no route: the list still shows the saved order.
        _savedRouteInputKey = null;
        return;
      }
      final routed = result['orderedStops'];
      final ordered =
          routed is List<LocationModel> && routed.isNotEmpty ? routed : stops;

      final byId = {for (final l in state.pinnedLocations) l.id: l};
      for (var i = 0; i < legDetails.length && i < ordered.length; i++) {
        final leg = legDetails[i];
        final stop = byId[ordered[i].id] ?? ordered[i];
        byId[stop.id] = stop.copyWith(
          travelTimeFromPrevious: leg['duration'] as Duration?,
          distanceFromPrevious: (leg['distance'] as num?)?.toDouble(),
        );
      }
      final drawn = [
        if (startStop != null) byId[startStop.id] ?? startStop,
        for (final s in ordered) byId[s.id] ?? s,
      ];
      final drawnIds = {for (final s in drawn) s.id};
      final pinned = [
        ...state.pinnedLocations.where((l) => !l.isActiveOnDate(day)),
        ...drawn,
        ...state.pinnedLocations.where((l) =>
            l.isActiveOnDate(day) && !drawnIds.contains(l.id) && l.isSkipped),
        ...state.pinnedLocations.where((l) =>
            l.isActiveOnDate(day) && !drawnIds.contains(l.id) && !l.isSkipped),
      ];

      state = state.copyWith(
        pinnedLocations: pinned,
        isRoutePreview: false,
        optimizedLocationsForSelectedDate: drawn,
        optimizedRoute: routePoints,
        legPolylines: legPolylines,
        legDetails: legDetails,
        totalTravelTime: _calculateTotalTime(drawn, legDetails),
        totalDistance: legDetails.fold<double>(0.0,
            (sum, leg) => sum + ((leg['distance'] as num?)?.toDouble() ?? 0)),
        timeSaved: Duration.zero,
        startLocationId: originId,
        finalLocationId: plan.endRef ?? '',
      );
      _drawnRouteFor = dayId;
      unawaited(_rememberDayRoute(day, plan, remaining, legDetails));
    } catch (e) {
      log('Saved route for $dayId failed: $e');
      if (_savedRouteInputKey == key) _savedRouteInputKey = null;
    }
  }

  /// Saves the order Optimize just produced as the day's plan (owners and
  /// editors; guests on the phone). The order it replaces is kept for Undo.
  Future<({DayPlan plan, String routeKey})?> _saveOptimizedOrder({
    required DateTime day,
    required String tripId,
    required List<LocationModel> drawn,
    required String startRef,
    required String endRef,
    required String profile,
    required int maxWalk,
    required Map<String, String> legModes,
    required List<Map<String, dynamic>> legs,
    bool onMap = true,
  }) async {
    final repo = _ref.read(dayPlanRepositoryProvider);
    final old = await repo.get(tripId, day);
    final dayStops =
        state.pinnedLocations.where((l) => l.isActiveOnDate(day)).toList();
    final previous = orderByPlan(dayStops,
            id: (l) => l.id, addedAt: (l) => l.addedAt, plan: old)
        .map((l) => l.id)
        .toList();
    final drawnIds = drawn.map((l) => l.id).toList();
    // Visited stops first (they are behind the traveller), then the new
    // route, then the skipped ones.
    final order = <String>[
      for (final id in previous)
        if (!drawnIds.contains(id) &&
            dayStops.any((l) => l.id == id && l.isDone))
          id,
      ...drawnIds,
      for (final id in previous)
        if (!drawnIds.contains(id) &&
            !dayStops.any((l) => l.id == id && l.isDone))
          id,
    ];
    final base = old ?? DayPlan(tripId: tripId, day: day);
    final plan = base
        .copyWith(
          startRef: startRef.isEmpty ? null : startRef,
          endRef: endRef.isEmpty ? null : endRef,
          travelStyle: profile,
          maxWalkM: maxWalk,
          legModes: legModes,
          previousOrder: old == null ? previous : old.stopOrder,
          previousRouted: old?.routed ?? false,
        )
        .copyWith(stopOrder: order, routed: true);
    // The route on the map already shows this plan: its arrival must not
    // draw it again. A day optimized off the map ([onMap] false) is drawn
    // when it is opened.
    final remaining = _remainingInOrder(day, plan);
    if (onMap) {
      _savedRouteInputKey = _savedRouteKey(plan, remaining);
      _drawnRouteFor = '$tripId|${plan.key}';
    }
    await repo.save(plan);
    await _rememberDayRoute(day, plan, remaining, legs);
    return (
      plan: plan,
      routeKey: dayRouteKey(plan, remaining.map((l) => l.id)),
    );
  }

  /// Keeps a drawn day's travel numbers on this phone, so the trip page can
  /// head the day with its travel time and end (flow plan, step 3).
  Future<void> _rememberDayRoute(DateTime day, DayPlan plan,
      List<LocationModel> remaining, List<Map<String, dynamic>> legs) async {
    if (legs.isEmpty) return;
    try {
      await _ref.read(dayRouteSummaryStoreProvider).save(
          plan.tripId,
          day,
          DayRouteSummary.fromLegs(
              dayRouteKey(plan, remaining.map((l) => l.id)), legs));
    } catch (e) {
      log('Numbers of ${plan.key} not kept: $e');
    }
  }

  /// The "Clear route" button. A point-to-point preview just goes (the
  /// day's saved route comes back); the day's own route is un-routed in its
  /// plan, keeping the order, so it stays cleared on every phone.
  Future<void> clearRouteByUser() async {
    final wasPreview = state.isRoutePreview;
    clearOptimizedRoute();
    if (wasPreview) {
      _scheduleSavedRouteSync();
      return;
    }
    final plan = _ref.read(selectedDayPlanProvider);
    if (plan == null || !plan.routed) return;
    final day = _ref.read(selectedDateProvider);
    if (await _hasWriteAccess()) {
      await _ref
          .read(dayPlanRepositoryProvider)
          .save(plan.withOrder(plan.stopOrder, routed: false));
    } else {
      _hiddenRouteKey = _savedRouteKey(plan, _remainingInOrder(day, plan));
    }
  }

  /// When the map's day starts (flow plan, step 3); null = now. An
  /// editor's pick is saved in the day's plan, so it is remembered and
  /// every phone times the day from it (arrival times and when the day
  /// ends follow at once; the legs keep the departure they were fetched
  /// with until the next Optimize). Anyone else's pick lasts for this
  /// session.
  Future<void> setDayStart(int? minute) async {
    final trip = _ref.read(realtimeActiveTripProvider).valueOrNull;
    final override = _ref.read(tripStartTimeOverrideProvider.notifier);
    if (trip != null && await _hasWriteAccess()) {
      final day = _ref.read(selectedDateProvider);
      final repo = _ref.read(dayPlanRepositoryProvider);
      final old = await repo.get(trip.id, day);
      if (old == null ? minute != null : old.startMinute != minute) {
        await repo.save((old ?? DayPlan(tripId: trip.id, day: day))
            .copyWith(startMinute: minute));
      }
      override.state = null;
      return;
    }
    override.state = minute == null
        ? null
        : TimeOfDay(hour: minute ~/ 60, minute: minute % 60);
  }

  /// Keeps the day's plan in step with a travel mode picked for one leg.
  Future<void> _saveLegMode(String? fromId, String? toId, String mode) async {
    if (fromId == null || toId == null) return;
    final plan = _ref.read(selectedDayPlanProvider);
    if (plan == null || !plan.routed || !await _hasWriteAccess()) return;
    final updated =
        plan.copyWith(legModes: {...plan.legModes, '$fromId>$toId': mode});
    final day = _ref.read(selectedDateProvider);
    _savedRouteInputKey =
        _savedRouteKey(updated, _remainingInOrder(day, updated));
    await _ref.read(dayPlanRepositoryProvider).save(updated);
  }

  static String _locationsFingerprint(List<SavedLocation> locations) {
    final parts = locations
        .map((l) => '${l.id}|${l.lat}|${l.lng}|'
            '${l.scheduledDate?.millisecondsSinceEpoch}|'
            '${l.scheduledEndDate?.millisecondsSinceEpoch}|'
            '${l.isSkipped}|${l.isDone}|${l.stayDuration}')
        .toList()
      ..sort();
    return parts.join(';');
  }

  void _initSyncListener() {
    _ref.listen<Map<String, DayPlan>>(
        mapTripDayPlansProvider, (_, __) => _scheduleSavedRouteSync());
    // Every set, even to the same day: the map sheet clears the route on
    // any date write, and a same-day write must still get it drawn again.
    _ref.listen<DateTime>(
        selectedDateProvider, (_, __) => _scheduleSavedRouteSync());

    // Instead, watch the full AsyncValue and extract the trip manually
    _ref.listen<AsyncValue<Trip?>>(
      realtimeActiveTripProvider,
      (prev, next) {
        // valueOrNull, NOT asData: whenever this provider RELOADS (the manual
        // refresh invalidating userTripsProvider, an add/remove-day, a
        // collaborator change) its state is AsyncLoading with the previous
        // trip retained — and `asData` is null for AsyncLoading. Reading it
        // that way made every reload look like "trip deactivated", which
        // wiped pinnedLocations and the computed route: pins vanished, the
        // map flew to the device location because the day was suddenly
        // empty, then flew back when the trip resolved. That triple flash is
        // what the refresh button looked like from the outside.
        final prevTrip = prev?.valueOrNull;
        final nextTrip = next.valueOrNull;

        final prevId = prevTrip?.id;
        final nextId = nextTrip?.id;

        debugPrint('🔍 Trip ID changed: prev=$prevId → next=$nextId');

        // Only update if the trip ID actually changed
        if (prevId != nextId) {
          if (nextTrip != null) {
            // Trip was activated or switched
            debugPrint(
                '🟢 TripNotifier: Trip ACTIVATED - ${nextTrip.name} (${nextTrip.id})');
          } else {
            // Trip was deactivated
            debugPrint(
                '🔴 TripNotifier: Trip DEACTIVATED - clearing all locations');
            // Trip was deactivated, clear all pinned locations immediately
            state = state.copyWith(
              pinnedLocations: [],
              optimizedLocationsForSelectedDate: [],
              isRoutePreview: false,
              optimizedRoute: [],
              legPolylines: [],
              legDetails: [],
              totalTravelTime: Duration.zero,
              totalDistance: 0.0,
            );
          }
        }
      },
    );

    // Listen to filtered locations based on active trip
    // When trip active: shows only that trip's locations
    // When no trip active: shows empty list
    _ref.listen<AsyncValue<List<SavedLocation>>>(
        filteredLocationsForMapProvider, (prev, next) {
      next.whenData((filteredLocations) {
        debugPrint(
            '📍 TripNotifier._initSyncListener: Received ${filteredLocations.length} filtered locations');

        // Convert SavedLocation list to LocationModel list
        final newPinnedLocations = filteredLocations.map((saved) {
          final refs = saved.effectivePhotoReferences;
          return LocationModel(
            id: saved.id,
            name: saved.name,
            address: '', // Address not available from SavedLocation
            coordinates: LatLng(saved.lat, saved.lng),
            addedAt: saved.createdAt,
            // null passes through: an unscheduled row must NOT be dressed
            // up with the currently-selected day (it used to phantom-follow
            // the user's day selection on every map surface).
            scheduledDate: saved.scheduledDate,
            isSkipped: saved.isSkipped,
            isDone: saved.isDone,
            isAccommodation: saved.isAccommodation,
            tag: saved.tag,
            placeTypes: saved.placeTypes,
            floor: saved.floor,
            doneAt: saved.doneAt,
            stayDuration: Duration(seconds: saved.stayDuration),
            photoReference: saved.photoReference,
            photoReferences: refs.isEmpty ? null : refs,
            photoAttributions: saved.photoAttributions,
            placeId: saved.placeId,
            originalName: saved.originalName,
            googleOpeningHours: saved.googleOpeningHours,
            userClosingMinuteOverride: saved.userClosingMinuteOverride,
            hoursLastRefreshedAt: saved.hoursLastRefreshedAt,
            scheduledEndDate: saved.scheduledEndDate,
            tripId: saved.tripId,
          );
        }).toList();

        debugPrint(
            '✅ TripNotifier._initSyncListener: Converted to ${newPinnedLocations.length} LocationModel objects');

        // Only a REAL content change invalidates the computed route. A
        // background sync re-emitting identical rows must not clear it —
        // that erased the first post-cold-start optimize.
        final fingerprint = _locationsFingerprint(filteredLocations);
        final contentChanged = fingerprint != _lastPinnedFingerprint;
        _lastPinnedFingerprint = fingerprint;

        if (!contentChanged) {
          debugPrint(
              '📍 TripNotifier: no-op sync emission — keeping the route');
          state = state.copyWith(pinnedLocations: newPinnedLocations);
          return;
        }

        // A routed day keeps its line while the route is drawn again along
        // the saved order (Done, an add, a buddy's change).
        if (_keepDrawnRoute) {
          state = state.copyWith(pinnedLocations: newPinnedLocations);
          _scheduleSavedRouteSync();
          return;
        }

        // Update state with filtered locations from active trip
        state = state.copyWith(
          pinnedLocations: newPinnedLocations,
          // Clear optimized route when locations change (different trip's locations)
          optimizedLocationsForSelectedDate: [],
          isRoutePreview: false,
          optimizedRoute: [],
          legPolylines: [],
          legDetails: [],
          totalTravelTime: Duration.zero,
          totalDistance: 0.0,
        );
        _drawnRouteFor = null;
        _scheduleSavedRouteSync();
      });
    });
  }

  /// A place was just added to (or removed from) the trip on the map: the
  /// day's optimized route no longer describes it. Drops the route and the
  /// leg selection at once; the pins themselves arrive through the stream.
  void clearRouteForEdit() {
    // A routed day keeps its route: the new place joins the end of the
    // saved order and the route is drawn again when it arrives.
    if (_keepDrawnRoute) return;
    _drawnRouteFor = null;
    state = state.copyWith(
      optimizedLocationsForSelectedDate: [],
      isRoutePreview: false,
      optimizedRoute: [],
      legPolylines: [],
      legDetails: [],
      totalTravelTime: Duration.zero,
      totalDistance: 0.0,
    );
    selectLeg(null);
  }

  /// Associates existing locations with a trip
  Future<void> addLocationsToTrip(
      List<String> locationIds, String tripId) async {
    // Permission check - must have write access to the target trip
    final isOwner = await _ref.read(isTripOwnerProvider(tripId).future);
    if (!isOwner) {
      final permission =
          await _ref.read(userTripPermissionProvider(tripId).future);
      if (permission != 'write') {
        debugPrint(
            'addLocationsToTrip: Permission denied - user does not have write access to trip $tripId');
        return;
      }
    }

    try {
      final repository = _ref.read(locationRepositoryProvider);

      // Update each location to associate with the trip
      for (final locationId in locationIds) {
        await repository.updateLocation(locationId, {'trip_id': tripId});
      }

      // The locations stream will automatically update and filter via filteredLocationsForMapProvider
    } catch (e) {
      log('Error adding locations to trip: $e');
    }
  }

  /// Removes locations from a trip (sets trip_id to null)
  Future<void> removeLocationsFromTrip(List<String> locationIds) async {
    // Permission check at function level
    final hasAccess = await _hasWriteAccess();
    if (!hasAccess) {
      debugPrint(
          'removeLocationsFromTrip: Permission denied - user does not have write access');
      return;
    }

    try {
      final repository = _ref.read(locationRepositoryProvider);

      for (final locationId in locationIds) {
        await repository.updateLocation(locationId, {'trip_id': null});
      }
    } catch (e) {
      log('Error removing locations from trip: $e');
    }
  }

  /// Moves [picks] into [targetTripId] — onto [day] when given, else into
  /// that trip's Unscheduled bucket. [sourceTripId] is the trip they leave;
  /// null, or the active trip's id, means the plan on screen, which is
  /// patched in place (an ended trip reviewed from its own page is not).
  /// Needs write access on BOTH trips: the server's update policy checks
  /// the row before and after the change. Returns false, rows untouched,
  /// when a check fails; true once the change is written locally and
  /// queued to sync.
  Future<bool> moveLocationsToTrip(
    List<LocationModel> picks,
    String targetTripId,
    DateTime? day, {
    String? sourceTripId,
  }) async {
    if (picks.isEmpty) return false;
    if (!await _canWriteTrip(sourceTripId)) {
      debugPrint('moveLocationsToTrip: no write access on the source trip');
      return false;
    }
    if (!await _canWriteTrip(targetTripId)) {
      debugPrint('moveLocationsToTrip: no write access on trip $targetTripId');
      return false;
    }

    // A stay range keeps its length on the new day; unscheduled clears both
    // ends (the whitelist drops the end with the start).
    final updates = <String, Map<String, dynamic>>{
      for (final loc in picks)
        loc.id: {
          'trip_id': targetTripId,
          'scheduled_date': day?.toIso8601String(),
          'scheduled_end_date': day == null
              ? null
              : shiftedSpanEnd(
                  oldStart: loc.scheduledDate ?? day,
                  oldEnd: loc.scheduledEndDate,
                  newStart: day,
                )?.toIso8601String(),
        },
    };

    if (_isActiveTrip(sourceTripId)) {
      // The rows leave this plan now (the location stream confirms it),
      // and the route they were part of no longer matches its stops —
      // cleared the way a delete clears it.
      final ids = updates.keys.toSet();
      state = state.copyWith(
        pinnedLocations:
            state.pinnedLocations.where((l) => !ids.contains(l.id)).toList(),
        optimizedLocationsForSelectedDate: [],
        isRoutePreview: false,
        optimizedRoute: [],
        legPolylines: [],
        legDetails: [],
        totalTravelTime: Duration.zero,
        totalDistance: 0.0,
      );
      selectLeg(null);
    }

    try {
      await _ref.read(locationRepositoryProvider).updateLocationsBatch(updates);
      return true;
    } catch (e) {
      log('Error moving locations to trip $targetTripId: $e');
      return false;
    }
  }

  /// Deletes [locationIds] of [tripId] outright — the ended-trip review's
  /// "Delete", which may run from a trip page that is not the active plan.
  /// Returns false when access is refused or any delete failed.
  Future<bool> deleteLocationsOfTrip(
    Set<String> locationIds, {
    required String tripId,
  }) async {
    if (locationIds.isEmpty) return false;
    if (!await _canWriteTrip(tripId)) {
      debugPrint('deleteLocationsOfTrip: no write access on trip $tripId');
      return false;
    }
    if (_isActiveTrip(tripId)) {
      state = state.copyWith(
        optimizedLocationsForSelectedDate: [],
        isRoutePreview: false,
        optimizedRoute: [],
        legPolylines: [],
        legDetails: [],
        totalTravelTime: Duration.zero,
        totalDistance: 0.0,
      );
      selectLeg(null);
    }
    final repository = _ref.read(locationRepositoryProvider);
    var ok = true;
    for (final id in locationIds) {
      try {
        await repository.deleteLocation(id);
      } catch (e) {
        ok = false;
        log('Error deleting $id from trip $tripId: $e');
      }
    }
    return ok;
  }

  /// True when [tripId] is the plan on screen (null stands for it).
  bool _isActiveTrip(String? tripId) {
    if (tripId == null) return true;
    return tripId == _ref.read(realtimeActiveTripProvider).valueOrNull?.id;
  }

  /// Write access on [tripId]: the active-trip check for the plan on
  /// screen, the per-trip provider for any other trip.
  Future<bool> _canWriteTrip(String? tripId) {
    if (_isActiveTrip(tripId)) return _hasWriteAccess();
    return _ref.read(hasWriteAccessProvider(tripId!).future);
  }

  Future<void> removeLocation(String locationId) async {
    // Permission check at function level
    final hasAccess = await _hasWriteAccess();
    if (!hasAccess) {
      debugPrint(
          'removeLocation: Permission denied - user does not have write access');
      return;
    }

    // Clear optimized route data when a location is removed
    state = state.copyWith(
      optimizedLocationsForSelectedDate: [],
      isRoutePreview: false,
      optimizedRoute: [],
      legPolylines: [],
      legDetails: [],
      totalTravelTime: Duration.zero,
      totalDistance: 0.0,
    );
    selectLeg(null); // Clear selected leg

    // Sync deletion with Repository
    // This will trigger filteredLocationsForMapProvider to update pinnedLocations
    try {
      await _ref.read(locationRepositoryProvider).deleteLocation(locationId);
    } catch (e) {
      log('Error deleting from repository: $e');
    }
  }

  Future<void> removeMultipleLocations(Set<String> locationIds) async {
    // Permission check at function level
    final hasAccess = await _hasWriteAccess();
    if (!hasAccess) {
      debugPrint(
          'removeMultipleLocations: Permission denied - user does not have write access');
      return;
    }

    // Clear optimized route data when locations are removed
    state = state.copyWith(
      optimizedLocationsForSelectedDate: [],
      isRoutePreview: false, // Clear optimized list
      optimizedRoute: [],
      legPolylines: [],
      legDetails: [],
      totalTravelTime: Duration.zero,
      totalDistance: 0.0,
    );
    selectLeg(null); // Clear selected leg

    // Sync multiple deletions with Repository
    // This will trigger filteredLocationsForMapProvider to update pinnedLocations
    final repository = _ref.read(locationRepositoryProvider);
    for (final id in locationIds) {
      try {
        await repository.deleteLocation(id);
      } catch (e) {
        log('Error deleting from repository for id $id: $e');
      }
    }
  }

  Future<void> skipMultipleLocations(Set<String> locationIds) async {
    // Permission check at function level
    final hasAccess = await _hasWriteAccess();
    if (!hasAccess) {
      debugPrint(
          'skipMultipleLocations: Permission denied - user does not have write access');
      return;
    }

    // Clear optimized route
    state = state.copyWith(
      optimizedRoute: [],
      optimizedLocationsForSelectedDate: [],
      isRoutePreview: false, // Clear optimized list
      legPolylines: [],
      legDetails: [],
      totalTravelTime: Duration.zero,
      totalDistance: 0.0,
    );
    selectLeg(null); // Clear selected leg

    // Sync skip status with Repository
    final repository = _ref.read(locationRepositoryProvider);
    for (final id in locationIds) {
      try {
        await repository.updateLocation(id, {'is_skipped': true});
      } catch (e) {
        log('Error skipping location in repository for id $id: $e');
      }
    }
  }

  Future<void> unskipMultipleLocations(Set<String> locationIds) async {
    // Permission check at function level
    final hasAccess = await _hasWriteAccess();
    if (!hasAccess) {
      debugPrint(
          'unskipMultipleLocations: Permission denied - user does not have write access');
      return;
    }

    // Clear optimized route
    state = state.copyWith(
      optimizedRoute: [],
      optimizedLocationsForSelectedDate: [],
      isRoutePreview: false, // Clear optimized list
      legPolylines: [],
      legDetails: [],
      totalTravelTime: Duration.zero,
      totalDistance: 0.0,
    );
    selectLeg(null); // Clear selected leg

    // Sync unskip status with Repository
    final repository = _ref.read(locationRepositoryProvider);
    for (final id in locationIds) {
      try {
        await repository.updateLocation(id, {'is_skipped': false});
      } catch (e) {
        log('Error unskipping location in repository for id $id: $e');
      }
    }
  }

  /// [source] says where the tick came from: card, sheet, select or
  /// arrival (analytics only).
  Future<void> markLocationsAsDone(Set<String> locationIds,
      {String source = 'card'}) async {
    final hasAccess = await _hasWriteAccess();
    if (!hasAccess) {
      debugPrint('markLocationsAsDone: Permission denied');
      return;
    }

    // Snapshot pre-mark state so we can detect "the user just finished
    // every stop on a planned day" — our delight moment for the review
    // prompt. Computed from current state and treats locationIds as
    // about-to-be-done so we don't race the sync listener.
    final affectedDates = <DateTime>{};
    for (final loc in state.pinnedLocations) {
      if (locationIds.contains(loc.id) && loc.scheduledDate != null) {
        final d = loc.scheduledDate!;
        affectedDates.add(DateTime(d.year, d.month, d.day));
      }
    }

    // Done no longer clears a routed day: the stop keeps its place in the
    // saved order and the route is drawn again without it.
    if (!_keepDrawnRoute) {
      clearOptimizedRoute();
      selectLeg(null);
    }

    final repository = _ref.read(locationRepositoryProvider);
    for (final id in locationIds) {
      try {
        await repository.updateLocation(id, {'is_done': true});
      } catch (e) {
        log('Error marking location as done for id $id: $e');
      }
    }

    _maybePromptForReviewAfterDayCompletion(affectedDates, locationIds);
    _logStopsDone(locationIds, source);
  }

  /// stop_done, and the on-trip traveller check, for the trip the ticked
  /// stops belong to.
  void _logStopsDone(Set<String> locationIds, String source) {
    try {
      final tripIds = {
        for (final l in state.pinnedLocations)
          if (locationIds.contains(l.id) && l.tripId != null) l.tripId!,
      };
      final trips = _ref.read(userTripsProvider).valueOrNull ?? const [];
      Trip? trip;
      for (final t in trips) {
        if (tripIds.contains(t.id)) trip = t;
      }
      AnalyticsService.instance.stopDone(
        count: locationIds.length,
        onTripDay: trip != null &&
            TravellerMilestones.tripDayNumber(trip, DateTime.now()) != null,
        source: source,
      );
      unawaited(TravellerMilestones.stopDone(trip));
    } catch (_) {
      // Analytics never breaks the tick.
    }
  }

  /// Fires the in-app review request when the user just finished the last
  /// remaining stop on a day that had a real plan (≥2 stops). Routes through
  /// the sentiment-gated flow via [_maybeSignalReviewPrompt] — the OS prompt is
  /// never shown directly, only after the user confirms they're happy.
  void _maybePromptForReviewAfterDayCompletion(
      Set<DateTime> affectedDates, Set<String> justMarkedIds) {
    for (final date in affectedDates) {
      final onDate = state.pinnedLocations.where((l) {
        final d = l.scheduledDate;
        if (d == null) return false;
        return d.year == date.year &&
            d.month == date.month &&
            d.day == date.day;
      }).toList();

      if (onDate.length < 2) continue;

      final allDone =
          onDate.every((l) => l.isDone || justMarkedIds.contains(l.id));
      if (allDone) {
        // Fire-and-forget: never block the mark-as-done UX on this.
        unawaited(_maybeSignalReviewPrompt());
        return;
      }
    }
  }

  /// Shared review-prompt gate for delight moments. Checks every non-UI
  /// eligibility rule (sessions, optimizes, saved-places, cooldown, lifetime
  /// caps, OS availability) and, only if eligible, bumps
  /// [reviewPromptTriggerProvider] so the map screen can show the sentiment
  /// dialog. Never throws; never shows the OS prompt directly.
  Future<void> _maybeSignalReviewPrompt() async {
    try {
      final eligible = await ReviewPromptService.instance.isEligibleForPrompt(
        savedPlacesCount: state.pinnedLocations.length,
      );
      if (eligible) {
        _ref.read(reviewPromptTriggerProvider.notifier).update((s) => s + 1);
      }
    } catch (_) {
      // Best-effort: a review prompt is never worth surfacing an error for.
    }
  }

  Future<void> unmarkLocationsAsDone(Set<String> locationIds) async {
    final hasAccess = await _hasWriteAccess();
    if (!hasAccess) {
      debugPrint('unmarkLocationsAsDone: Permission denied');
      return;
    }

    if (!_keepDrawnRoute) {
      clearOptimizedRoute();
      selectLeg(null);
    }

    AnalyticsService.instance.stopUndone(locationIds.length);
    final repository = _ref.read(locationRepositoryProvider);
    for (final id in locationIds) {
      try {
        await repository.updateLocation(id, {'is_done': false});
      } catch (e) {
        log('Error unmarking location as done for id $id: $e');
      }
    }
  }

  Future<void> updateLocationName(String locationId, String newName) async {
    // Permission check at function level
    final hasAccess = await _hasWriteAccess();
    if (!hasAccess) {
      debugPrint(
          'updateLocationName: Permission denied - user does not have write access');
      return;
    }

    final updatedLocations = state.pinnedLocations.map((loc) {
      if (loc.id == locationId) {
        // Return a new LocationModel with the updated name
        return loc.copyWith(name: newName);
      }
      return loc;
    }).toList();

    state = state.copyWith(pinnedLocations: updatedLocations);

    // Sync with Repository
    try {
      await _ref
          .read(locationRepositoryProvider)
          .updateLocation(locationId, {'name': newName});
    } catch (e) {
      log('Error updating name in repository: $e');
    }
  }

  /// Sets (or, with null, clears) the stop's place tag; the day map
  /// recolours its pin. Optimistic, then persisted through the whitelist.
  Future<void> updateLocationTag(String locationId, String? tag) async {
    final hasAccess = await _hasWriteAccess();
    if (!hasAccess) {
      debugPrint(
          'updateLocationTag: Permission denied - user does not have write access');
      return;
    }
    state = state.copyWith(pinnedLocations: [
      for (final loc in state.pinnedLocations)
        loc.id == locationId ? loc.copyWith(tag: tag) : loc,
    ]);
    try {
      await _ref
          .read(locationRepositoryProvider)
          .updateLocation(locationId, {'tag': tag});
    } catch (e) {
      log('Error updating tag in repository: $e');
    }
  }

  /// Replaces a location's place-type list — used for the hand-picked
  /// transport mode, which lives in that list (see place_tags.dart).
  Future<void> updateLocationPlaceTypes(
      String locationId, List<String> placeTypes) async {
    final hasAccess = await _hasWriteAccess();
    if (!hasAccess) {
      debugPrint('updateLocationPlaceTypes: Permission denied - user does not '
          'have write access');
      return;
    }
    state = state.copyWith(pinnedLocations: [
      for (final loc in state.pinnedLocations)
        loc.id == locationId ? loc.copyWith(placeTypes: placeTypes) : loc,
    ]);
    try {
      await _ref
          .read(locationRepositoryProvider)
          .updateLocation(locationId, {'place_types': placeTypes});
    } catch (e) {
      log('Error updating place types in repository: $e');
    }
  }

  /// Keeps a place's floor / unit on its row once looked up (see
  /// placeFloorLookupProvider); '' records "Google lists none" so the
  /// lookup is not repeated. Silently skipped without write access.
  Future<void> updateLocationFloor(String locationId, String floor) async {
    final hasAccess = await _hasWriteAccess();
    if (!hasAccess) return;
    state = state.copyWith(pinnedLocations: [
      for (final loc in state.pinnedLocations)
        loc.id == locationId ? loc.copyWith(floor: floor) : loc,
    ]);
    try {
      await _ref
          .read(locationRepositoryProvider)
          .updateLocation(locationId, {'floor': floor});
    } catch (e) {
      log('Error updating floor in repository: $e');
    }
  }

  Future<void> updateLocationStayDuration(
      String locationId, Duration newDuration) async {
    // Permission check at function level
    final hasAccess = await _hasWriteAccess();
    if (!hasAccess) {
      debugPrint(
          'updateLocationStayDuration: Permission denied - user does not have write access');
      return;
    }

    final updatedLocations = state.pinnedLocations.map((loc) {
      if (loc.id == locationId) {
        return loc.copyWith(stayDuration: newDuration);
      }
      return loc;
    }).toList();

    // Recalculate the route total from the stops actually on the route (in
    // route order, with this edit applied). Passing every pinned location
    // added the stays of all the other days on a multi-day trip.
    final newTotalTravelTime = _calculateTotalTime(
      [
        for (final loc in state.optimizedLocationsForSelectedDate)
          loc.id == locationId ? loc.copyWith(stayDuration: newDuration) : loc,
      ],
      state.legDetails,
      isPreview: state.isRoutePreview,
    );

    state = state.copyWith(
      pinnedLocations: updatedLocations,
      totalTravelTime: newTotalTravelTime,
    );

    debugPrint("Stay For: " + newDuration.inSeconds.toString());

    // Sync with Repository
    try {
      await _ref
          .read(locationRepositoryProvider)
          .updateLocation(locationId, {'stay_duration': newDuration.inSeconds});
    } catch (e) {
      log('Error updating stay duration in repository: $e');
    }
  }

  // ── Auto-plan apply / undo ────────────────────────────────────────────

  /// One-shot undo snapshot of the last applied distribution:
  /// id → (scheduledDate, scheduledEndDate) BEFORE the apply. Validated by
  /// fingerprint at revert time, so any intervening edit (own or a
  /// collaborator's) refuses the undo instead of clobbering it.
  Map<String, (DateTime?, DateTime?)>? _distributionSnapshot;
  String? _snapshotFingerprint;

  /// Applies an Auto-plan [plan]: every proposed change becomes ONE batch
  /// write of `scheduled_date` values (UPDATE-only — zero collaborator
  /// push notifications). Stale plans (rows changed since compute) are
  /// refused so the sheet can recompute; rows that lost a same-day
  /// duplicate race land in the Unscheduled bucket instead of being
  /// silently dropped.
  Future<ApplyDistributionResult> applyDistribution(
      DistributionPlan plan) async {
    final hasAccess = await _hasWriteAccess();
    if (!hasAccess) {
      return const ApplyDistributionResult(ApplyDistributionStatus.denied);
    }
    final current = state.pinnedLocations;
    if (distributionFingerprint(current) != plan.inputFingerprint) {
      return const ApplyDistributionResult(ApplyDistributionStatus.stale);
    }

    final byId = {for (final l in current) l.id: l};
    final targetDayById = <String, DateTime?>{};
    final byTargetDay = <DateTime, Set<String>>{};
    for (final c in plan.changes) {
      final loc = byId[c.id];
      // Belt-and-braces: the fingerprint already guarantees these flags
      // haven't changed since the engine excluded such rows.
      if (loc == null || loc.isDone || loc.isAccommodation || loc.isMultiDay) {
        continue;
      }
      if (c.newDay == null) {
        targetDayById[c.id] = null;
      } else {
        byTargetDay.putIfAbsent(c.newDay!, () => <String>{}).add(c.id);
      }
    }
    // Same-day duplicate choke point per target day; a row blocked by a
    // race (collaborator added the same place meanwhile) parks in the
    // bucket — visible and fixable, never silently skipped.
    var racedToBucket = 0;
    for (final entry in byTargetDay.entries) {
      final allowed =
          _allowedForDay(entry.value, entry.key, excludeMoving: true);
      for (final id in entry.value) {
        if (allowed.contains(id)) {
          targetDayById[id] = entry.key;
        } else {
          targetDayById[id] = null;
          racedToBucket++;
        }
      }
    }
    // A new sort: an earlier one can no longer be undone.
    _distributionSnapshot = null;
    _snapshotFingerprint = null;
    _sortedPlans = null;
    if (targetDayById.isEmpty) {
      return const ApplyDistributionResult(ApplyDistributionStatus.applied);
    }
    // Every day a place left or joined: those get optimized next.
    final changedDays = <String, DateTime>{};
    for (final e in targetDayById.entries) {
      for (final d in [byId[e.key]!.scheduledDate, e.value]) {
        if (d != null) {
          changedDays.putIfAbsent(
              dayPlanKey(d), () => DateTime(d.year, d.month, d.day));
        }
      }
    }

    final snapshot = <String, (DateTime?, DateTime?)>{
      for (final id in targetDayById.keys)
        id: (byId[id]!.scheduledDate, byId[id]!.scheduledEndDate)
    };

    final updated = [
      for (final l in current)
        targetDayById.containsKey(l.id)
            ? l.copyWith(
                scheduledDate: targetDayById[l.id],
                scheduledEndDate: null,
              )
            : l,
    ];
    // Route state is day-scoped and now stale — same reset as addLocation.
    state = state.copyWith(
      pinnedLocations: updated,
      optimizedLocationsForSelectedDate: [],
      isRoutePreview: false,
      optimizedRoute: [],
      legPolylines: [],
      legDetails: [],
      totalTravelTime: Duration.zero,
      totalDistance: 0.0,
    );
    selectLeg(null);

    final updates = <String, Map<String, dynamic>>{
      for (final e in targetDayById.entries)
        e.key: e.value == null
            ? {'scheduled_date': null}
            : {
                'scheduled_date': e.value!.toIso8601String(),
                'scheduled_end_date': null,
              }
    };
    try {
      await _ref.read(locationRepositoryProvider).updateLocationsBatch(updates);
    } catch (e) {
      debugPrint('applyDistribution: batch write failed: $e');
    }

    _distributionSnapshot = snapshot;
    _snapshotFingerprint = distributionFingerprint(state.pinnedLocations);
    final toBucket = targetDayById.values.where((d) => d == null).length;
    return ApplyDistributionResult(
      ApplyDistributionStatus.applied,
      moved: targetDayById.length - toBucket,
      toBucket: toBucket,
      racedToBucket: racedToBucket,
      changedDays: changedDays.values.toList()..sort(),
    );
  }

  /// What Undo of "Sort into days" puts back: each optimized day's plan
  /// from before (null when it had none), with the content key of the plan
  /// the sort saved, so a day someone changed since is left alone.
  Map<String, ({DayPlan? old, String savedKey})>? _sortedPlans;
  String? _sortedTripId;

  /// "Sort into days", second half (flow plan, step 3): Optimize each of
  /// [days], so the sort ends in a finished plan. The days run one after
  /// another off the map; each becomes the day's saved route, its numbers
  /// kept for the day's heading, and the selected day is drawn along its
  /// new order at the end. A day keeps its saved start and end while they
  /// are still on it; else it starts at its stay, else at its first place
  /// as the day shows it. Days with fewer than two places to visit are
  /// left as they are. [onProgress] counts the days finished.
  Future<SortedDaysResult> optimizeSortedDays(
    List<DateTime> days, {
    void Function(int done, int total)? onProgress,
  }) async {
    if (days.isEmpty || !await _hasWriteAccess()) {
      return const SortedDaysResult();
    }
    final repo = _ref.read(dayPlanRepositoryProvider);
    final generating = _ref.read(isGeneratingRouteProvider.notifier);
    final saved = <String, ({DayPlan? old, String savedKey})>{};
    String? sortedTripId;
    var optimized = 0;
    var failed = 0;
    generating.state = true;
    try {
      for (var i = 0; i < days.length; i++) {
        if (!mounted) break;
        final day = days[i];
        final onDay =
            state.pinnedLocations.where((l) => l.isActiveOnDate(day)).toList();
        final toVisit = onDay.where((l) => !l.isSkipped && !l.isDone).toList();
        final tripId = onDay.firstOrNull?.tripId;
        if (tripId == null || toVisit.length < 2) {
          onProgress?.call(i + 1, days.length);
          continue;
        }
        final old = await repo.get(tripId, day);
        final shown = orderByPlan(toVisit,
            id: (l) => l.id, addedAt: (l) => l.addedAt, plan: old);
        final start = onDay
                .where((l) =>
                    l.id == old?.startRef &&
                    old?.startRef != 'current_location')
                .firstOrNull ??
            toVisit.where((l) => l.isAccommodation).firstOrNull ??
            // A stop held first starts a day that has no other start.
            toVisit
                .where((l) => holdsOf(old)[l.id]?.kind == HoldKind.first)
                .firstOrNull ??
            shown.first;
        final rest = _nearestFirst(
            start.coordinates, shown.where((l) => l.id != start.id).toList());
        if (rest.isEmpty) {
          onProgress?.call(i + 1, days.length);
          continue;
        }
        final endRef =
            rest.any((l) => l.id == old?.endRef) ? old!.endRef : null;
        final profile =
            old?.travelStyle ?? await LegModePrefs.travelProfile(tripId);
        final overrides = {
          ...await LegModePrefs.overridesForTrip(tripId),
          ...?old?.legModes,
        };
        final maxWalk = old?.maxWalkM ?? await LegModePrefs.maxWalkMeters();
        final returnToAcc = await LegModePrefs.returnToAccommodation(tripId);
        // The start the day's heading and arrival times use.
        final session = _ref.read(tripStartTimeOverrideProvider);
        final active = _ref.read(realtimeActiveTripProvider).valueOrNull;
        final startMinute = dayStartMinute(
          planStart: old?.startMinute,
          sessionStart:
              session == null ? null : session.hour * 60 + session.minute,
          now: DateTime.now(),
          day: day,
          arrivalStart:
              arrivalDayStart(active?.id == tripId ? active : null, day),
        );
        final departure = DateTime(
            day.year, day.month, day.day, startMinute ~/ 60, startMinute % 60);
        try {
          final result = await MultiModalRouter.routeItinerary(
            origin: start.coordinates,
            originPlaceId: routingPlaceId(start),
            originId: start.id,
            orderedStops: rest,
            profile: profile,
            departureAnchor: departure,
            originStay: toVisit.any((l) => l.id == start.id)
                ? start.stayDuration
                : Duration.zero,
            legModeOverrides: overrides,
            maxWalkMeters: maxWalk.toDouble(),
            returnTo: returnToAcc && start.isAccommodation ? start : null,
            finalStopId: endRef,
            endAtAccommodation: returnToAcc,
            holds: holdsOf(old, onDay: rest.map((l) => l.id)),
          ).timeout(const Duration(seconds: 45));
          final legs = result['legDetails'] as List<Map<String, dynamic>>;
          final points = result['routePoints'] as List<LatLng>;
          if (!mounted || legs.isEmpty || points.isEmpty) {
            failed++;
          } else {
            final routed = result['orderedStops'];
            final ordered = routed is List<LocationModel> && routed.isNotEmpty
                ? routed
                : rest;
            final plan = await _saveOptimizedOrder(
              day: day,
              tripId: tripId,
              drawn: [
                if (toVisit.any((l) => l.id == start.id)) start,
                ...ordered,
              ],
              startRef: start.id,
              endRef: endRef ?? '',
              profile: profile,
              maxWalk: maxWalk,
              legModes: {
                for (final leg in legs)
                  if (overrides['${leg['fromId']}>${leg['toId']}'] != null)
                    '${leg['fromId']}>${leg['toId']}':
                        overrides['${leg['fromId']}>${leg['toId']}']!,
              },
              legs: legs,
              onMap: false,
            );
            if (plan == null) {
              failed++;
            } else {
              saved[dayPlanKey(day)] =
                  (old: old, savedKey: plan.plan.contentKey);
              sortedTripId = tripId;
              optimized++;
            }
          }
        } catch (e) {
          log('Sorted day ${dayPlanKey(day)} not optimized: $e');
          failed++;
        }
        onProgress?.call(i + 1, days.length);
      }
    } finally {
      if (mounted) {
        generating.state = false;
        // The selected day shows its new route.
        _scheduleSavedRouteSync();
      }
    }
    _sortedPlans = saved.isEmpty ? null : saved;
    _sortedTripId = sortedTripId;
    if (optimized > 0) {
      try {
        unawaited(_ref
            .read(checklistProvider.notifier)
            .mark(ChecklistStep.optimizeRoute));
      } catch (_) {}
    }
    return SortedDaysResult(optimized: optimized, failed: failed);
  }

  /// [stops] from [from], each next the nearest of the rest: the order the
  /// router starts from (it reorders by travel time when it can).
  List<LocationModel> _nearestFirst(LatLng from, List<LocationModel> stops) {
    final left = List<LocationModel>.from(stops);
    final ordered = <LocationModel>[];
    var at = from;
    while (left.isNotEmpty) {
      left.sort((a, b) => Geolocator.distanceBetween(at.latitude, at.longitude,
              a.coordinates.latitude, a.coordinates.longitude)
          .compareTo(Geolocator.distanceBetween(at.latitude, at.longitude,
              b.coordinates.latitude, b.coordinates.longitude)));
      final next = left.removeAt(0);
      ordered.add(next);
      at = next.coordinates;
    }
    return ordered;
  }

  /// One Undo for "Sort into days": the places go back to their days and
  /// each day the sort optimized gets its plan from before. False, and
  /// nothing undone, when the trip's places changed since.
  Future<bool> revertSortIntoDays() async {
    final plans = _sortedPlans;
    final tripId = _sortedTripId;
    _sortedPlans = null;
    if (!await revertDistribution()) return false;
    if (plans != null && tripId != null) {
      final repo = _ref.read(dayPlanRepositoryProvider);
      for (final e in plans.entries) {
        final day = parseDayPlanKey(e.key);
        final now = await repo.get(tripId, day);
        if (now == null || now.contentKey != e.value.savedKey) continue;
        await repo.save(e.value.old ?? DayPlan(tripId: tripId, day: day));
      }
    }
    _scheduleSavedRouteSync();
    return true;
  }

  /// Restores the dates captured by the last [applyDistribution]. Refuses
  /// (returns false) when anything — own edit, collaborator, another
  /// device — changed the rows since, so undo can never clobber newer
  /// work.
  Future<bool> revertDistribution() async {
    final snapshot = _distributionSnapshot;
    final expected = _snapshotFingerprint;
    if (snapshot == null || expected == null) return false;
    if (distributionFingerprint(state.pinnedLocations) != expected) {
      _distributionSnapshot = null;
      _snapshotFingerprint = null;
      return false;
    }

    final updated = [
      for (final l in state.pinnedLocations)
        snapshot.containsKey(l.id)
            ? l.copyWith(
                scheduledDate: snapshot[l.id]!.$1,
                scheduledEndDate: snapshot[l.id]!.$2,
              )
            : l,
    ];
    state = state.copyWith(
      pinnedLocations: updated,
      optimizedLocationsForSelectedDate: [],
      isRoutePreview: false,
      optimizedRoute: [],
      legPolylines: [],
      legDetails: [],
      totalTravelTime: Duration.zero,
      totalDistance: 0.0,
    );
    selectLeg(null);

    final updates = <String, Map<String, dynamic>>{
      for (final e in snapshot.entries)
        e.key: e.value.$1 == null
            ? {'scheduled_date': null}
            : {
                'scheduled_date': e.value.$1!.toIso8601String(),
                'scheduled_end_date': e.value.$2?.toIso8601String(),
              }
    };
    try {
      await _ref.read(locationRepositoryProvider).updateLocationsBatch(updates);
    } catch (e) {
      debugPrint('revertDistribution: batch write failed: $e');
    }
    _distributionSnapshot = null;
    _snapshotFingerprint = null;
    return true;
  }

  /// Puts every place still to sort (no day) on [day]: the All days
  /// sheet's "PUT ON DAY 4" (board App-21), offered for an EMPTY day, so no
  /// day's saved order or route changes. Returns how many places moved.
  Future<int> putUnscheduledOn(DateTime day) async {
    if (!await _hasWriteAccess()) return 0;
    final d = DateTime(day.year, day.month, day.day);
    final ids = {
      for (final l in state.pinnedLocations)
        if (l.scheduledDate == null) l.id
    };
    if (ids.isEmpty) return 0;
    state = state.copyWith(pinnedLocations: [
      for (final l in state.pinnedLocations)
        ids.contains(l.id) ? l.copyWith(scheduledDate: d) : l,
    ]);
    try {
      await _ref.read(locationRepositoryProvider).updateLocationsBatch({
        for (final id in ids)
          id: {
            'scheduled_date': d.toIso8601String(),
            'scheduled_end_date': null,
          },
      });
    } catch (e) {
      debugPrint('putUnscheduledOn: batch write failed: $e');
    }
    return ids.length;
  }

  /// Clears [locationId]'s date: the row moves to the trip's Unscheduled
  /// bucket but stays in the trip. Refused for rows that must keep a day —
  /// accommodations (DB CHECK requires a date), completed places, and
  /// multi-day stays.
  Future<void> clearLocationSchedule(String locationId) async {
    final hasAccess = await _hasWriteAccess();
    if (!hasAccess) {
      debugPrint('clearLocationSchedule: Permission denied');
      return;
    }
    final idx = state.pinnedLocations.indexWhere((l) => l.id == locationId);
    if (idx == -1) return;
    final loc = state.pinnedLocations[idx];
    if (loc.isAccommodation || loc.isDone || loc.isMultiDay) {
      debugPrint('clearLocationSchedule: refused for '
          '${loc.isAccommodation ? 'accommodation' : loc.isDone ? 'done' : 'multi-day'} row');
      return;
    }

    final updated = [
      for (final l in state.pinnedLocations)
        if (l.id == locationId)
          l.copyWith(scheduledDate: null, scheduledEndDate: null)
        else
          l,
    ];
    state = state.copyWith(pinnedLocations: updated);

    try {
      await _ref.read(locationRepositoryProvider).updateLocation(locationId, {
        'scheduled_date': null,
      });
    } catch (e) {
      debugPrint('Error clearing schedule: $e');
    }
  }

  Future<void> updateLocationScheduledDate(
      String locationId, DateTime newDate) async {
    // Permission check at function level
    final hasAccess = await _hasWriteAccess();
    if (!hasAccess) {
      debugPrint(
          'updateLocationScheduledDate: Permission denied - user does not have write access');
      return;
    }

    final locations = state.pinnedLocations;
    // Same-day duplicate choke point (move semantics: the row itself is
    // excluded — moving onto a day you already occupy is a no-op).
    final allowed = _allowedForDay({locationId}, newDate, excludeMoving: true);
    if (!allowed.contains(locationId)) {
      debugPrint('updateLocationScheduledDate: blocked — same place already '
          'on that day');
      return;
    }
    DateTime? movedSpanEnd;
    final updatedLocations = locations.map((loc) {
      if (loc.id == locationId) {
        // A stay range moves WHOLE — see shiftedSpanEnd. An unscheduled row
        // has no span (repo clears end with the date), so its oldStart is
        // moot — newDate keeps the delta at zero.
        movedSpanEnd = shiftedSpanEnd(
          oldStart: loc.scheduledDate ?? newDate,
          oldEnd: loc.scheduledEndDate,
          newStart: newDate,
        );
        return loc.copyWith(
            scheduledDate: newDate, scheduledEndDate: movedSpanEnd);
      }
      return loc;
    }).toList();

    state = state.copyWith(pinnedLocations: updatedLocations);

    // Sync with Repository
    try {
      await _ref.read(locationRepositoryProvider).updateLocation(locationId, {
        'scheduled_date': newDate.toIso8601String(),
        'scheduled_end_date': movedSpanEnd?.toIso8601String(),
      });
    } catch (e) {
      log('Error updating scheduled date in repository: $e');
    }
  }

  /// THE write-path same-day duplicate gate: of [candidateIds] (rows about
  /// to be scheduled onto [day]), returns the subset that may proceed.
  /// [excludeMoving] = move semantics (the rows themselves don't count as
  /// occupants); copies keep them counted, so copying a place onto its own
  /// day is blocked. Occupancy counts SCHEDULED rows only — unscheduled
  /// rows phantom-occupy their creation day via the createdAt fallback.
  Set<String> _allowedForDay(Set<String> candidateIds, DateTime day,
      {required bool excludeMoving}) {
    final dayK = DateTime(day.year, day.month, day.day);
    final pinned = state.pinnedLocations;
    final moving = pinned
        .where((l) => candidateIds.contains(l.id))
        .map(placeKeyOfModel)
        .toList();
    final occupants = pinned
        .where((l) =>
            (!excludeMoving || !candidateIds.contains(l.id)) &&
            l.scheduledDate != null &&
            l.isActiveOnDate(dayK))
        .map(placeKeyOfModel);
    return filterSameDayDuplicates(
      moving: moving,
      occupantsOnDay: occupants,
    ).allowedIds;
  }

  /// Sets a location's stay range. Pass [end] = null (default) to clear the
  /// range and revert to single-day. When [end] equals [start] (same day),
  /// also clears the range — there's no point storing a redundant end.
  /// Otherwise the location appears on every day in `[start..end]` across
  /// the trip details screen and the per-day plan filter.
  Future<void> setLocationDateRange(
      String locationId, DateTime start, DateTime? end) async {
    final hasAccess = await _hasWriteAccess();
    if (!hasAccess) {
      debugPrint('setLocationDateRange: Permission denied');
      return;
    }

    final startKey = DateTime(start.year, start.month, start.day);
    DateTime? endKey;
    if (end != null) {
      final candidate = DateTime(end.year, end.month, end.day);
      if (candidate.isAfter(startKey)) {
        endKey = candidate;
      }
    }

    // Optimistic local update.
    final updatedLocations = state.pinnedLocations.map((loc) {
      if (loc.id != locationId) return loc;
      return loc.copyWith(
        scheduledDate: startKey,
        scheduledEndDate: endKey,
      );
    }).toList();
    state = state.copyWith(pinnedLocations: updatedLocations);

    try {
      await _ref.read(locationRepositoryProvider).updateLocation(
        locationId,
        {
          'scheduled_date': startKey.toIso8601String(),
          'scheduled_end_date': endKey?.toIso8601String(),
        },
      );
    } catch (e) {
      log('Error setting location date range in repository: $e');
    }
  }

  /// Removes [locationId] from [day] ONLY. Single-day rows are deleted
  /// outright; a multi-day row (e.g. an accommodation spanning the trip)
  /// keeps its other days — an edge day shrinks the range, a middle day
  /// SPLITS the row into two ranges around it. Falls back to a full delete
  /// when [day] isn't inside the row's span.
  Future<void> removeLocationFromDay(String locationId, DateTime day) async {
    final idx = state.pinnedLocations.indexWhere((l) => l.id == locationId);
    if (idx == -1) {
      await removeLocation(locationId);
      return;
    }
    final loc = state.pinnedLocations[idx];
    // An unscheduled row isn't ON any day — removing it "from a day" can
    // only mean removing it outright.
    final startRaw = loc.scheduledDate;
    if (startRaw == null) {
      await removeLocation(locationId);
      return;
    }
    final start = DateTime(startRaw.year, startRaw.month, startRaw.day);
    final endRaw = loc.scheduledEndDate ?? startRaw;
    final end = DateTime(endRaw.year, endRaw.month, endRaw.day);
    final d = DateTime(day.year, day.month, day.day);

    // Single-day row, or the day isn't inside the span → full delete.
    if (!end.isAfter(start) || d.isBefore(start) || d.isAfter(end)) {
      await removeLocation(locationId);
      return;
    }

    final hasAccess = await _hasWriteAccess();
    if (!hasAccess) {
      debugPrint('removeLocationFromDay: Permission denied');
      return;
    }

    if (d == start) {
      await setLocationDateRange(
          locationId, DateTime(d.year, d.month, d.day + 1), end);
      return;
    }
    if (d == end) {
      await setLocationDateRange(
          locationId, start, DateTime(d.year, d.month, d.day - 1));
      return;
    }

    // Middle day: shrink the original to [start .. day-1], then clone the
    // row for [day+1 .. end]. Shrink FIRST — for accommodations the DB's
    // one-per-day exclusion constraint would reject an overlapping clone.
    await setLocationDateRange(
        locationId, start, DateTime(d.year, d.month, d.day - 1));

    final tailStart = DateTime(d.year, d.month, d.day + 1);
    final DateTime? tailEnd = end.isAfter(tailStart) ? end : null;
    final clone = loc.copyWith(
      id: const Uuid().v4(),
      scheduledDate: tailStart,
      scheduledEndDate: tailEnd,
      travelTimeFromPrevious: null,
      distanceFromPrevious: null,
    );
    state = state.copyWith(pinnedLocations: [...state.pinnedLocations, clone]);
    try {
      final savedLoc = SavedLocation(
        id: clone.id,
        userId: '',
        fingerprint: '',
        name: clone.name,
        lat: clone.coordinates.latitude,
        lng: clone.coordinates.longitude,
        isSkipped: clone.isSkipped,
        isDone: clone.isDone,
        doneAt: clone.doneAt,
        isAccommodation: clone.isAccommodation,
        tag: clone.tag,
        placeTypes: clone.placeTypes.isEmpty ? null : clone.placeTypes,
        floor: clone.floor,
        stayDuration: clone.stayDuration.inSeconds,
        scheduledDate: tailStart,
        scheduledEndDate: tailEnd,
        createdAt: clone.addedAt,
        tripId: loc.tripId,
        photoReference: clone.photoReference,
        photoReferences:
            clone.photoReferences.isEmpty ? null : clone.photoReferences,
        photoAttributions: clone.photoAttributions,
        placeId: clone.placeId,
        originalName: clone.originalName,
        googleOpeningHours: clone.googleOpeningHours,
        userClosingMinuteOverride: clone.userClosingMinuteOverride,
        hoursLastRefreshedAt: clone.hoursLastRefreshedAt,
      );
      await _ref.read(locationRepositoryProvider).addLocation(savedLoc);
    } catch (e) {
      log('Error splitting multi-day location $locationId: $e');
    }
  }

  /// Bulk variant of [removeLocationFromDay] — used by selection-mode
  /// delete so a spanning accommodation caught in the selection only loses
  /// the day being viewed.
  Future<void> removeLocationsFromDay(
      Set<String> locationIds, DateTime day) async {
    for (final id in locationIds) {
      await removeLocationFromDay(id, day);
    }
  }

  // ── Accommodation (one per trip-day) ──────────────────────────────────

  /// Other accommodations whose day range overlaps [start..end] — the rows
  /// that would break the one-accommodation-per-day rule if [locationId]
  /// became the accommodation for that range.
  List<LocationModel> accommodationConflicts(
      String locationId, DateTime start, DateTime end) {
    final s = DateTime(start.year, start.month, start.day);
    final e = DateTime(end.year, end.month, end.day);
    return state.pinnedLocations.where((loc) {
      if (loc.id == locationId || !loc.isAccommodation) return false;
      // Accommodations always carry dates (DB CHECK) — null can't conflict.
      final oRaw = loc.scheduledDate;
      if (oRaw == null) return false;
      final oS = DateTime(oRaw.year, oRaw.month, oRaw.day);
      final oERaw = loc.scheduledEndDate ?? oRaw;
      final oE = DateTime(oERaw.year, oERaw.month, oERaw.day);
      return !(oE.isBefore(s) || oS.isAfter(e));
    }).toList();
  }

  /// Flags [locationId] as the accommodation for [start..end] (inclusive),
  /// first un-flagging every id in [replaceIds] (conflicts the user approved
  /// replacing). Callers must pass the current [accommodationConflicts] as
  /// [replaceIds]; the replaced rows are cleared FIRST because the DB's
  /// exclusion constraint (`locations_one_accommodation_per_day`) rejects an
  /// overlapping accommodation range. If a concurrent collaborator write
  /// still trips the constraint, this returns false and the optimistic
  /// state heals on the next realtime sync.
  Future<bool> setAccommodation(
    String locationId, {
    required DateTime start,
    required DateTime end,
    List<String> replaceIds = const [],
  }) async {
    final hasAccess = await _hasWriteAccess();
    if (!hasAccess) {
      debugPrint('setAccommodation: Permission denied');
      return false;
    }

    final startKey = DateTime(start.year, start.month, start.day);
    final endKeyRaw = DateTime(end.year, end.month, end.day);
    final DateTime? endKey = endKeyRaw.isAfter(startKey) ? endKeyRaw : null;

    // Same-day duplicate choke point across the whole covered range.
    final target =
        state.pinnedLocations.where((l) => l.id == locationId).toList();
    if (target.isNotEmpty) {
      final movingKey = placeKeyOfModel(target.first);
      for (var d = startKey;
          !d.isAfter(endKey ?? startKey);
          d = DateTime(d.year, d.month, d.day + 1)) {
        final occupants = state.pinnedLocations
            .where((l) =>
                l.id != locationId &&
                !replaceIds.contains(l.id) &&
                l.scheduledDate != null &&
                l.isActiveOnDate(d))
            .map(placeKeyOfModel);
        final ok = filterSameDayDuplicates(
                moving: [movingKey], occupantsOnDay: occupants)
            .allowedIds;
        if (ok.isEmpty) {
          debugPrint('setAccommodation: blocked — same place already '
              'scheduled on ${d.toIso8601String()}');
          return false;
        }
      }
    }

    // Optimistic local update (target flagged + dated, conflicts cleared).
    final updated = state.pinnedLocations.map((loc) {
      if (loc.id == locationId) {
        return loc.copyWith(
          isAccommodation: true,
          scheduledDate: startKey,
          scheduledEndDate: endKey,
        );
      }
      if (replaceIds.contains(loc.id)) {
        return loc.copyWith(isAccommodation: false);
      }
      return loc;
    }).toList();
    state = state.copyWith(pinnedLocations: updated);

    final repo = _ref.read(locationRepositoryProvider);
    try {
      for (final id in replaceIds) {
        await repo.updateLocation(id, {'is_accommodation': false});
      }
      await repo.updateLocation(locationId, {
        'is_accommodation': true,
        'scheduled_date': startKey.toIso8601String(),
        'scheduled_end_date': endKey?.toIso8601String(),
      });
      return true;
    } catch (e) {
      log('Error setting accommodation: $e');
      return false;
    }
  }

  /// Removes the accommodation flag (the place itself stays on the trip).
  Future<void> clearAccommodation(String locationId) async {
    final hasAccess = await _hasWriteAccess();
    if (!hasAccess) return;
    final updated = state.pinnedLocations
        .map((loc) =>
            loc.id == locationId ? loc.copyWith(isAccommodation: false) : loc)
        .toList();
    state = state.copyWith(pinnedLocations: updated);
    try {
      await _ref
          .read(locationRepositoryProvider)
          .updateLocation(locationId, {'is_accommodation': false});
    } catch (e) {
      log('Error clearing accommodation: $e');
    }
  }

  /// Sets (or clears) the user-supplied closing-time override for a single
  /// location. Pass [minutes] = `null` to clear (the simulation will then
  /// fall back to Google's hours).
  Future<void> setUserClosingMinuteOverride(
      String locationId, int? minutes) async {
    final hasAccess = await _hasWriteAccess();
    if (!hasAccess) {
      debugPrint('setUserClosingMinuteOverride: Permission denied');
      return;
    }
    try {
      await _ref.read(locationRepositoryProvider).updateLocation(
        locationId,
        {'user_closing_minute_override': minutes},
      );
    } catch (e) {
      log('Error setting closing override: $e');
    }
  }

  /// Re-fetches a place's hours from Google Places and persists them along
  /// with the refresh timestamp. Caller passes [placeId] so this works in
  /// every context (active trip, trip details, …) without a state lookup.
  /// Returns true on success, false if Places API returned nothing or a
  /// permission/auth check blocked the write.
  Future<bool> refreshLocationHours(String locationId, String placeId) async {
    final hasAccess = await _hasWriteAccess();
    if (!hasAccess) {
      debugPrint('refreshLocationHours: Permission denied');
      return false;
    }
    final details = await PlacesService.getPlaceDetails(placeId);
    if (details == null) return false;
    try {
      await _ref.read(locationRepositoryProvider).updateLocation(
        locationId,
        {
          'google_opening_hours': details.openingHours,
          'hours_last_refreshed_at': DateTime.now(),
        },
      );
      return true;
    } catch (e) {
      log('Error refreshing hours: $e');
      return false;
    }
  }

  Future<void> updateMultipleLocationsScheduledDate(
      Set<String> locationIds, DateTime newDate) async {
    // Permission check at function level
    final hasAccess = await _hasWriteAccess();
    if (!hasAccess) {
      debugPrint(
          'updateMultipleLocationsScheduledDate: Permission denied - user does not have write access');
      return;
    }

    // Same-day duplicate choke point (move semantics).
    final locationIdsAllowed =
        _allowedForDay(locationIds, newDate, excludeMoving: true);
    if (locationIdsAllowed.isEmpty) {
      debugPrint(
          'updateMultipleLocationsScheduledDate: all blocked — same place '
          'already on that day');
      return;
    }
    locationIds = locationIdsAllowed;

    // Stay ranges move WHOLE — see shiftedSpanEnd (start-only writes left
    // start > end and the rows vanished from every day list).
    final spanEnds = <String, DateTime?>{};
    final updatedLocations = state.pinnedLocations.map((loc) {
      if (locationIds.contains(loc.id)) {
        // Unscheduled rows have no span — oldStart is moot (delta zero).
        final newEnd = shiftedSpanEnd(
          oldStart: loc.scheduledDate ?? newDate,
          oldEnd: loc.scheduledEndDate,
          newStart: newDate,
        );
        spanEnds[loc.id] = newEnd;
        return loc.copyWith(scheduledDate: newDate, scheduledEndDate: newEnd);
      }
      return loc;
    }).toList();

    state = state.copyWith(pinnedLocations: updatedLocations);

    // Sync multiple updates with Repository
    final repository = _ref.read(locationRepositoryProvider);
    await Future.wait(locationIds.map((id) async {
      try {
        await repository.updateLocation(id, {
          'scheduled_date': newDate.toIso8601String(),
          'scheduled_end_date': spanEnds[id]?.toIso8601String(),
        });
      } catch (e) {
        log('Error updating scheduled date for id $id: $e');
      }
    }));
  }

  Future<void> copyMultipleLocationsToDate(
      Set<String> locationIds, DateTime newDate) async {
    // Permission check at function level
    final hasAccess = await _hasWriteAccess();
    if (!hasAccess) {
      debugPrint(
          'copyMultipleLocationsToDate: Permission denied - user does not have write access');
      return;
    }

    // Same-day duplicate choke point (copy semantics: the source rows DO
    // count as occupants — copying a place onto the day it already
    // occupies duplicates it).
    final locationIdsAllowed =
        _allowedForDay(locationIds, newDate, excludeMoving: false);
    if (locationIdsAllowed.isEmpty) {
      debugPrint('copyMultipleLocationsToDate: all blocked — same place '
          'already on that day');
      return;
    }
    final locationsToCopy = state.pinnedLocations
        .where((loc) => locationIdsAllowed.contains(loc.id))
        .toList();

    // Get the REALTIME active trip to associate copied locations with it
    final activeTripAsync = _ref.read(realtimeActiveTripProvider);
    final activeTrip = activeTripAsync.valueOrNull;

    final newLocations = locationsToCopy.map((loc) {
      // Create a new location with a new ID and the new date. A copy is a
      // fresh plan for that day: it starts ACTIVE even when the original is
      // done or skipped (same rule as copying a whole trip by code), and
      // travel details don't apply to the new date yet.
      return loc.copyWith(
        id: const Uuid().v4(),
        scheduledDate: newDate,
        isDone: false,
        doneAt: null,
        isSkipped: false,
        travelTimeFromPrevious: null,
        distanceFromPrevious: null,
      );
    }).toList();

    if (newLocations.isNotEmpty) {
      // Sync new locations with Repository
      final repository = _ref.read(locationRepositoryProvider);
      for (final loc in newLocations) {
        try {
          final savedLoc = SavedLocation(
            id: loc.id,
            userId: '',
            fingerprint: '',
            name: loc.name,
            lat: loc.coordinates.latitude,
            lng: loc.coordinates.longitude,
            isSkipped: loc.isSkipped,
            isDone: loc.isDone,
            isAccommodation: loc.isAccommodation,
            // A copy keeps its tag (same rule as copying a trip by code).
            tag: loc.tag,
            placeTypes: loc.placeTypes.isEmpty ? null : loc.placeTypes,
            floor: loc.floor,
            stayDuration: loc.stayDuration.inSeconds,
            scheduledDate: loc.scheduledDate,
            createdAt: loc.addedAt,
            // IMPORTANT: Associate with active trip if available, null if no trip is active
            tripId: activeTrip?.id,
            photoReference: loc.photoReference,
            photoReferences:
                loc.photoReferences.isEmpty ? null : loc.photoReferences,
            photoAttributions: loc.photoAttributions,
            placeId: loc.placeId,
            originalName: loc.originalName,
            googleOpeningHours: loc.googleOpeningHours,
            userClosingMinuteOverride: loc.userClosingMinuteOverride,
            hoursLastRefreshedAt: loc.hoursLastRefreshedAt,
            // Copies start fresh as a single-day stop — copying a multi-day
            // range to a new anchor would be ambiguous; user can re-set
            // the range on the new copy explicitly.
          );
          debugPrint(
              'copyMultipleLocationsToDate: Copying "${savedLoc.name}" with tripId=${savedLoc.tripId ?? "null (no trip)"}');
          await repository.addLocation(savedLoc);
        } catch (e) {
          log('Error copying to repository for id ${loc.id}: $e');
        }
      }
    }
  }

  void updateCurrentLocation(LatLng location) {
    // PERFORMANCE: Only update if location changed significantly (>20m)
    // This prevents cascading provider rebuilds from minor GPS fluctuations
    if (state.currentLocation != null) {
      final distance = Geolocator.distanceBetween(
        state.currentLocation!.latitude,
        state.currentLocation!.longitude,
        location.latitude,
        location.longitude,
      );

      // 3m: dedupe GPS jitter only. The heavy consumers no longer watch
      // this field (bitmaps cached; polylines/leg providers narrowed), so
      // a moving pin costs one cheap marker-set assembly per emission.
      if (distance < 3) {
        return;
      }
    }

    state = state.copyWith(currentLocation: location);
  }

  /// [finalLocationId]: the user's optional "end the day at" stop. null =
  /// let the optimizer decide. Stored in state so re-runs can replay it.
  Future<void> generateOptimizedRoute(
      {String? startLocationId,
      String? finalLocationId,
      required DateTime selectedDate,
      String? screen}) async {
    // OPTIMIZATION: Cancel previous route generation debounce if it exists
    _routeOptimizationDebounceTimer?.cancel();

    // Show "Optimizing…" from the tap, not 500 ms later — the debounce gap
    // read as the button doing nothing. The early-return paths below reset
    // the flag, and the real run's finally block always clears it.
    _ref.read(isGeneratingRouteProvider.notifier).state = true;
    // The wait panel (board UX-7b) counts from the tap too.
    _ref.read(optimizeProgressProvider.notifier).state =
        OptimizeProgress(day: dayKey(selectedDate), startedAt: DateTime.now());

    // OPTIMIZATION: Debounce the route generation by 500ms to prevent excessive API calls
    // when user is rapidly changing dates or locations
    _routeOptimizationDebounceTimer =
        Timer(const Duration(milliseconds: 500), () {
      _performRouteOptimization(
        startLocationId: startLocationId,
        finalLocationId: finalLocationId,
        selectedDate: selectedDate,
        screen: screen,
      );
    });
  }

  /// [screen] ('map' or 'trip') asks for the result card there; re-runs
  /// from the timing fixes pass none.
  Future<void> _performRouteOptimization({
    String? startLocationId,
    String? finalLocationId,
    required DateTime selectedDate,
    String? screen,
  }) async {
    // Filter locations to only include those active on the selected date.
    // Multi-day stays (e.g. an accommodation set to span the whole trip)
    // appear on every day in their `[scheduledDate..scheduledEndDate]` range.
    final allLocations = state.pinnedLocations;
    final locationsForDate = allLocations.where((loc) {
      if (loc.isSkipped || loc.isDone) return false;
      return loc.isActiveOnDate(selectedDate);
    }).toList();

    if (locationsForDate.isEmpty) {
      _ref.read(isGeneratingRouteProvider.notifier).state = false;
      _ref.read(optimizeProgressProvider.notifier).state = null;
      return;
    }

    try {
      // 1. Determine the starting point and the list of locations to be optimized.
      LatLng startPoint;
      // The start's Google place id when the day starts at a saved place:
      // the first leg then leaves from its access point.
      String? startPlaceId;
      List<LocationModel> locationsToOptimize = List.from(locationsForDate);
      String effectiveStartLocationId = '';

      if (startLocationId == 'current_location' &&
          state.currentLocation != null) {
        startPoint = state.currentLocation!;
        effectiveStartLocationId = 'current_location';
      } else if (startLocationId != null &&
          startLocationId != 'current_location') {
        // Look up the start location in pinnedLocations (not just
        // locationsForDate). This lets the user anchor the route to a
        // skipped or done stop — those are filtered out of the optimize
        // list but their coordinates are still a useful start point
        // (e.g. "we're done with the museum, plan the rest from here").
        final startLocation = state.pinnedLocations.firstWhere(
          (loc) => loc.id == startLocationId,
          orElse: () => locationsForDate.first,
        );

        startPoint = startLocation.coordinates;
        startPlaceId = routingPlaceId(startLocation);
        effectiveStartLocationId = startLocation.id;
        // If the anchor IS one of the day's optimizable stops, remove it
        // from the list so the optimizer doesn't visit it twice. Skipped/
        // done anchors aren't in locationsToOptimize to begin with, so
        // removeWhere is a no-op for them — exactly what we want.
        locationsToOptimize
            .removeWhere((loc) => loc.id == effectiveStartLocationId);
      } else {
        // This is the primary fallback logic. If no start location is specified, or if the
        // specified one is invalid (e.g., from a different date), we land here.
        //
        // Only auto-anchor to the device GPS when it's plausibly near the
        // stops. Without this, paths that skip the start-point chooser (e.g.
        // the first-ever optimize) would route a leg from another region —
        // a phone in Cambodia anchoring the Lisbon sample trip. The chooser's
        // own guard handles the dialog path; this covers every other caller.
        final current = state.currentLocation;
        final currentUsable = current != null &&
            minMetersToAny(
                    current, locationsForDate.map((l) => l.coordinates)) <=
                kForeignFallbackMeters;
        if (currentUsable) {
          startPoint = current;
          effectiveStartLocationId = 'current_location';
        } else {
          // Ultimate fallback: use the first location in the list (also the
          // safe choice when the device is far from every stop). The check at
          // the top of the function ensures locationsForDate is not empty.
          startPoint = locationsForDate.first.coordinates;
          startPlaceId = routingPlaceId(locationsForDate.first);
          effectiveStartLocationId = locationsForDate.first.id;
          locationsToOptimize.removeAt(0);
        }
      }
      state = state.copyWith(startLocationId: effectiveStartLocationId);
      // The list's times count the start stop's own visit before the first
      // leg when the day starts at a stop still to see; transit departures
      // are asked for from the end of it.
      final startStopStay = locationsForDate
              .where((l) => l.id == effectiveStartLocationId)
              .firstOrNull
              ?.stayDuration ??
          Duration.zero;

      if (locationsToOptimize.isEmpty) {
        clearOptimizedRoute();
        _ref.read(isGeneratingRouteProvider.notifier).state = false;
        return;
      }
      final startStop = allLocations
          .where((l) => l.id == effectiveStartLocationId)
          .firstOrNull;
      _advanceOptimize(
        OptimizeStep.read,
        stops: locationsForDate.length,
        startLabel: effectiveStartLocationId == 'current_location'
            ? 'where you are'
            : startStop == null
                ? null
                : startStop.isAccommodation
                    ? 'your stay'
                    : startStop.name,
      );

      // How the day is routed: read once, used by both routes below.
      final routingTripId = locationsForDate.first.tripId ?? 'no_trip';
      final travelProfile = await LegModePrefs.travelProfile(routingTripId);
      final legOverrides = await LegModePrefs.overridesForTrip(routingTripId);
      final prefMaxWalk = await LegModePrefs.maxWalkMeters();
      // Loop home: when the day STARTS at its accommodation, that stop was
      // pulled out of the optimize list — without this, the plan just
      // ended at the last sight. The router appends a routed return leg.
      // (An accommodation elsewhere in the list is already pinned as the
      // day's destination — no return leg needed there.)
      // "Return to accommodation" (per-trip, default ON): the day ends at
      // the hotel. OFF = open-ended day — no loop-home leg, and an in-list
      // accommodation is routed as an ordinary stop.
      final returnToAcc =
          await LegModePrefs.returnToAccommodation(routingTripId);
      LocationModel? returnAccommodation;
      final dayAccommodations =
          locationsForDate.where((l) => l.isAccommodation).toList();
      if (returnToAcc &&
          dayAccommodations.isNotEmpty &&
          effectiveStartLocationId == dayAccommodations.first.id) {
        returnAccommodation = dayAccommodations.first;
      }

      // ── The traveller's own order, for the comparison ──────────────────
      // The same stops from the same start, in the order the day shows,
      // routed exactly as a saved order is (flow plan, step 3): same style,
      // same ride home, no reordering. The two routes then differ by the
      // order alone, which is what "compared with your order" claims. Runs
      // alongside Optimize and never holds it up; on failure the card shows
      // the new route alone and no time saved is claimed.
      final savedTripId = locationsForDate.first.tripId;
      final shownPlan = savedTripId == null
          ? null
          : await _ref
              .read(dayPlanRepositoryProvider)
              .get(savedTripId, selectedDate);
      final shownIds = orderByPlan(
        allLocations.where((l) => l.isActiveOnDate(selectedDate)).toList(),
        id: (l) => l.id,
        addedAt: (l) => l.addedAt,
        plan: shownPlan,
      ).map((l) => l.id).toList();
      final startIsStop =
          locationsForDate.any((l) => l.id == effectiveStartLocationId);
      // The day's start comes first, as a saved order starts at its first
      // stop still to visit.
      final yourOrder = [
        if (startIsStop) effectiveStartLocationId,
        ...shownIds.where((id) => id != effectiveStartLocationId),
      ];
      final yourStops = [
        for (final id in yourOrder)
          ...locationsToOptimize.where((l) => l.id == id),
      ];
      final originalOrder = yourStops;
      Future<List<Map<String, dynamic>>> yourLegsFuture =
          Future.value(const []);
      if (yourStops.length >= 2) {
        yourLegsFuture = MultiModalRouter.routeItinerary(
          origin: startPoint,
          originPlaceId: startPlaceId,
          originId: effectiveStartLocationId.isEmpty
              ? 'start'
              : effectiveStartLocationId,
          orderedStops: yourStops,
          profile: travelProfile,
          departureAnchor: _ref.read(effectiveTripStartTimeProvider),
          originStay: startStopStay,
          legModeOverrides: legOverrides,
          maxWalkMeters: prefMaxWalk.toDouble(),
          returnTo: returnAccommodation,
          endAtAccommodation: returnToAcc,
          keepOrder: true,
          // The same clock as the Optimize route: set times are waited for.
          holds: holdsOf(shownPlan, onDay: yourStops.map((l) => l.id)),
        )
            .timeout(const Duration(seconds: 45))
            .then<List<Map<String, dynamic>>>((r) =>
                r['legDetails'] as List<Map<String, dynamic>>? ?? const [])
            .catchError((Object e) {
          debugPrint('Route along your order failed: $e');
          return const <Map<String, dynamic>>[];
        });
      }

      // OPTIMIZATION: Run clustering on an isolate to prevent UI blocking.
      // A fixed distance, not the Map settings one: that slider only
      // changes the circles on the map (flow plan, "Areas and Nearby").
      const proximityThreshold = kDefaultAreaDistanceMeters;
      final clusterResult = await IsolateUtils.clusterLocationsIsolate(
          locationsToOptimize, proximityThreshold);
      _advanceOptimize(OptimizeStep.group);

      // OPTIMIZATION: Reconstruct clusters from isolate result
      final List<List<LocationModel>> clusters = [];
      for (final clusterData in clusterResult['clusters'] as List) {
        final cluster = <LocationModel>[];
        for (final locData in clusterData as List) {
          // Find the matching location object
          final matching = locationsToOptimize.firstWhere(
            (loc) => loc.id == locData['id'],
            orElse: () => locationsToOptimize.first,
          );
          cluster.add(matching);
        }
        clusters.add(cluster);
      }

      List<List<LocationModel>> orderedClusters = [];
      LatLng currentPoint = startPoint;

      // OPTIMIZATION: Use simplified nearest-cluster finding
      while (clusters.isNotEmpty) {
        List<LocationModel>? closestCluster;
        double minDistance = double.infinity;

        for (final cluster in clusters) {
          // Find the nearest location in this cluster
          for (final location in cluster) {
            final distance = Geolocator.distanceBetween(
                currentPoint.latitude,
                currentPoint.longitude,
                location.coordinates.latitude,
                location.coordinates.longitude);
            if (distance < minDistance) {
              minDistance = distance;
              closestCluster = cluster;
            }
          }
        }

        if (closestCluster != null) {
          clusters.remove(closestCluster);
          // WITHIN-cluster order used to be the order the user ADDED the
          // places — the "visit 2, then walk back to 3" bug. Nearest-
          // neighbor from the entry point fixes the fallback path (the
          // primary path is Google's travel-time TSP in the router, which
          // overrides this order entirely when it succeeds).
          final remaining = List<LocationModel>.from(closestCluster);
          final orderedMembers = <LocationModel>[];
          var walkPoint = currentPoint;
          while (remaining.isNotEmpty) {
            LocationModel? nearest;
            var nearestDist = double.infinity;
            for (final loc in remaining) {
              final dist = Geolocator.distanceBetween(
                  walkPoint.latitude,
                  walkPoint.longitude,
                  loc.coordinates.latitude,
                  loc.coordinates.longitude);
              if (dist < nearestDist) {
                nearestDist = dist;
                nearest = loc;
              }
            }
            orderedMembers.add(nearest!);
            remaining.remove(nearest);
            walkPoint = nearest.coordinates;
          }
          orderedClusters.add(orderedMembers);
          // Next cluster is chosen from where this one actually ENDS —
          // the old "farthest from cluster center" reference point had no
          // relationship to the walking path.
          currentPoint = orderedMembers.last.coordinates;
        } else {
          break;
        }
      }

      final finalOrderedWaypoints =
          orderedClusters.expand((cluster) => cluster).toList();

      // Multi-modal routing along OUR order: one anchor-mode chain call,
      // then per-leg mode resolution (walk/transit/drive ladder + the user's
      // per-leg overrides + failure cascades). Longer timeout than the old
      // single call: transit legs are fetched sequentially so departure
      // times can chain off cumulative arrival + stay.
      // The user's "end the day at" stop — honored only if it's actually
      // one of today's routed stops (not the start anchor, not dropped).
      final finalId = finalLocationId != null &&
              finalLocationId != effectiveStartLocationId &&
              finalOrderedWaypoints.any((l) => l.id == finalLocationId)
          ? finalLocationId
          : null;
      state = state.copyWith(finalLocationId: finalId ?? '');
      final routeResult = await MultiModalRouter.routeItinerary(
        origin: startPoint,
        originPlaceId: startPlaceId,
        originId: effectiveStartLocationId.isEmpty
            ? 'start'
            : effectiveStartLocationId,
        orderedStops: finalOrderedWaypoints,
        profile: travelProfile,
        departureAnchor: _ref.read(effectiveTripStartTimeProvider),
        originStay: startStopStay,
        legModeOverrides: legOverrides,
        maxWalkMeters: prefMaxWalk.toDouble(),
        returnTo: returnAccommodation,
        finalStopId: finalId,
        endAtAccommodation: returnToAcc,
        // Stops held in place: the rest are arranged around them.
        holds:
            holdsOf(shownPlan, onDay: finalOrderedWaypoints.map((l) => l.id)),
      ).timeout(
        const Duration(seconds: 45),
        onTimeout: () {
          debugPrint('Route optimization API call timed out');
          return {
            'routePoints': <LatLng>[],
            'waypointOrder': <int>[],
            'legDetails': <Map<String, dynamic>>[],
            'legPolylines': <List<LatLng>>[],
          };
        },
      );

      _advanceOptimize(OptimizeStep.route);
      final routePoints = routeResult['routePoints'] as List<LatLng>;
      final legDetails =
          routeResult['legDetails'] as List<Map<String, dynamic>>;
      final legPolylines = routeResult['legPolylines'] as List<List<LatLng>>;

      // Adopt the router's FINAL visit order: when Google's travel-time TSP
      // ordered the stops (roads, rivers, one-ways — not straight lines),
      // the legs follow THAT order, so numbering and travel-time
      // attribution must too. Falls back to the client heuristic's order
      // when the router returned nothing better.
      final routedOrder = routeResult['orderedStops'];
      final List<LocationModel> orderedWaypoints =
          (routedOrder is List<LocationModel> && routedOrder.isNotEmpty)
              ? List.from(routedOrder)
              : List.from(finalOrderedWaypoints);

      List<LocationModel> finalOptimizedLocationsForDate =
          List.from(orderedWaypoints);

      if (startLocationId != null && startLocationId != 'current_location') {
        final startLocation =
            locationsForDate.firstWhere((loc) => loc.id == startLocationId);
        finalOptimizedLocationsForDate.insert(0, startLocation);
      }

      final Map<String, LocationModel> locationsById = {
        for (var loc in allLocations) loc.id: loc
      };

      for (int i = 0; i < legDetails.length; i++) {
        final leg = legDetails[i];
        if (i >= orderedWaypoints.length) continue;
        final destinationForThisLeg = orderedWaypoints[i];
        locationsById[destinationForThisLeg.id] =
            destinationForThisLeg.copyWith(
          travelTimeFromPrevious: leg['duration'] as Duration?,
          distanceFromPrevious: (leg['distance'] as num?)?.toDouble(),
        );
      }

      // Multi-day aware partitioning: a stop is "for this date" if its
      // active range covers selectedDate (single-day rows match only their
      // own day; range rows match every day in `[start..end]`).
      final otherDateLocations = state.pinnedLocations
          .where((loc) => !loc.isActiveOnDate(selectedDate))
          .toList();

      final updatedLocationsForDate = finalOptimizedLocationsForDate
          .map((loc) => locationsById[loc.id] ?? loc)
          .toList();

      final skippedLocationsForDate = allLocations
          .where((loc) => loc.isSkipped && loc.isActiveOnDate(selectedDate))
          .toList();

      final doneLocationsForDate = allLocations
          .where((loc) => loc.isDone && loc.isActiveOnDate(selectedDate))
          .toList();

      final updatedPinnedLocations = [
        ...otherDateLocations,
        ...updatedLocationsForDate,
        ...skippedLocationsForDate,
        ...doneLocationsForDate,
      ];

      final totalTravelTime =
          _calculateTotalTime(finalOptimizedLocationsForDate, legDetails);
      final totalDistance = legDetails.fold(0.0,
          (sum, leg) => sum + ((leg['distance'] as num?)?.toDouble() ?? 0.0));

      // Set against the traveller's own order. Pure travel on both sides
      // (the stays are the same stops either way). The saving is clamped
      // at zero: the optimizer can lose to a good hand-made order, and the
      // card says so instead of claiming a negative saving.
      final optimizedTravel = legDetails.fold<Duration>(
          Duration.zero, (sum, leg) => sum + (leg['duration'] as Duration));
      final drawnIds = finalOptimizedLocationsForDate.map((l) => l.id).toList();
      final sameOrder =
          listEquals(drawnIds, yourOrder.where(drawnIds.contains).toList());
      // Stops held in place: the order the day had is set against the new
      // route only when it keeps them too (a set time always counts as
      // broken: that order was never fitted to it).
      final dayHolds =
          holdsOf(shownPlan, onDay: finalOrderedWaypoints.map((l) => l.id));
      final yoursKeepsHolds =
          heldOrderKept(yourOrder.where(drawnIds.contains).toList(), dayHolds);
      final yourLegs = sameOrder || !yoursKeepsHolds
          ? const <Map<String, dynamic>>[]
          : await yourLegsFuture;
      _advanceOptimize(OptimizeStep.compare);
      final yourSummary =
          yourLegs.isEmpty ? null : DayRouteSummary.fromLegs('', yourLegs);
      var timeSaved = Duration.zero;
      if (yourSummary != null && legDetails.isNotEmpty) {
        // Whole minutes, as both travel times are shown.
        final minutes =
            yourSummary.travel.inMinutes - optimizedTravel.inMinutes;
        if (minutes > 0) timeSaved = Duration(minutes: minutes);
      }

      state = state.copyWith(
        pinnedLocations: updatedPinnedLocations,
        isRoutePreview: false,
        optimizedLocationsForSelectedDate: finalOptimizedLocationsForDate,
        optimizedRoute: routePoints,
        legPolylines: legPolylines,
        legDetails: legDetails,
        totalTravelTime: totalTravelTime,
        totalDistance: totalDistance,
        timeSaved: timeSaved,
        originalOrderForSelectedDate: originalOrder,
      );

      _ref.read(zoomToFitRouteTrigger.notifier).update((state) => state + 1);

      // The result becomes the day's saved order (flow plan, step 2).
      if (state.optimizedRoute.isNotEmpty && savedTripId != null) {
        if (await _hasWriteAccess()) {
          final optimizedDistance = legDetails.fold<double>(0.0,
              (sum, leg) => sum + ((leg['distance'] as num?)?.toDouble() ?? 0));
          unawaited(_saveOptimizedOrder(
            day: selectedDate,
            tripId: savedTripId,
            drawn: state.optimizedLocationsForSelectedDate,
            startRef: effectiveStartLocationId,
            endRef: finalId ?? '',
            profile: travelProfile,
            maxWalk: prefMaxWalk,
            legModes: {
              for (final leg in legDetails)
                if (legOverrides['${leg['fromId']}>${leg['toId']}'] != null)
                  '${leg['fromId']}>${leg['toId']}':
                      legOverrides['${leg['fromId']}>${leg['toId']}']!,
            },
            legs: legDetails,
          ).then((saved) {
            if (saved == null || screen == null || !mounted) return;
            // The moment it worked (haptics sheet: success).
            AppHaptics.success();
            _ref.read(optimizeResultProvider.notifier).state = OptimizeResult(
              tripId: savedTripId,
              day: selectedDate,
              screen: screen,
              savedOrder: saved.plan.stopOrder,
              routeKey: saved.routeKey,
              yourOrder: yourOrder,
              travel: optimizedTravel,
              distanceMeters: optimizedDistance.round(),
              yourTravel: yourSummary?.travel,
              yourDistanceMeters: yourSummary?.distanceMeters,
              sameOrder: sameOrder,
              aroundHolds: dayHolds.isNotEmpty,
              holdsKey: holdsKeyOf(saved.plan),
            );
          }));
        } else {
          // View-only: this route stays on this phone; the shared order is
          // not drawn over it until something changes.
          final plan = _ref.read(selectedDayPlanProvider);
          if (plan != null) {
            _savedRouteInputKey =
                _savedRouteKey(plan, _remainingInOrder(selectedDate, plan));
            _drawnRouteFor = '${plan.tripId}|${plan.key}';
          }
        }
      }

      // Funnel analytics: the activation "aha" — only when a real route was
      // produced (skip the timeout/empty-result path that still writes state).
      final optimizeSucceeded = state.optimizedRoute.isNotEmpty;
      if (optimizeSucceeded) {
        AnalyticsService.instance.routeOptimized(
          state.optimizedLocationsForSelectedDate.length,
          minutesSaved: timeSaved.inMinutes,
        );
        // They have just seen what Optimize does: the moment to show what
        // Pro adds (once per person; MainScreen decides).
        if (!_ref.read(isProProvider)) {
          _ref.read(optimizeUpsellTriggerProvider.notifier).state++;
        }
        // Whatever follows a route (privacy question, paywall) goes one at
        // a time from here (MainScreen).
        _ref.read(routeMadeTriggerProvider.notifier).state++;
        // Social currency: accrue the lifetime time-saved ledger. Keyed per
        // trip-day with a max policy, so re-optimizing never double-counts.
        if (timeSaved > Duration.zero) {
          final ledgerTripId =
              _ref.read(realtimeActiveTripProvider).valueOrNull?.id ?? 'local';
          final dayIso = selectedDate.toIso8601String().split('T').first;
          unawaited(TimeSavedLedgerService.instance
              .credit(dayKey: '$ledgerTripId|$dayIso', saved: timeSaved)
              .then(
                  (_) => _ref.read(timeSavedVersionProvider.notifier).state++));
        }
      }

      // Delight moment: a successful optimization. Record the signal, then
      // (if all engagement/cooldown gates pass) signal the UI to run the
      // sentiment-gated review flow. The OS prompt is only ever reached after
      // the user confirms they're happy.
      unawaited(() async {
        if (optimizeSucceeded) {
          // Checklist step 4. If this completes the list, the notifier
          // celebrates that itself.
          await _ref
              .read(checklistProvider.notifier)
              .mark(ChecklistStep.optimizeRoute);
        }
        await ReviewPromptService.instance.recordSuccessfulOptimize();
        unawaited(TravellerMilestones.routeMade());
        // No review prompt here: flow plan, "the review prompt after a
        // finished day" (_maybePromptForReviewAfterDayCompletion). After a
        // route comes one thing at a time (MainScreen._runAfterRoute).
        // Trip ready (or one day from it): the map checks at the route's
        // free slot, with the day's new order saved by then.
        if (optimizeSucceeded) _signalTripReadyCheck();
      }());
    } catch (e) {
      log('Error generating route: $e');
    } finally {
      _ref.read(isGeneratingRouteProvider.notifier).state = false;
      _ref.read(optimizeProgressProvider.notifier).state = null;
    }
  }

  /// Ticks off [step] on the wait panel (board UX-7b), with what it found.
  void _advanceOptimize(OptimizeStep step, {int? stops, String? startLabel}) {
    final now = _ref.read(optimizeProgressProvider);
    if (now == null) return;
    _ref.read(optimizeProgressProvider.notifier).state = now.copyWith(
        done: step.index + 1, stops: stops, startLabel: startLabel);
  }

  /// Trip-ready check (flow plan step 8; guests too, through their local
  /// active trip): after an Optimize on the map trip, asks the map to see
  /// whether the trip is now ready or one day from it. The map decides at
  /// the route's free slot, by the tracker's own test (tripReadyMomentOf),
  /// so the sheet and its tracker always agree.
  void _signalTripReadyCheck() {
    if (_ref.read(realtimeActiveTripProvider).valueOrNull == null) return;
    _ref.read(tripReadyCheckTrigger.notifier).update((s) => s + 1);
  }

  /// The headline duration of the route on the map. ONE definition for every
  /// writer of [TripState.totalTravelTime], because the summary derives
  /// "ETA = now + total" from it:
  ///   - a planned day: every leg's travel time plus the stay at each stop
  ///     except the last ([locations] = the day's stops in route order);
  ///   - a point-to-point preview ([isPreview]): travel only, matching what
  ///     [_previewLeg] sets, since it answers "how long to get there".
  Duration _calculateTotalTime(
      List<LocationModel> locations, List<Map<String, dynamic>> legDetails,
      {bool isPreview = false}) {
    Duration totalTime = Duration.zero;

    // Sum travel time from all legs
    for (final detail in legDetails) {
      totalTime += detail['duration'] as Duration;
    }
    if (isPreview) return totalTime;

    // Sum stay duration for all but the last location
    for (int i = 0; i < locations.length - 1; i++) {
      totalTime += locations[i].stayDuration;
    }
    return totalTime;
  }

  Future<void> saveCurrentTrip(String name) async {
    if (state.pinnedLocations.isEmpty) return;

    final trip = TripModel(
      id: const Uuid().v4(),
      name: name,
      locations: state.pinnedLocations,
      optimizedRoute: state.optimizedRoute,
      totalDuration: state.totalTravelTime,
      totalDistance: state.totalDistance,
      createdAt: DateTime.now(),
    );

    await StorageService.saveTrip(trip);
  }

  void clearOptimizedRoute() {
    // Clears only the route-specific data, preserving the locations list.
    // This is used when switching dates to prevent showing an old route.
    _drawnRouteFor = null;
    _savedRouteInputKey = null;
    state = state.copyWith(
      optimizedRoute: [],
      optimizedLocationsForSelectedDate: [],
      isRoutePreview: false, // Clear optimized list
      legPolylines: [],
      legDetails: [],
      totalTravelTime: Duration.zero,
      totalDistance: 0.0,
    );
  }

  /// Per-leg mode override (multi-modal Phase 4): re-routes ONE leg of the
  /// current optimized route in [mode], patches the route state in place,
  /// and persists the choice per (trip, fromId, toId) so every future
  /// optimize of this trip keeps it. Returns false — state untouched — when
  /// no route exists in that mode for this leg.
  Future<bool> overrideLegMode(int legIndex, String mode) async {
    final legs = List<Map<String, dynamic>>.from(state.legDetails);
    final polys = List<List<LatLng>>.from(state.legPolylines);
    if (legIndex < 0 ||
        legIndex >= legs.length ||
        legs.length != polys.length ||
        polys[legIndex].isEmpty) {
      return false;
    }
    final old = legs[legIndex];

    LatLng coordFor(String? id, LatLng fallback) {
      if (id == null) return fallback;
      if (id == 'current_location') return state.currentLocation ?? fallback;
      final match = state.pinnedLocations.where((l) => l.id == id);
      return match.isNotEmpty ? match.first.coordinates : fallback;
    }

    final from = coordFor(old['fromId'] as String?, polys[legIndex].first);
    final to = coordFor(old['toId'] as String?, polys[legIndex].last);

    String? placeIdFor(String? id) {
      if (id == null || id == 'current_location') return null;
      final match = state.pinnedLocations.where((l) => l.id == id);
      return match.isNotEmpty ? routingPlaceId(match.first) : null;
    }

    // Transit schedules need a departure: when the list's times leave the
    // stop this leg starts from. Without them (no times shown), the trip
    // start plus everything before this leg, travel and a flat hour a stop.
    final fromId = old['fromId'] as String?;
    var departure = _ref
        .read(tripSimulationProvider)
        ?.stops
        .where((t) => t.locationId == fromId)
        .firstOrNull
        ?.departure;
    if (departure == null) {
      var clock = _ref.read(effectiveTripStartTimeProvider);
      for (var i = 0; i < legIndex; i++) {
        clock = clock
            .add((legs[i]['duration'] as Duration?) ?? Duration.zero)
            .add(const Duration(minutes: 60));
      }
      departure = clock;
    }

    final leg = await MultiModalRouter.routeSingleLeg(
      from: from,
      to: to,
      mode: mode,
      departureTime: departure,
      fromPlaceId: placeIdFor(old['fromId'] as String?),
      toPlaceId: placeIdFor(old['toId'] as String?),
    );
    if (leg == null) return false;

    return applyLegRoute(legIndex, leg);
  }

  /// Applies a specific routed [leg] to position [legIndex] — the shared
  /// patch behind BOTH the mode switcher and the route-options picker.
  /// Persists the leg's MODE (re-optimizes keep it); the specific
  /// alternative route is deliberately not persisted — Google re-ranks
  /// options with fresh schedules on every optimize, and pinning a stale
  /// route identity would silently rot.
  Future<bool> applyLegRoute(int legIndex, LegRoute leg) async {
    final legs = List<Map<String, dynamic>>.from(state.legDetails);
    final polys = List<List<LatLng>>.from(state.legPolylines);
    if (legIndex < 0 ||
        legIndex >= legs.length ||
        legs.length != polys.length ||
        leg.points.isEmpty) {
      return false;
    }
    final old = legs[legIndex];

    legs[legIndex] = {
      'duration': leg.duration,
      'distance': leg.distance,
      'mode': leg.mode,
      'fromId': old['fromId'],
      'toId': old['toId'],
      if (leg.transit != null) 'transit': leg.transit,
      if (leg.steps != null) 'transitSteps': leg.steps,
      if (leg.departureTime != null) 'departureTime': leg.departureTime,
      if (leg.arrivalTime != null) 'arrivalTime': leg.arrivalTime,
      if (leg.fare != null) 'fare': leg.fare!.toJson(),
    };
    polys[legIndex] = leg.points;

    // The destination stop's travel-from-previous facts feed the list cards
    // and the timing sim — keep them in sync with the new leg.
    final toId = old['toId'] as String?;
    List<LocationModel> patch(List<LocationModel> list) => [
          for (final l in list)
            l.id == toId
                ? l.copyWith(
                    travelTimeFromPrevious: leg.duration,
                    distanceFromPrevious: leg.distance,
                  )
                : l
        ];

    final routeStops = patch(state.optimizedLocationsForSelectedDate);

    state = state.copyWith(
      legDetails: legs,
      legPolylines: polys,
      optimizedRoute: polys.expand((p) => p).toList(growable: false),
      // Same definition as the optimize that produced this route, so swapping
      // one leg moves the total by that leg's difference only. Summing the
      // legs alone here dropped every stay: the day's total and the ETA
      // derived from it collapsed (10h 10m became 2h 18m on a 17-stop day).
      totalTravelTime: _calculateTotalTime(routeStops, legs,
          isPreview: state.isRoutePreview),
      totalDistance: legs.fold<double>(
          0, (sum, l) => sum + (((l['distance'] as num?) ?? 0).toDouble())),
      pinnedLocations: patch(state.pinnedLocations),
      optimizedLocationsForSelectedDate: routeStops,
    );

    // The day's saved plan carries the choice to every member's phone.
    unawaited(_saveLegMode(old['fromId'] as String?, toId, leg.mode));

    // Persist so the ladder honors this leg's mode on every re-optimize.
    final tripId = state.pinnedLocations.isNotEmpty
        ? (state.pinnedLocations.first.tripId ?? 'no_trip')
        : 'no_trip';
    final fromId = old['fromId'] as String?;
    if (fromId != null && toId != null) {
      await LegModePrefs.setLegMode(tripId, fromId, toId, leg.mode);
    }
    return true;
  }

  /// Renders a single-leg route between two specific locations on the map by
  /// reusing the existing `optimizedRoute` / `legPolylines` slots that the
  /// map overlay reads from. This is the "From → To" preview triggered from
  /// the location detail sheet — it overrides any prior multi-stop optimized
  /// route, which is intentional: the user is asking to see this specific
  /// pair, and the existing Clear Route controls can wipe it just like an
  /// optimization result.
  Future<void> previewRouteBetween(LocationModel from, LocationModel to) =>
      _previewLeg(from: from, to: to, originIsDevice: false);

  /// In-app "take me there": one leg from the device's CURRENT position to
  /// [to], drawn with the same engine as [previewRouteBetween]. The origin
  /// is a synthetic stop with id 'current_location' — the id every consumer
  /// already understands from the optimizer's GPS start anchor (coordFor,
  /// the list's rail origin, the leg sheet). It is deliberately NOT put in
  /// the optimized list: the marker pipeline keys bitmaps by id, and a stop
  /// called 'current_location' would overwrite the blue dot's icon.
  /// Returns false (nothing drawn) when there is no GPS fix yet.
  Future<bool> previewRouteFromCurrentLocation(LocationModel to) async {
    final here = state.currentLocation;
    if (here == null) return false;
    final origin = LocationModel(
      id: 'current_location',
      name: 'Current location',
      address: '',
      coordinates: here,
      addedAt: DateTime.fromMillisecondsSinceEpoch(0),
      scheduledDate: to.scheduledDate,
    );
    await _previewLeg(from: origin, to: to, originIsDevice: true);
    return true;
  }

  Future<void> _previewLeg({
    required LocationModel from,
    required LocationModel to,
    required bool originIsDevice,
  }) async {
    if (from.id == to.id) return;
    _ref.read(isGeneratingRouteProvider.notifier).state = true;
    try {
      // Same brain as the optimizer: honor a stored per-leg override for
      // this exact pair, then run the AUTO ladder with the user's max-walk
      // preference — the preview used to hardcode the car.
      final previewTripId = from.tripId ?? to.tripId ?? 'no_trip';
      final previewOverrides =
          await LegModePrefs.overridesForTrip(previewTripId);
      final prefMaxWalk = await LegModePrefs.maxWalkMeters();
      final leg = await MultiModalRouter.routeLegSmart(
        from: from.coordinates,
        to: to.coordinates,
        fromPlaceId: originIsDevice ? null : routingPlaceId(from),
        toPlaceId: routingPlaceId(to),
        overrideMode:
            previewOverrides[LegModePrefs.legOverrideKey(from.id, to.id)],
        maxWalkMeters: prefMaxWalk.toDouble(),
        departureTime: DateTime.now().add(const Duration(minutes: 10)),
      ).timeout(const Duration(seconds: 25), onTimeout: () => null);

      if (leg == null || leg.points.isEmpty) {
        // API failure / timeout — leave existing state alone so we don't
        // wipe a previously-rendered route on a transient error.
        return;
      }

      final routePoints = leg.points;
      final legDetails = <Map<String, dynamic>>[
        {
          'duration': leg.duration,
          'distance': leg.distance,
          'mode': leg.mode,
          'fromId': from.id,
          'toId': to.id,
          if (leg.transit != null) 'transit': leg.transit,
          if (leg.steps != null) 'transitSteps': leg.steps,
          if (leg.departureTime != null) 'departureTime': leg.departureTime,
          if (leg.arrivalTime != null) 'arrivalTime': leg.arrivalTime,
          if (leg.fare != null) 'fare': leg.fare!.toJson(),
        }
      ];
      final legPolylines = <List<LatLng>>[leg.points];

      final totalTravelTime = legDetails.fold<Duration>(
        Duration.zero,
        (sum, leg) => sum + ((leg['duration'] as Duration?) ?? Duration.zero),
      );
      final totalDistance = legDetails.fold<double>(
        0.0,
        (sum, leg) => sum + ((leg['distance'] as num?)?.toDouble() ?? 0.0),
      );

      // Annotate the destination with this leg's travel info so the
      // existing "Travel from Previous Stop" UI can read it without a
      // separate code path.
      final pinned = state.pinnedLocations;
      final updatedPinned = [
        for (final loc in pinned)
          if (loc.id == to.id)
            loc.copyWith(
              travelTimeFromPrevious: legDetails.isNotEmpty
                  ? legDetails.first['duration'] as Duration?
                  : null,
              distanceFromPrevious: legDetails.isNotEmpty
                  ? (legDetails.first['distance'] as num?)?.toDouble()
                  : null,
            )
          else
            loc,
      ];

      final updatedFrom =
          updatedPinned.firstWhere((l) => l.id == from.id, orElse: () => from);
      final updatedTo =
          updatedPinned.firstWhere((l) => l.id == to.id, orElse: () => to);

      state = state.copyWith(
        pinnedLocations: updatedPinned,
        isRoutePreview: true,
        // Device origin: only the destination is a stop (it numbers as 1);
        // the leg's fromId + startLocationId carry 'current_location'.
        optimizedLocationsForSelectedDate:
            originIsDevice ? [updatedTo] : [updatedFrom, updatedTo],
        optimizedRoute: routePoints,
        legPolylines: legPolylines,
        legDetails: legDetails,
        totalTravelTime: totalTravelTime,
        totalDistance: totalDistance,
        startLocationId: from.id,
      );

      _ref.read(zoomToFitRouteTrigger.notifier).update((s) => s + 1);
    } catch (e) {
      debugPrint('previewRouteBetween failed: $e');
    } finally {
      _ref.read(isGeneratingRouteProvider.notifier).state = false;
    }
  }

  void clearTrip() {
    // Reset trip data and clear all locations from local storage
    state = state.copyWith(
      pinnedLocations: [],
      optimizedLocationsForSelectedDate: [],
      isRoutePreview: false, // Clear optimized list
      optimizedRoute: [],
      legPolylines: [],
      legDetails: [],
      totalTravelTime: Duration.zero,
      totalDistance: 0.0,
    );
    // Remove all locations from local device storage
    StorageService.savePinnedLocations([]);
  }

  void selectLeg(int? legIndex) {
    // If the same leg is tapped again, deselect it. Otherwise, select the new one.
    state = state.copyWith(
        selectedLegIndex: state.selectedLegIndex == legIndex ? null : legIndex);
  }
}

final tripProvider = StateNotifierProvider<TripNotifier, TripState>((ref) {
  return TripNotifier(ref);
});

// A simple provider to track the loading state of route generation
final isGeneratingRouteProvider = StateProvider<bool>((ref) => false);

/// The last Optimize, for the card that follows it (flow plan, step 3).
/// Cleared when the traveller picks a route or closes the card.
final optimizeResultProvider = StateProvider<OptimizeResult?>((ref) => null);

/// Bumped after every successful Optimize, for the prompts that follow a
/// route (MainScreen runs them one at a time, after the result card).
final routeMadeTriggerProvider = StateProvider<int>((ref) => 0);

/// Bumped by MainScreen when the prompts after a route asked nothing (no
/// privacy question, no paywall): the route's one free slot for a reward,
/// the plan card (flow plan 4.3: one thing at a time after a route).
final afterRouteSlotProvider = StateProvider<int>((ref) => 0);

/// Set (to the offending stop count) when an optimize attempt was refused
/// because the day exceeds [MultiModalRouter.maxRoutableStopsPerDay].
/// The trip sheet listens, shows the over-cap dialog, and resets to null.

enum ApplyDistributionStatus { applied, stale, denied }

/// Outcome of [TripNotifier.applyDistribution]. [racedToBucket] counts rows
/// that were headed for a day but lost a same-day duplicate race and were
/// parked in the Unscheduled bucket instead.
class ApplyDistributionResult {
  final ApplyDistributionStatus status;
  final int moved;
  final int toBucket;
  final int racedToBucket;

  /// The days a place left or joined, oldest first.
  final List<DateTime> changedDays;
  const ApplyDistributionResult(this.status,
      {this.moved = 0,
      this.toBucket = 0,
      this.racedToBucket = 0,
      this.changedDays = const []});
}

/// How [TripNotifier.optimizeSortedDays] went: days given a new route, and
/// days the router could not reach (they keep the order they had).
class SortedDaysResult {
  final int optimized;
  final int failed;
  const SortedDaysResult({this.optimized = 0, this.failed = 0});
}

/// How many of the active trip's places sit in the Unscheduled bucket
/// (no date). Drives the map sheet's "Unscheduled (N)" pill.
final unscheduledCountProvider = Provider<int>((ref) => ref.watch(
    tripProvider.select((s) =>
        s.pinnedLocations.where((l) => l.scheduledDate == null).length)));

/// The active trip's places on no day (the trip page's TO SORT, the All
/// days map's hollow rings and its "3 PLACES TO SORT" sheet).
final unscheduledPlacesProvider = Provider<List<LocationModel>>((ref) => [
      for (final l in ref.watch(tripProvider.select((s) => s.pinnedLocations)))
        if (l.scheduledDate == null) l
    ]);

// A provider to signal the UI to zoom to fit the optimized route
final zoomToFitRouteTrigger = StateProvider<int>((ref) => 0);

/// Signals the UI (map screen) to run the gated review-prompt sentiment flow.
/// Bumped only after a delight moment when [ReviewPromptService.isEligibleForPrompt]
/// has already passed, so the listener can show the dialog immediately.
final reviewPromptTriggerProvider = StateProvider<int>((ref) => 0);

/// Bumped after every Optimize on the map trip. map_screen listens and, at
/// the route's free slot, shows the trip-ready sheet (every day in order)
/// or "Almost ready" (one day left), each once per trip.
final tripReadyCheckTrigger = StateProvider<int>((ref) => 0);

/// Bumped by "share this route" affordances that live OUTSIDE map_screen
/// (the bottom-sheet summary button) — map_screen listens, captures a live
/// map snapshot, and builds the realistic share image. Kept here so any
/// widget can request a share without holding the map controller.
final shareRouteMapTrigger = StateProvider<int>((ref) => 0);

/// A route card asked for from the trip page's Export (build step 7): the
/// day whose card to make. The map opens on that day, waits for its route
/// to be drawn, opens the share card and clears this.
final routeCardRequestProvider = StateProvider<DateTime?>((ref) => null);

/// A provider that exposes details of the currently selected route leg.
/// The UI can watch this to show/hide the "Open in Maps" button.
final selectedLegDetailsProvider = Provider<Map<String, dynamic>?>((ref) {
  // Narrow watches (moving-pin hygiene): the full tripProvider would
  // rebuild this on every GPS tick via currentLocation.
  final selectedIndex =
      ref.watch(tripProvider.select((s) => s.selectedLegIndex));
  final legDetails = ref.watch(tripProvider.select((s) => s.legDetails));
  final legPolylines = ref.watch(tripProvider.select((s) => s.legPolylines));

  if (selectedIndex == null || selectedIndex >= legDetails.length) {
    return null;
  }

  final legDetail = legDetails[selectedIndex];
  final legPolyline = legPolylines[selectedIndex];

  // Calculate the midpoint of the polyline to position the button
  final midPoint = legPolyline[legPolyline.length ~/ 2];

  return {
    'start': legDetail['start_location'],
    'end': legDetail['end_location'],
    'midPoint': midPoint,
  };
});

// OPTIMIZATION: Cached provider to filter locations based on the selected date
// Uses keepAlive to prevent unnecessary recomputations during animations
/// Once the active trip has ended, the places never ticked off leave their
/// days: they are a decision to make — delete, or move to another trip —
/// not a stop on the last day. The lists show them in their own "Not
/// visited" section and the map only when asked (see
/// unvisited_places_provider.dart). Empty while the trip runs.
final endedTripUnvisitedProvider = Provider<List<LocationModel>>((ref) {
  final trip = ref.watch(realtimeActiveTripProvider).valueOrNull;
  final rows = ref.watch(tripProvider.select((s) => s.pinnedLocations));
  if (!tripNeedsUnvisitedReview(trip, rows)) return const [];
  return unvisitedPlaces(rows);
});

/// Ids of [endedTripUnvisitedProvider], for the filters.
final endedTripUnvisitedIdsProvider = Provider<Set<String>>(
    (ref) => {for (final p in ref.watch(endedTripUnvisitedProvider)) p.id});

List<LocationModel> _withoutIds(List<LocationModel> list, Set<String> ids) =>
    ids.isEmpty ? list : list.where((l) => !ids.contains(l.id)).toList();

final locationsForSelectedDateProvider = Provider<List<LocationModel>>((ref) {
  // PERFORMANCE: Watch only the specific fields we need, not the entire state
  final optimizedLocations = ref
      .watch(tripProvider.select((s) => s.optimizedLocationsForSelectedDate));
  final pinnedLocations =
      ref.watch(tripProvider.select((s) => s.pinnedLocations));
  final selectedDate = ref.watch(selectedDateProvider);

  // OPTIMIZATION: Early return if no locations at all
  if (pinnedLocations.isEmpty) return const [];

  // An ended trip's unvisited places are not on any day any more.
  final leftovers = ref.watch(endedTripUnvisitedIdsProvider);

  // OPTIMIZATION: Cache date components to avoid repeated DateTime object creation
  final selectedYear = selectedDate.year;
  final selectedMonth = selectedDate.month;
  final selectedDay = selectedDate.day;

  // If an optimized route exists for the selected date, use it.
  // This check is crucial because optimizedLocationsForSelectedDate might hold data from a previous selectedDate.
  // We will now return the optimized list PLUS any skipped locations for that date.
  if (optimizedLocations.isNotEmpty) {
    final firstOptimizedLocDate = optimizedLocations.first.scheduledDate;
    bool dateMatches = false;
    if (firstOptimizedLocDate != null) {
      // Active on the day, not just starting on it: a route that starts at
      // a hotel booked for the whole stay begins with a stop dated Day 1.
      dateMatches = optimizedLocations.first.isActiveOnDate(selectedDate);
    } else {
      // If first optimized location has null scheduledDate, check using addedAt
      final firstOptimizedLoc = optimizedLocations.first;
      final addedAt = firstOptimizedLoc.addedAt;
      dateMatches = selectedYear == addedAt.year &&
          selectedMonth == addedAt.month &&
          selectedDay == addedAt.day;
    }

    if (dateMatches) {
      // OPTIMIZATION: Use a Set for O(1) lookup instead of searching the list multiple times
      final optimizedIds = {for (var loc in optimizedLocations) loc.id};

      // Skipped/done locations active on this date, minus anything already
      // present in the optimized list. Multi-day stays match via the range
      // check, so a "done" hotel still shows on every day it covers.
      final isPreview = ref.watch(tripProvider.select((s) => s.isRoutePreview));
      final skippedForDate = pinnedLocations.where((loc) {
        if (optimizedIds.contains(loc.id)) return false;
        // Point-to-point preview: EVERY other location of the day stays on
        // the map around the previewed pair — only a real optimized route
        // narrows the extras down to skipped/done.
        if (!isPreview && !loc.isSkipped && !loc.isDone) return false;
        return loc.isActiveOnDate(selectedDate);
      }).toList();
      // Return the optimized locations first, followed by the skipped ones.
      return _withoutIds([...optimizedLocations, ...skippedForDate], leftovers);
    }
  }

  // Fallback: every location active on this date (single-day rows match
  // only their day; range rows match every day in their `[start..end]`),
  // in the day's saved order, or the order they were added.
  return _withoutIds(
      orderByPlan(
        pinnedLocations
            .where((loc) => loc.isActiveOnDate(selectedDate))
            .toList(),
        id: (l) => l.id,
        addedAt: (l) => l.addedAt,
        plan: ref.watch(selectedDayPlanProvider),
      ),
      leftovers);
});

/// Every date covered by any location's active range. Multi-day stays
/// contribute every day in their `[scheduledDate..scheduledEndDate]` so the
/// date picker's "has locations" dots show up on every covered day.
final datesWithLocationsProvider = Provider<Set<DateTime>>((ref) {
  final allLocations = ref.watch(tripProvider.select((s) => s.pinnedLocations));
  // An ended trip's unvisited places are off their days.
  final leftovers = ref.watch(endedTripUnvisitedIdsProvider);
  final Set<DateTime> dates = {};
  for (final loc in allLocations) {
    if (loc.scheduledDate == null) continue;
    if (leftovers.contains(loc.id)) continue;
    final start = DateTime(loc.scheduledDate!.year, loc.scheduledDate!.month,
        loc.scheduledDate!.day);
    final endRaw = loc.scheduledEndDate ?? loc.scheduledDate!;
    final end = DateTime(endRaw.year, endRaw.month, endRaw.day);
    // Step by calendar day (not Duration(days:1)) so keys stay on local
    // midnight across DST transitions and match the pickers' day values.
    for (var d = start;
        !d.isAfter(end);
        d = DateTime(d.year, d.month, d.day + 1)) {
      dates.add(d);
    }
  }
  return dates;
});

/// The id of the highlighted stop — index → id resolved once here, so a
/// card compares one string instead of searching the pins list on every
/// trip-state change.
final highlightedLocationIdProvider = Provider<String?>((ref) {
  final index = ref.watch(highlightedLocationIndexProvider);
  if (index == null || index < 0) return null;
  final pins = ref.watch(tripProvider.select((s) => s.pinnedLocations));
  return index < pins.length ? pins[index].id : null;
});
