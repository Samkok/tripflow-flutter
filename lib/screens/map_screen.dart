import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:intl/intl.dart';
import '../widgets/stamp_sheet.dart';
import '../widgets/add_place_sheet.dart';
import '../widgets/map_poi_sheet.dart';
import '../services/map_poi_taps.dart';
import 'package:voyza/core/haptics.dart';
import 'package:voyza/core/lines.dart';
import 'package:voyza/widgets/trip_page_parts.dart';
import 'package:voyza/models/optimize_result.dart';
import 'package:voyza/widgets/place_selection_actions.dart';
import 'package:voyza/utils/zone_utils.dart';
import 'package:voyza/widgets/area_card_sheet.dart';
import 'package:voyza/widgets/clear_route_button.dart';
import 'package:voyza/widgets/route_leg_sheet.dart';
import 'package:voyza/widgets/day_legend.dart';
import 'package:voyza/providers/onboarding_checklist_provider.dart';
import 'package:voyza/widgets/review_sentiment_dialog.dart';
import 'package:voyza/widgets/location_detail_sheet.dart';
import '../models/location_model.dart';
import '../models/trip.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/route_share_card_service.dart';
import '../services/trip_day_service.dart';
import '../providers/trip_day_labeler_provider.dart';
import '../utils/trip_dates.dart';
import '../services/time_saved_ledger_service.dart';
import '../utils/geo_utils.dart';
import '../utils/marker_utils.dart';
import '../providers/location_provider.dart';
import '../providers/optimized_map_overlay_provider.dart';
import '../providers/pin_clock_provider.dart';
import '../providers/trip_provider.dart';
import '../providers/theme_provider.dart';
import '../providers/all_days_route_provider.dart';
import '../providers/map_ui_state_provider.dart';
import '../providers/unvisited_places_provider.dart';
import '../widgets/unvisited_preview_banner.dart';
import '../providers/building_outline_provider.dart';
import '../providers/trip_collaborator_provider.dart';
import '../providers/user_trip_provider.dart';
import '../providers/trip_listener_provider.dart';
import '../providers/local_active_trip_provider.dart';
import '../providers/day_plan_provider.dart';
import '../models/day_plan.dart';
import '../widgets/map_settings_sheet.dart';
import '../utils/open_trip_on_map.dart';
import '../widgets/switch_trip_sheet.dart';
import '../providers/onboarding_provider.dart';
import '../providers/auth_provider.dart';
import '../services/location_service.dart';
import '../providers/arrival_radius_provider.dart';
import '../providers/zoom_fit_settings_provider.dart';
import '../utils/countries.dart';
import '../widgets/app_toast.dart';
import '../widgets/lines_kit.dart';
import '../models/saved_location.dart';
import '../utils/trip_progress.dart';
import '../widgets/trip_ready_sheet.dart';
import '../services/celebrations_prefs.dart';
import 'plan_together_screen.dart';
import 'trip_details_screen.dart';
import '../widgets/getting_started_card.dart';
import '../services/analytics_service.dart';
import '../services/first_run_coordinator.dart';
import '../widgets/map_widget.dart';
import '../widgets/plan_sheet.dart';
import '../widgets/trip_bottom_sheet.dart';

class MapScreen extends ConsumerStatefulWidget {
  const MapScreen({super.key});

  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends ConsumerState<MapScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  GoogleMapController? _mapController;

  /// Taps on Google's own places (shops, temples), reported by our copy of
  /// the map plugin (third_party/README.md). Re-attached to each new map.
  late final MapPoiTaps _poiTaps = MapPoiTaps(_onPoiTap);
  bool _preparingShare = false;

  /// A route card asked for from the trip page's Export (build step 7):
  /// the day it is for, when it was asked, and the check that waits for
  /// that day's route to be on the map.
  DateTime? _routeCardDay;
  DateTime? _routeCardAskedAt;
  Timer? _routeCardTimer;
  DraggableScrollableController? _sheetController;

  /// The plan card is ready and waits for a route's free slot.
  bool _planCardWaiting = false;

  /// The trip and day the camera was last framed for ([_frameKey]).
  String? _framedFor;
  String _frameKey() =>
      '${ref.read(localActiveTripIdProvider)}|${ref.read(selectedDateProvider)}';
  bool _isTrackingLocation = false;
  int? _highlightedLocationIndex;

  /// Set when [localActiveTripIdProvider] changes (the map trip switched
  /// or was dropped). The actual camera move waits until [pinnedLocations]
  /// next emits, so we operate on the locations of the new trip rather
  /// than the old one (the sync listener that swaps locations is async).
  bool _pendingTripCameraMove = false;

  /// Content signature of the all-days routes the camera last fitted.
  /// allDayRoutesProvider recomputes on every pinnedLocations emission
  /// (startup sync churn!) and returns a FRESH map instance each time, so
  /// an identity check re-fitted the camera over and over — yanking the
  /// view back to zoom-to-fit while the user was mid-gesture. Geometry
  /// content is what matters: re-fit only when it actually changes.
  String? _allDaysRoutesFitSig;

  StreamSubscription<LatLng>?
      _locationSubscription; // PERFORMANCE: Track subscription for cleanup

  /// Location services switched on/off while the app runs: off stops the
  /// sensors, on brings them back (see [_restartTrackingIfPossible]).
  StreamSubscription<bool>? _serviceStatusSubscription;

  // Compass feed for the current-location heading beam. The stream is
  // throttled at the source (750ms); _lastAppliedHeading backs the ≥5°
  // change gate below, so magnetometer noise while the phone lies still
  // writes nothing into deviceHeadingProvider (zero marker churn).
  StreamSubscription<double?>? _compassSubscription;
  double? _lastAppliedHeading;

  /// Thermal: while the plan sheet is expanded past ~half height it covers
  /// the map — heading-beam updates are invisible there, but each one still
  /// forced a map redraw (+ the sheet's blur). The compass stream is
  /// CANCELLED (not paused — a paused broadcast subscription buffers events
  /// and replays a stale burst on resume) while the sheet hides the map and
  /// restarted when it collapses. Hysteresis avoids flapping mid-drag.
  bool _compassStoppedBySheet = false;

  void _syncCompassToSheetExtent() {
    final ctrl = _sheetController;
    if (ctrl == null || !ctrl.isAttached) return;
    final size = ctrl.size;
    final shouldStop = _compassStoppedBySheet ? size > 0.50 : size > 0.55;
    if (shouldStop == _compassStoppedBySheet) return;
    _compassStoppedBySheet = shouldStop;
    if (shouldStop) {
      _compassSubscription?.cancel();
      _compassSubscription = null;
    } else if (_isTrackingLocation) {
      _startCompassTracking();
    }
  }

  /// Battery: set when the tab gate (not lifecycle/dispose) stopped the
  /// sensor streams, so returning to the Map tab restarts exactly what the
  /// gate stopped — and never becomes a second entry point into the
  /// permission-prompting first-init flow.
  bool _sensorsStoppedByTabGate = false;

  /// GPS + compass were released because the app went to the background;
  /// the resume handler restarts them (fresh native session, see
  /// [didChangeAppLifecycleState]).
  bool _sensorsStoppedByLifecycle = false;

  // OPTIMIZATION: Cache for lifecycle management
  AppLifecycleState? _lastLifecycleState;

  // The whole top overlay (trip banner + pin filter bar + search bar):
  // measured, not guessed, when framing the map.
  final _topChromeKey = GlobalKey();

  // Checklist guide consumption. Watch-and-compare, NOT ref.listen: this
  // tab is offstage in the IndexedStack when the request is set from home,
  // and listeners in offstage children never fire (riverpod-offstage-listen).
  ChecklistGuide? _lastConsumedGuide;

  /// Guards the manual refresh FAB against double-taps and drives its
  /// in-button spinner.
  bool _isManualRefreshing = false;

  /// Part of the day's pins is off the clear part of the map (set on each
  /// camera idle): shows "SHOW DAY 2" next to My location (flow A).
  bool _dayOffScreen = false;

  // Country of the device's current location, reverse-geocoded from the known
  // position (see [_resolveCurrentLocationCountry]). Used by "zoom to fit" to
  // exclude the current location when it's in a different country than the
  // active trip. Null until resolved (fit falls back to including it).
  String? _currentLocationCountry;
  LatLng? _currentLocationCountryFor;
  // Dedupes the cross-country "location not included" toast so repeated /
  // background fits don't spam it. Holds the last "trip>current" pair notified;
  // reset whenever the countries match again so a later mismatch re-notifies.
  String? _crossCountryFitNoticeKey;

  @override
  void initState() {
    super.initState();
    // OPTIMIZATION: Register as lifecycle observer to handle app state changes
    WidgetsBinding.instance.addObserver(this);
    _startPinClock();
    // Seed from the binding: didChangeAppLifecycleState only fires on LATER
    // transitions, and on Android the launch "resumed" is delivered before
    // this observer exists — leaving the field null for the whole session
    // unless the app is backgrounded once. The position listener gates on
    // resumed, so unseeded it silently dropped every GPS update (frozen
    // current-location dot on a cold start).
    _lastLifecycleState = WidgetsBinding.instance.lifecycleState;
    _serviceStatusSubscription =
        LocationService.serviceStatusStream().listen((enabled) {
      if (!mounted) return;
      if (enabled) {
        _restartTrackingIfPossible();
      } else if (_isTrackingLocation) {
        // Nothing can arrive until it is switched back on; the stream's
        // own error path says the same. Stop cleanly so the restart has a
        // clean slate.
        _stopSensorStreams();
      }
    }, onError: (Object e) => debugPrint('Location service status: $e'));
    _sheetController = DraggableScrollableController();
    // Compass stops while the plan sheet covers the map (thermal).
    _sheetController!.addListener(_syncCompassToSheetExtent);
    _sheetController!.addListener(_onSheetSizeForPadding);
    // NOT here: MapScreen is built inside MainScreen's IndexedStack, so its
    // initState runs at launch even when the Map tab is offstage — which
    // fired the OS location prompt on the very first frame, before the user
    // had seen a map. Deferred to _maybeInitLocationForVisibleMap(), which
    // runs when the Map tab is actually shown (see build + didChangeDeps).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Arrival polling runs for the life of this screen while the app is
      // foregrounded (lifecycle callbacks pause/resume it). Started here so
      // opening the app while already standing at a stop is noticed —
      // didChangeAppLifecycleState only fires on later transitions.
      _startArrivalPolling();
    });
  }

  // OPTIMIZATION: Handle app lifecycle to pause heavy operations when app is backgrounded
  /// Minute ticks for the pins' opening-hours status (pin_clock_provider):
  /// set now, then once a minute while the map is on screen and in the
  /// foreground. Cancelled on background and dispose.
  Timer? _pinClockTimer;

  void _startPinClock() {
    _pinClockTimer?.cancel();
    // After the frame: this runs from initState, and writing a provider
    // others watch while the tree builds trips Riverpod's debug check.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(pinClockProvider.notifier).state = DateTime.now();
    });
    _pinClockTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!mounted) return;
      ref.read(pinClockProvider.notifier).state = DateTime.now();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lastLifecycleState = state;
    if (state == AppLifecycleState.paused) {
      // Backgrounded: release GPS + compass outright (the OS suspends the
      // process anyway) and remember to bring them back on resume.
      if (_isTrackingLocation) {
        _stopSensorStreams();
        _sensorsStoppedByLifecycle = true;
      }
      // …and stop arrival polling entirely (no background location, ever).
      _stopArrivalPolling();
      // No minute ticks in the background either.
      _pinClockTimer?.cancel();
      _pinClockTimer = null;
    } else if (state == AppLifecycleState.resumed) {
      // The pins' opening-hours status is as of the last minute tick, which
      // did not run while suspended: read the clock now and resume ticking.
      _startPinClock();
      // Foreground again: RESTART the streams instead of resume()-ing the
      // old subscriptions. After a suspension the native session is often
      // stalled — CoreLocation stops delivering to a when-in-use app in the
      // background and doesn't reliably pick up again, the fused provider
      // likewise — and resume() on a stalled stream was the frozen-dot /
      // frozen-beam bug after switching apps. A fresh listen re-issues
      // startUpdatingLocation and re-arms the compass.
      if (_sensorsStoppedByLifecycle) {
        _sensorsStoppedByLifecycle = false;
        _startLocationTracking();
      } else {
        // Not stopped by us, yet not tracking: the first fix failed, the
        // person granted permission in Settings, or a retry was skipped
        // while backgrounded. Resume is the moment to try again.
        _restartTrackingIfPossible();
      }
      _startArrivalPolling();
    }
  }

  @override
  void dispose() {
    // OPTIMIZATION: Remove lifecycle observer
    WidgetsBinding.instance.removeObserver(this);
    _pinClockTimer?.cancel();
    _routeCardTimer?.cancel();

    _sheetController?.removeListener(_syncCompassToSheetExtent);
    _sheetController?.removeListener(_onSheetSizeForPadding);
    _padTimer?.cancel();
    _sheetController?.dispose();

    // PERFORMANCE: Cancel location stream to prevent memory leaks and battery drain
    _locationSubscription?.cancel();
    _compassSubscription?.cancel();
    _serviceStatusSubscription?.cancel();
    _stopArrivalPolling();

    // OPTIMIZATION: Dispose map controller if still active
    _mapController = null;
    _poiTaps.detach();

    super.dispose();
  }

  /// True once the Map tab has been visible at least once, so the location
  /// permission prompt fires in context (on the map) rather than at launch.
  bool _locationInitStarted = false;

  /// Kicks off location setup the first time the Map tab is actually on
  /// screen. Both Apple and Google recommend asking in context like this —
  /// it's also where the permission finally makes sense to the user.
  /// Opened only by an explicit "the user is now looking at the map, and
  /// nothing is covering it" signal — see [_openLocationGate].
  ///
  /// A plain "is the Map tab selected + is my route on top?" test is NOT
  /// enough: a launch can land on the Map tab while MainScreen's startup
  /// prompts still wait behind a multi-second sync. In that gap the tab IS
  /// the map and nothing IS on top yet, so the OS prompt fired seconds
  /// before the consent prompt appeared.
  bool _locationGateOpen = false;

  /// While the leg sheet is up, leg framing leaves it room (see
  /// [_legSheetFitWindow]).
  bool _legSheetOpen = false;

  /// Marks the map as the user's current, uncovered surface and takes the
  /// first location reading. Called from the two signals that genuinely mean
  /// that: the startup prompts having resolved, and the user tapping over
  /// to the Map tab.
  void _openLocationGate() {
    // No automatic location prompt in the session that showed the consent
    // prompt, nor before the first route (My location still asks).
    if (!FirstRunCoordinator.instance.mayPromptLocation) return;
    _locationGateOpen = true;
    // From here on the OS dialog is allowed — the map is what the user is
    // looking at, so the request finally has context.
    LocationService.promptsAllowed = true;
    _maybeInitLocationForVisibleMap();
  }

  void _maybeInitLocationForVisibleMap() {
    if (_locationInitStarted || !_locationGateOpen || !mounted) return;
    if (ref.read(selectedTabIndexProvider) != 1) return;
    // Belt and braces: never prompt while any route sits above the map.
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    _locationInitStarted = true;
    _initializeLocation();
  }

  Future<void> _initializeLocation() async {
    try {
      final currentLocation = await LocationService.getCurrentLocation();
      if (currentLocation != null) {
        ref.read(tripProvider.notifier).updateCurrentLocation(currentLocation);
        // Resolve its country up front so the first "zoom to fit" already
        // knows whether we're in the trip's country.
        _resolveCurrentLocationCountry(currentLocation);

        // Initial camera positioning
        if (_mapController != null) {
          _mapController!.animateCamera(
            CameraUpdate.newCameraPosition(
              CameraPosition(
                target: currentLocation,
                zoom: 15.0,
              ),
            ),
          );
        }
        _startLocationTracking();
      } else if (await LocationService.hasLocationPermissionAlready()) {
        // No fix within the one-shot's time limit (indoors, a competing
        // request) but location is usable: the stream will deliver the
        // first fix when it comes. Before, this path left the dot and the
        // compass off for the whole session.
        _startLocationTracking();
      }
    } catch (e) {
      debugPrint("Failed to get location: $e");
      if (mounted) {
        AppToast.warning(
          context,
          'Location permissions denied. Showing default map area.',
        );
      }
      // Move camera to a default location if getting current location fails
      _mapController?.animateCamera(
        CameraUpdate.newCameraPosition(
          const CameraPosition(
            target: LatLng(37.422, -122.084), // GooglePlex as default
            zoom: 10.0,
          ),
        ),
      );
    }
  }

  /// Starts the sensors when the map is visible and location is usable but
  /// nothing is tracking — the state left behind when the first fix failed,
  /// permission arrived later (Settings), the location service came back,
  /// or a restart was skipped while the app was in the background. Never
  /// shows the OS prompt.
  Future<void> _restartTrackingIfPossible() async {
    if (_isTrackingLocation || !_locationGateOpen || !mounted) return;
    if (ref.read(selectedTabIndexProvider) != 1) return;
    if (!_locationInitStarted) {
      _maybeInitLocationForVisibleMap();
      return;
    }
    if (!await LocationService.hasLocationPermissionAlready()) return;
    if (!mounted || _isTrackingLocation) return;
    if (_lastLifecycleState == AppLifecycleState.paused) return;
    _startLocationTracking();
  }

  void _startLocationTracking() {
    if (_isTrackingLocation) return;
    if (ref.read(selectedTabIndexProvider) != 1) {
      // Reached while the map tab is hidden (e.g. the user tabbed away
      // during the first fix). Don't spin sensors for an invisible map —
      // flag it so the tab listener starts them on the next visit.
      _sensorsStoppedByTabGate = true;
      return;
    }

    _isTrackingLocation = true;

    // Continuous tracking, Google-Maps style: the stream emits every 5m of
    // real movement (native distanceFilter — a stationary device emits
    // nothing), updateCurrentLocation() dedupes <3m GPS jitter, and the
    // heavy marker/route pipelines don't watch the position, so each tick
    // costs one single-marker diff.
    _startCompassTracking();
    _locationSubscription = LocationService.getLocationStream().listen(
      (location) {
        // OPTIMIZATION: Only update if app is in foreground to prevent background processing
        // null = no lifecycle event seen yet → we're foreground (same
        // null-tolerance as the arrival-poll gates below).
        // Dropped only in the background. `inactive` (Control Center, a
        // system alert, split screen) still shows the map, and a fix
        // dropped there stayed missing until the next 5 m of movement.
        if (mounted &&
            _lastLifecycleState != AppLifecycleState.paused &&
            _lastLifecycleState != AppLifecycleState.hidden) {
          ref.read(tripProvider.notifier).updateCurrentLocation(location);
          // FOREGROUND-ONLY by construction: this stream only runs while the
          // app is active (no background modes are declared on either
          // platform) AND this branch is additionally gated on
          // AppLifecycleState.resumed. No background location anywhere.
          _maybePromptArrival(location);
        }
        // Location tracking without automatic camera animation
        // Camera only moves when user explicitly requests it
      },
      onError: (Object error) {
        debugPrint('Location stream error: $error');
        // Permission withdrawn or services off: no fix can follow. Stop
        // cleanly; resume and the service-status stream restart tracking
        // (without prompting) once location is usable again.
        if (LocationService.isPermissionOrServiceError(error) &&
            _isTrackingLocation) {
          _stopSensorStreams();
        }
      },
      onDone: () {
        // The platform stream only ends on cancel — if it ended while we
        // still think we're tracking, the dot would silently freeze.
        // Restart shortly; if the app is in the background by then, leave
        // it to the resume handler (which restarts what was stopped here).
        if (!mounted || !_isTrackingLocation) return;
        debugPrint('Location stream ended unexpectedly — restarting');
        _stopSensorStreams();
        Future.delayed(const Duration(seconds: 2), () {
          if (!mounted) return;
          if (_lastLifecycleState == AppLifecycleState.paused) {
            _sensorsStoppedByLifecycle = true;
            return;
          }
          _restartTrackingIfPossible();
        });
      },
    );
  }

  /// Battery: GPS + compass run only while the map is the visible tab.
  /// pause() on the Dart subscription is NOT enough for that — the native
  /// location manager keeps the GPS hot until the last listener CANCELS —
  /// so hiding the tab cancels both streams and re-visiting restarts them.
  /// (App-level backgrounding needs no equivalent: with no background modes
  /// declared, the OS suspends the process and releases the sensors itself.)
  /// Arrival polling is deliberately NOT gated: it must keep noticing
  /// arrivals from any tab, and its discrete 20s fixes are cheap.
  void _syncSensorsToTabVisibility(bool mapTabVisible) {
    if (!mapTabVisible) {
      if (_isTrackingLocation) {
        _stopSensorStreams();
        _sensorsStoppedByTabGate = true;
      }
    } else if (_sensorsStoppedByTabGate) {
      _sensorsStoppedByTabGate = false;
      _startLocationTracking();
    }
  }

  void _stopSensorStreams() {
    _locationSubscription?.cancel();
    _locationSubscription = null;
    _compassSubscription?.cancel();
    _compassSubscription = null;
    // Next compass event after a restart must always apply (no ≥3° gate
    // against a stale reference), so the beam re-aims immediately.
    _lastAppliedHeading = null;
    _isTrackingLocation = false;
    // No compass = no beam. Leaving the last heading in place drew a beam
    // frozen at a stale angle for as long as the sensors were off.
    if (ref.read(deviceHeadingProvider) != null) {
      ref.read(deviceHeadingProvider.notifier).state = null;
    }
  }

  /// Compass feed for the current-location heading beam (the Google-Maps
  /// "flashlight"). Started with location tracking, paused/resumed with the
  /// app lifecycle, cancelled in dispose. Writes into [deviceHeadingProvider]
  /// only when the heading moved ≥3° (circular difference), so sensor noise
  /// on a still phone triggers zero marker updates.
  void _startCompassTracking() {
    if (_compassSubscription != null) return;
    // The sheet currently hides the map — _syncCompassToSheetExtent
    // restarts this the moment it collapses.
    if (_compassStoppedBySheet) return;

    _compassSubscription = LocationService.getCompassStream().listen(
      (heading) {
        if (!mounted || _lastLifecycleState == AppLifecycleState.paused) {
          return;
        }
        if (heading == null) {
          // Lost the compass (uncalibrated / no magnetometer): fall back to
          // the plain dot instead of freezing the beam at a stale angle.
          if (_lastAppliedHeading != null) {
            _lastAppliedHeading = null;
            ref.read(deviceHeadingProvider.notifier).state = null;
          }
          return;
        }
        final h = ((heading % 360) + 360) % 360;
        final last = _lastAppliedHeading;
        if (last != null) {
          final delta = ((h - last + 540) % 360) - 180;
          // 5° (was 3°): a hand-held phone drifts a few degrees constantly;
          // each pass through this gate is a frame (and a re-blur of the
          // glass sheet). 5° is still below what the eye reads on the beam.
          if (delta.abs() < 5) return;
        }
        _lastAppliedHeading = h;
        ref.read(deviceHeadingProvider.notifier).state = h;
      },
      onError: (error) {
        debugPrint('Compass stream error: $error');
      },
      onDone: () {
        // The compass feed ended while tracking is still on: re-arm it,
        // rather than leaving the beam off (or stale) for the session.
        _compassSubscription = null;
        if (!mounted || !_isTrackingLocation) return;
        Future.delayed(const Duration(seconds: 2), () {
          if (mounted && _isTrackingLocation) _startCompassTracking();
        });
      },
    );
  }

  /// Arrival detection: when the device is within [_arrivalRadiusMeters] of
  /// one of TODAY's not-yet-done stops on the active trip, offer to mark it
  /// done. Prompted at most once per stop per session (declining doesn't
  /// nag again), and never while another arrival dialog is up.
  ///
  /// The radius is the user's Settings › Arrival radius (10–100 m) — the
  /// same value the map draws as the dotted ring around the current
  /// location, so what the user sees is exactly what triggers the ask.
  double get _arrivalRadiusMeters => ref.read(arrivalRadiusProvider);
  final Set<String> _arrivalPromptedIds = {};
  bool _arrivalDialogOpen = false;
  Timer? _arrivalPollTimer;
  bool _arrivalCheckInFlight = false;

  /// Dedicated arrival poll. The movement stream can't drive this: it emits
  /// only on movement (5m native + 3m state filter), so a user already
  /// standing at the stop when the app opens produces NO event inside the
  /// arrival ring. A slow timer taking its own fix is the only trigger
  /// that also notices arrivals that happened while the app was closed.
  ///
  /// FOREGROUND-ONLY, by three independent guards: the timer is started on
  /// resume and cancelled on pause/dispose, each tick re-checks
  /// AppLifecycleState.resumed, and no background location mode is declared
  /// on either platform. Ticks are cheap and skipped entirely when there's
  /// nothing to detect (no active trip, or every stop already prompted).
  static const Duration _arrivalPollInterval = Duration(seconds: 30);

  /// Fix + candidate set the last arrival check ran against — a stationary
  /// device re-reports the same fix, and the same fix against the same
  /// stops can't produce a new arrival. (A stop added while standing on it
  /// changes the set, so it's still noticed.)
  String? _lastArrivalCheckKey;

  void _startArrivalPolling() {
    _arrivalPollTimer?.cancel();
    _arrivalPollTimer =
        Timer.periodic(_arrivalPollInterval, (_) => _pollArrival());
    // Also check immediately — arriving while the app was closed should be
    // noticed on the first foreground frame, not 20s later.
    _pollArrival();
  }

  void _stopArrivalPolling() {
    _arrivalPollTimer?.cancel();
    _arrivalPollTimer = null;
  }

  Future<void> _pollArrival() async {
    if (!mounted || _arrivalCheckInFlight || _arrivalDialogOpen) return;
    if (_lastLifecycleState != null &&
        _lastLifecycleState != AppLifecycleState.resumed) {
      return;
    }
    // Arrival polling starts at LAUNCH (initState post-frame) so arriving
    // while the app was closed is noticed immediately — which means it must
    // never be the thing that raises the permission dialog. Without this
    // gate, a user with an active trip got the OS location prompt on top of
    // the startup prompts. Opportunistic feature: run only if already permitted.
    if (!await LocationService.hasLocationPermissionAlready()) return;
    if (!mounted) return;
    // Cheap pre-checks before spending a GPS fix.
    if (ref.read(realtimeActiveTripProvider).valueOrNull == null) return;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final candidates = ref.read(tripProvider).pinnedLocations.where((l) =>
        !l.isDone &&
        !l.isSkipped &&
        !_arrivalPromptedIds.contains(l.id) &&
        l.isActiveOnDate(today));
    if (candidates.isEmpty) return;

    _arrivalCheckInFlight = true;
    try {
      // While the map's own position stream is live, its latest fix IS the
      // device's position (the 5 m filter only goes quiet when the device
      // does) — reuse it instead of spinning up a second GPS request every
      // poll. A discrete fix is taken only when the stream is off (other
      // tabs) or hasn't produced anything yet.
      final streamed =
          _isTrackingLocation ? ref.read(tripProvider).currentLocation : null;
      final fix = streamed ?? await LocationService.getCurrentLocation();
      if (fix == null || !mounted) return;
      // Unchanged since the last check → nothing can have changed. Skips
      // the per-stop distance math on every idle tick.
      final ids = candidates.map((l) => l.id).toList()..sort();
      // The radius is part of the key: widening it while standing still
      // must be able to pull a stop into range.
      final key = '${fix.latitude},${fix.longitude}'
          '|${_arrivalRadiusMeters.round()}|${ids.join(',')}';
      if (key == _lastArrivalCheckKey) return;
      _lastArrivalCheckKey = key;
      await _maybePromptArrival(fix);
    } catch (e) {
      debugPrint('arrival poll: $e');
    } finally {
      _arrivalCheckInFlight = false;
    }
  }

  Future<void> _maybePromptArrival(LatLng position) async {
    if (_arrivalDialogOpen || !mounted) return;
    if (_lastLifecycleState != null &&
        _lastLifecycleState != AppLifecycleState.resumed) {
      return;
    }
    final activeTrip = ref.read(realtimeActiveTripProvider).valueOrNull;
    if (activeTrip == null) return;

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    LocationModel? hit;
    var best = double.infinity;
    for (final loc in ref.read(tripProvider).pinnedLocations) {
      if (loc.isDone || loc.isSkipped) continue;
      if (_arrivalPromptedIds.contains(loc.id)) continue;
      if (!loc.isActiveOnDate(today)) continue;
      final d = _metersBetween(position, loc.coordinates);
      if (d <= _arrivalRadiusMeters && d < best) {
        best = d;
        hit = loc;
      }
    }
    if (hit == null) return;
    final arrived = hit;

    _arrivalPromptedIds.add(arrived.id);
    _arrivalDialogOpen = true;
    try {
      final markDone = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          icon: Icon(Icons.place_rounded,
              color: Theme.of(ctx).colorScheme.primary, size: 34),
          title: Text('You\'re at ${arrived.name}'),
          content: const Text('Looks like you\'ve arrived. Tap "I\'m here" '
              'to stamp it and see your next stop.'),
          actionsAlignment: MainAxisAlignment.center,
          actions: [
            // The primary action is deliberately the big, filled, full-width
            // one — marking done should be the obvious tap.
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => Navigator.of(ctx).pop(true),
                icon: const Icon(Icons.check_rounded),
                label: const Text("I'm here"),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Not yet'),
            ),
          ],
        ),
      );
      if (markDone == true && mounted) {
        // The same as "I'm here" on the card: a stamp lands with the next
        // stop under it (flow plan, "On the trip").
        AppHaptics.medium();
        await markHere(context, ref, arrived, source: 'arrival');
      }
    } finally {
      _arrivalDialogOpen = false;
    }
  }

  /// Opens the share card for the asked-for day once its route is on the
  /// map: this day selected (not all days), a route that is not a preview,
  /// and stops that are this day's. Gives up after 10 s with a note.
  void _checkRouteCardRequest() {
    final day = _routeCardDay;
    if (!mounted || day == null) return _stopRouteCardRequest();
    if (ref.read(routeCardRequestProvider) != day) {
      return _stopRouteCardRequest();
    }
    final tripState = ref.read(tripProvider);
    final tripId = ref.read(localActiveTripIdProvider);
    final plan = tripId == null
        ? null
        : ref.read(dayPlansProvider(tripId)).valueOrNull?[dayPlanKey(day)];
    final dayStops = plan?.stopOrder.toSet() ?? const <String>{};
    final ready = !ref.read(allDaysModeProvider) &&
        dayKey(ref.read(selectedDateProvider)) == day &&
        tripState.optimizedRoute.isNotEmpty &&
        !tripState.isRoutePreview &&
        tripState.optimizedLocationsForSelectedDate
            .any((l) => dayStops.contains(l.id));
    if (ready) {
      _stopRouteCardRequest();
      ref.read(routeCardRequestProvider.notifier).state = null;
      _shareRouteMapImage();
      return;
    }
    final askedAt = _routeCardAskedAt;
    if (askedAt != null &&
        DateTime.now().difference(askedAt) > const Duration(seconds: 10)) {
      _stopRouteCardRequest();
      ref.read(routeCardRequestProvider.notifier).state = null;
      AppToast.info(context,
          "The day's route didn't load in time. Share it from the day's route on the map.");
    }
  }

  void _stopRouteCardRequest() {
    _routeCardTimer?.cancel();
    _routeCardTimer = null;
    _routeCardDay = null;
    _routeCardAskedAt = null;
  }

  /// Captures a live snapshot of the actual map (route polyline + numbered
  /// markers) and shares it as a branded card — the realistic "route on the
  /// map" image. Frames the route first and lets tiles settle before the
  /// snapshot; falls back to the silhouette card if the snapshot is null.
  ///
  /// [archetype]/[roastLine] are supplied by the Plan Card moment so the same
  /// realistic-map card carries the identity headline + roast line.
  Future<void> _shareRouteMapImage(
      {String? archetype, String? roastLine}) async {
    if (_preparingShare) return;
    final tripState = ref.read(tripProvider);
    final allDaysMode = ref.read(allDaysModeProvider);
    if (allDaysMode) {
      // All-days share: needs the whole-trip overlays, not the selected-date
      // optimized route — at least one route among the days the legend shows.
      final shownDays = ref.read(visibleAllDayStopsProvider);
      final routes = ref.read(allDayRoutesProvider).valueOrNull ?? const {};
      if (!routes.keys.any(shownDays.containsKey)) {
        if (mounted) {
          AppToast.info(
              context, 'Your day routes are still loading — try again.');
        }
        return;
      }
    } else if (tripState.optimizedRoute.isEmpty) {
      if (mounted) {
        AppToast.info(context, 'Optimize a route first, then share it.');
      }
      return;
    }
    // Instagram center-crops feed posts to ~4:5 while Stories are full-bleed
    // 9:16 — one image cannot serve both, so the user picks the destination
    // shape and both the camera fit and the card render match it. QA drives
    // skip the picker (no one to tap it) and test the story render.
    const qaNoShare = bool.fromEnvironment('QA_NO_SHARE', defaultValue: false);
    ShareCardFormat format = ShareCardFormat.story;
    var saveToPhotos = false;
    var captureAsIs = false;
    if (!qaNoShare) {
      final picked = await _pickShareFormat();
      if (picked == null || !mounted) {
        return; // dismissed — don't hijack the camera
      }
      format = picked.format;
      saveToPhotos = picked.save;
      captureAsIs = picked.asIs;
    }
    setState(() => _preparingShare = true);
    try {
      // Frame for the CAPTURE, not for browsing: the snapshot is the raw map
      // layer (no search bar / FABs / sheet), and the share card center-crops
      // it to the chosen format's window — so fit every location + route into
      // that window as large as possible, mode-aware (all days vs selected).
      // "Screenshot" mode skips ALL of that: the user framed the map
      // themselves, so we capture the current camera untouched (and leave
      // it exactly where they put it afterwards).
      if (!captureAsIs) {
        _zoomToFitForShare(format.aspect);
        await Future.delayed(const Duration(milliseconds: 900));
      }
      Uint8List? bytes = await _mapController?.takeSnapshot();
      if (bytes == null && _mapController != null) {
        await Future.delayed(const Duration(milliseconds: 700));
        bytes = await _mapController?.takeSnapshot();
      }
      if (!mounted) return;
      if (!captureAsIs) {
        // Frame captured — restore the normal north-up browsing camera so
        // the user isn't left on a rotated map behind the share sheet.
        _zoomToFitTrip();
      }
      final trip = ref.read(realtimeActiveTripProvider).valueOrNull;
      final anonymous = ref.read(currentUserIdProvider) == null;
      // All-days mode: the card frames the whole trip, so its stats must be
      // whole-trip numbers (every location, every day) — not the selected
      // day's optimized-route count (which is 0 unless that day was just
      // optimized).
      // With days hidden in the legend, the card describes what it shows:
      // the shown days and the distinct places on them. Otherwise the
      // whole trip: every day in the range, every place.
      final int? shareDaysCount;
      final int? shareTotalPlaces;
      List<ShareDayLegendEntry>? shareDayLegend;
      if (allDaysMode) {
        final legend =
            ref.read(tripDayLegendProvider).where((e) => e.stops > 0).toList();
        final shown = legend.where((e) => e.visible).toList();
        shareDayLegend = [
          for (final e in shown)
            ShareDayLegendEntry(color: e.color, label: e.label),
        ];
        if (shown.length == legend.length) {
          shareDaysCount = ref.read(activeTripDayAxisProvider).length;
          shareTotalPlaces = ref.read(tripProvider).pinnedLocations.length;
        } else {
          final shownStops = ref.read(visibleAllDayStopsProvider);
          shareDaysCount = shown.length;
          shareTotalPlaces = {
            for (final stops in shownStops.values)
              for (final l in stops) l.id,
          }.length;
        }
      } else {
        shareDaysCount = null;
        shareTotalPlaces = null;
      }
      // QA-only (flutter drive --dart-define=QA_NO_SHARE=true): render the real
      // card and show it full-screen so the drive can screenshot it, instead of
      // opening the native share sheet (which would block the test). Inert in
      // prod builds.
      final tripName = trip?.name ?? 'My route';
      final stopCount = tripState.optimizedLocationsForSelectedDate.length;
      final shareTimeSaved = allDaysMode ? Duration.zero : tripState.timeSaved;
      // Single-day shares carry which day of the trip this is — the story
      // kicker "DAY 1 OF THE TRIP" above the trip name. All-days shares
      // frame the whole trip, so no day number there.
      String? shareDayLabel;
      if (!allDaysMode) {
        final axis = ref.read(activeTripDayAxisProvider);
        final sel = ref.read(selectedDateProvider);
        final idx = axis.indexWhere((d) =>
            d.year == sel.year && d.month == sel.month && d.day == sel.day);
        if (idx >= 0) shareDayLabel = 'Day ${idx + 1} of the trip';
      }

      // Render ONCE — QA, preview, share and save all consume these bytes,
      // so the QA screenshot is provably the production card.
      Uint8List? cardPng;
      if (bytes != null) {
        cardPng = await RouteShareCardService.instance.renderMapCard(
          mapBytes: bytes,
          tripName: tripName,
          stops: shareTotalPlaces ?? stopCount,
          timeSaved: shareTimeSaved,
          distanceKm: allDaysMode ? 0 : tripState.totalDistance / 1000.0,
          archetype: archetype,
          roastLine: roastLine,
          daysCount: shareDaysCount,
          dayLabel: shareDayLabel,
          dayLegend: shareDayLegend,
          format: format,
        );
      }
      if (qaNoShare) {
        debugPrint('QA_SHARE: map snapshot bytes=${bytes?.length}, '
            'card bytes=${cardPng?.length}');
        final qaBytes = cardPng;
        if (qaBytes != null && mounted) {
          Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => Scaffold(
              backgroundColor: Colors.black,
              body: Center(child: Image.memory(qaBytes)),
            ),
          ));
        }
        return;
      }
      if (cardPng == null) {
        // Snapshot/render unavailable — fall back to the silhouette card so
        // NEITHER button dead-ends (snapshot flakiness is routine enough
        // that the share path retries it once already).
        final silhouette = await RouteShareCardService.instance.renderCard(
          originalOrder: tripState.originalOrderForSelectedDate,
          optimizedOrder: tripState.optimizedLocationsForSelectedDate,
          timeSaved: shareTimeSaved,
          tripName: tripName,
          dayLabel: shareDayLabel,
        );
        if (saveToPhotos) {
          final ok = silhouette != null &&
              await RouteShareCardService.instance
                  .saveImageFileToPhotos(silhouette);
          if (mounted) {
            if (ok) {
              AppToast.success(
                  context, 'Map unavailable — saved the route card instead.');
            } else {
              AppToast.error(context,
                  'Couldn\'t capture the map — try again in a moment.');
            }
          }
          return;
        }
        await RouteShareCardService.instance.shareRouteCard(
          originalOrder: tripState.originalOrderForSelectedDate,
          optimizedOrder: tripState.optimizedLocationsForSelectedDate,
          timeSaved: shareTimeSaved,
          anonymous: anonymous,
          tripName: tripName,
          tripId: anonymous ? null : trip?.id,
          dayLabel: shareDayLabel,
        );
        return;
      }

      if (!mounted) return;
      final confirmed =
          await _showCardPreview(cardPng, saveToPhotos: saveToPhotos);
      if (confirmed != true || !mounted) return;

      if (saveToPhotos) {
        final saved = await RouteShareCardService.instance
            .saveRenderedMapCard(cardPng, format: format);
        if (mounted) {
          if (saved) {
            AppToast.success(context, 'Route card saved to Photos.');
          } else {
            AppToast.error(context,
                'Couldn\'t save the card — allow photo access and try again.');
          }
        }
        return;
      }

      await RouteShareCardService.instance.shareRenderedMapCard(
        png: cardPng,
        tripId: anonymous ? null : trip?.id,
        tripName: tripName,
        stopCount: stopCount,
        timeSaved: shareTimeSaved,
        anonymous: anonymous,
        archetype: archetype,
        daysCount: shareDaysCount,
        totalPlaces: shareTotalPlaces,
        format: format,
      );
      // The caption (with the itinerary/referral links) rides the clipboard
      // now — the image is shared alone so targets like Facebook can't
      // downgrade it to a link post. Tell the user the paste is ready.
      if (mounted) {
        AppToast.info(
            context, 'Caption with your links copied — paste it in your post.');
      }
    } catch (e) {
      debugPrint('_shareRouteMapImage: $e');
    } finally {
      if (mounted) setState(() => _preparingShare = false);
    }
  }

  /// Full-screen preview of the rendered card — exactly the bytes that will
  /// be shared/saved. Pops true on confirm, false/null on cancel or
  /// barrier dismiss.
  Future<bool?> _showCardPreview(Uint8List png, {required bool saveToPhotos}) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => Dialog.fullscreen(
        backgroundColor: Colors.black,
        child: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Center(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: Image.memory(png, fit: BoxFit.contain),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(ctx).pop(false),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: const BorderSide(color: Color(0x66FFFFFF)),
                        ),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: FilledButton.icon(
                        onPressed: () => Navigator.of(ctx).pop(true),
                        icon: Icon(saveToPhotos
                            ? Icons.download_rounded
                            : Icons.ios_share_rounded),
                        label: Text(saveToPhotos ? 'Save to Photos' : 'Share'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _onMapCreated(GoogleMapController controller) async {
    _mapController = controller;
    _poiTaps.attach(controller.mapId);
    // Set the initial map style.
    final themeMode = ref.read(themeProvider);
    final showPlaceNames = ref.read(showPlaceNamesProvider);
    final style = await MapWidget.getMapStyle(themeMode, showPlaceNames);
    _mapController!.setMapStyle(style);
    // Controller is ready — animate to current location. The map only gets
    // created when the tab is visible, so this is also a valid in-context
    // trigger; the guard inside keeps it to one run.
    _maybeInitLocationForVisibleMap();
  }

  /// One of Google's own places was tapped: its sheet, with "Add to Day N"
  /// for the map's trip and day (like the long-press, which stays Nearby).
  void _onPoiTap(MapPoi poi) {
    if (!mounted) return;
    // Something sits over the map (a sheet, a dialog): not a map tap.
    if (ModalRoute.of(context)?.isCurrent == false) return;
    HapticFeedback.lightImpact();
    FocusManager.instance.primaryFocus?.unfocus();
    showMapPoiSheet(
      context,
      poi: poi,
      trip: ref.read(realtimeActiveTripProvider).valueOrNull,
      day: ref.read(selectedDateProvider),
    );
  }

  /// The map's Nearby button: the add sheet on Nearby, looking around the
  /// middle of what the map shows ("search this area").
  Future<void> _openNearbyHere() async {
    final hasWriteAccess =
        await ref.read(hasActiveTripWriteAccessProvider.future);
    if (!mounted) return;
    if (!hasWriteAccess) {
      AppToast.warning(
        context,
        'You don\'t have permission to add places to this trip.',
      );
      return;
    }
    AppHaptics.tick();
    final center = ref.read(mapCameraTargetProvider);
    showAddPlaceSheet(
      context,
      trip: ref.read(realtimeActiveTripProvider).valueOrNull,
      day: ref.read(selectedDateProvider),
      initial: AddPlaceSegment.nearby,
      nearbyCenter: center,
      nearbyCenterLabel: center == null ? null : 'the middle of the map',
    );
  }

  Future<void> _onMapLongPress(LatLng coordinates) async {
    // Check if user has write access to the active trip
    final hasWriteAccess =
        await ref.read(hasActiveTripWriteAccessProvider.future);
    if (!mounted) return;

    if (!hasWriteAccess) {
      AppToast.warning(
        context,
        'You don\'t have permission to add locations to this trip.',
      );
      return;
    }

    // The add-place sheet on its Nearby segment, looking around the
    // pressed point; the picks go through the one add path from there.
    showAddPlaceSheet(
      context,
      trip: ref.read(realtimeActiveTripProvider).valueOrNull,
      day: ref.read(selectedDateProvider),
      initial: AddPlaceSegment.nearby,
      nearbyCenter: coordinates,
    );
  }

  /// The camera settled: remember its centre for the leg chip (see
  /// mapCameraTargetProvider). One visible-region read per move.
  Future<void> _onCameraIdle() async {
    final controller = _mapController;
    if (controller == null) return;
    try {
      final region = await controller.getVisibleRegion();
      final centre = LatLng(
        (region.southwest.latitude + region.northeast.latitude) / 2,
        (region.southwest.longitude + region.northeast.longitude) / 2,
      );
      if (mounted) ref.read(mapCameraTargetProvider.notifier).state = centre;
      if (mounted) unawaited(_updateDayOffScreen());
    } catch (e) {
      debugPrint('camera idle: $e');
    }
  }

  /// "SHOW DAY 2" shows while some of what the map shows for the day (or
  /// the trip, in All days) is outside the clear part of the map: under the
  /// top bars or the sheet counts as out. Asks the map where each pin sits,
  /// so a turned map (the day fit rotates it) is measured right.
  int _offScreenCheck = 0;
  Future<void> _updateDayOffScreen() async {
    final controller = _mapController;
    if (controller == null) return;
    final check = ++_offScreenCheck;
    final List<LocationModel> shown;
    if (ref.read(allDaysModeProvider)) {
      shown = [
        for (final stops in ref.read(visibleAllDayStopsProvider).values)
          ...stops
      ];
    } else if (ref.read(unvisitedPreviewActiveProvider)) {
      shown = ref.read(mapLocationsForSelectedDateProvider);
    } else {
      final filter = ref.read(mapPinFilterProvider);
      shown = [
        for (final l in ref.read(locationsForSelectedDateProvider))
          if (pinMatchesFilter(filter,
              isSkipped: l.isSkipped, isDone: l.isDone))
            l
      ];
    }
    final size = MediaQuery.sizeOf(context);
    // Android reports screen coordinates in physical pixels, iOS in points.
    final scale = defaultTargetPlatform == TargetPlatform.android
        ? MediaQuery.devicePixelRatioOf(context)
        : 1.0;
    const inset = 4.0;
    final window = Rect.fromLTRB(
      inset,
      _topChromeBottom(),
      size.width - inset,
      size.height * (1 - _sheetFloorFraction()),
    );
    var off = false;
    try {
      // A long trip in All days: the first 40 pins tell enough.
      for (final l in shown.take(40)) {
        final c = await controller.getScreenCoordinate(l.coordinates);
        if (!mounted || check != _offScreenCheck) return;
        if (!window.contains(Offset(c.x / scale, c.y / scale))) {
          off = true;
          break;
        }
      }
    } catch (e) {
      debugPrint('off-screen check: $e');
      return;
    }
    if (mounted && check == _offScreenCheck && off != _dayOffScreen) {
      setState(() => _dayOffScreen = off);
    }
  }

  void _onMarkerTapped(LocationModel location) {
    // Highlight the place's building (fetched once per place; see
    // building_outline_provider.dart). Stays until a map tap or a day
    // change, like the selected place in Google Maps.
    ref.read(focusedPlaceProvider.notifier).state = location;

    // Find the index of the tapped location in the list for the currently selected date.
    var locationsForDate = ref.read(locationsForSelectedDateProvider);
    var indexInList = locationsForDate.indexWhere((l) => l.id == location.id);

    // All-days mode: the tapped pin may belong to any day, so resolve its
    // number (and the sibling list for the sheet's From/To picker) from the
    // day group that contains it instead of the selected date's list.
    if (ref.read(allDaysModeProvider)) {
      final stopsByDay = ref.read(allDayStopsProvider);
      for (final stops in stopsByDay.values) {
        final i = stops.indexWhere((l) => l.id == location.id);
        if (i != -1) {
          locationsForDate = stops;
          indexInList = i;
          break;
        }
      }
    }

    // The stop number is the index + 1. If not found, default to 0.
    final stopNumber = indexInList != -1 ? indexInList + 1 : 0;

    // The bottom sheet's scroll controller is not directly available here,
    // so we create a new one for the detail sheet's parent controller.
    // This is okay because the detail sheet doesn't need to control the main sheet's scroll from here.
    final dummyScrollController = ScrollController();

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      // Keep a full-height sheet (photos + hours + multi-day on small
      // screens) from rendering its header under the status bar/notch.
      useSafeArea: true,
      builder: (modalContext) => LocationDetailSheet(
        location: location,
        number: stopNumber,
        parentScrollController: dummyScrollController,
        parentSheetController: _sheetController,
        onLocationTap: _zoomToLocation,
        // All-days mode: give the sheet the tapped pin's own day group so
        // its From/To picker doesn't show the (unrelated) selected date's
        // stops. Null in single-day mode = existing behavior.
        locationsForDate:
            ref.read(allDaysModeProvider) ? locationsForDate : null,
      ),
    );

    // Clean up the dummy controller after use.
    dummyScrollController.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Note: Collaborator realtime listener is now initialized at app root (main.dart)
    // No need to initialize it here anymore

    // Checklist "optimize" step: requested on home, fulfilled here once the
    // tab is on stage, by opening Plan the way the sheet's Plan button does.
    // suggestOptimize (after "Open it on the map") offers it in a message
    // instead, so the person sees their pins first.
    final guideReq = ref.watch(checklistGuideRequestProvider);
    if ((guideReq == ChecklistGuide.optimizeRoute ||
            guideReq == ChecklistGuide.suggestOptimize) &&
        _lastConsumedGuide != guideReq) {
      _lastConsumedGuide = guideReq;
      final suggest = guideReq == ChecklistGuide.suggestOptimize;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref.read(checklistGuideRequestProvider.notifier).state = null;
        Future.delayed(Duration(milliseconds: suggest ? 1200 : 350), () {
          if (!mounted) return;
          if (!suggest) {
            _openChecklistPlan();
            return;
          }
          final c = ref.read(checklistProvider);
          if (c.skipped || c.isDone(ChecklistStep.optimizeRoute)) return;
          AppToast.success(
            context,
            'Your places are on the map. Next: let VoyZa put them in order.',
            duration: const Duration(seconds: 8),
            actionLabel: 'Optimize',
            onAction: () {
              AnalyticsService.instance
                  .checklistStepTapped(ChecklistStep.optimizeRoute.name);
              _openChecklistPlan();
            },
          );
        });
      });
    } else if (guideReq == null && _lastConsumedGuide != null) {
      _lastConsumedGuide = null;
    }

    // OPTIMIZATION: Move listeners to separate effect to prevent rebuilding entire widget tree
    // Use a dedicated build widget for listener side effects
    return _buildMapScreenContent(context);
  }

  /// The area card (flow plan 4.3), then its choice on this screen's
  /// context: Nearby inside the circle, or the area's places still to sort
  /// onto one day.
  Future<void> _openAreaCard(MapArea area) async {
    if (!mounted) return;
    final trip = ref.read(realtimeActiveTripProvider).valueOrNull;
    final action = await showAreaCardSheet(context, area: area, trip: trip);
    if (!mounted || action == null) return;
    switch (action) {
      case AreaCardAction.findMore:
        AppHaptics.light();
        await showAddPlaceSheet(
          context,
          trip: trip,
          day: ref.read(selectedDateProvider),
          initial: AddPlaceSegment.nearby,
          nearbyCenter: area.center,
          nearbyCenterLabel: 'the middle of this area',
          nearbyRadius: area.radius,
        );
      case AreaCardAction.putOnOneDay:
        final ids = {
          for (final l in area.places)
            if (l.scheduledDate == null) l.id,
        };
        await movePlacesToDay(context, ref,
            ids: ids, promptContext: context, followDay: true);
    }
  }

  /// The trip-ready sheet or "Almost ready" for the map trip, if it has
  /// earned one it has not had yet (see the listener in build).
  Future<void> _showTripReadyMoment() async {
    if (!mounted) return;
    final trip = ref.read(realtimeActiveTripProvider).valueOrNull;
    if (trip == null) return;
    final prefs = await SharedPreferences.getInstance();
    final readyKey = 'plan_card_shown_${trip.id}';
    final almostKey = 'trip_almost_shown_${trip.id}';
    if (prefs.getBool(readyKey) ?? false) return;
    if (!mounted || !context.mounted) return;

    final rows =
        ref.read(savedLocationsProvider).valueOrNull ?? const <SavedLocation>[];
    // The repository's copy: it holds the order Optimize just saved even
    // before the plans stream delivers it.
    final plans = ref.read(dayPlanRepositoryProvider).current(trip.id);
    final progress = tripProgressOf(trip, rows, plans, DateTime.now());
    final moment = tripReadyMomentOf(progress);
    if (moment == null) return;

    final pinned = ref.read(tripProvider).pinnedLocations;
    final places =
        pinned.where((l) => l.scheduledDate != null && !l.isSkipped).toList();
    if (places.length < 3) return;
    final saved = await TimeSavedLedgerService.instance.totalForTrip(trip.id);
    final celebrate = await CelebrationsPrefs.isOn();
    if (!mounted || !context.mounted) return;

    if (moment == TripReadyMoment.almost) {
      if (prefs.getBool(almostKey) ?? false) return;
      final day = progress.firstUnordered!;
      final n = progress.dayNumbers[day] ?? 1;
      final plan = plans[dayPlanKey(day)];
      await prefs.setBool(almostKey, true);
      AnalyticsService.instance.tripAlmostReadyShown();
      if (!mounted || !context.mounted) return;
      void putInOrder() {
        AnalyticsService.instance.tripAlmostReadyGo();
        ref.read(allDaysModeProvider.notifier).state = false;
        ref.read(selectedDateProvider.notifier).state = day;
        showPlanSheet(context, initial: PlanScope.day);
      }

      if (!celebrate) {
        AppToast.info(
          context,
          tripAlmostReadyToast(n),
          duration: const Duration(seconds: 8),
          actionLabel: 'Day $n',
          onAction: putInOrder,
        );
        return;
      }
      final go = await showTripAlmostReadySheet(
        context,
        progress: progress,
        day: day,
        addedSince: plan != null && plan.routed,
        dated: !trip.datesTbd,
        saved: saved,
      );
      if (go && mounted && context.mounted) putInOrder();
      return;
    }

    final days = places
        .map((l) {
          final d = l.scheduledDate!;
          return DateTime(d.year, d.month, d.day);
        })
        .toSet()
        .length;
    await prefs.setBool(readyKey, true);
    if (!mounted || !context.mounted) return;
    AnalyticsService.instance.planCardShown();
    // Celebrations off: the moment is one quiet line.
    if (!celebrate) {
      AppToast.success(context, tripReadyToast(trip.name));
      return;
    }
    final door = await showTripReadySheet(
      context,
      tripName: trip.name,
      progress: progress,
      saved: saved,
    );
    if (door == null || !mounted || !context.mounted) return;
    AnalyticsService.instance.tripReadyDoor(door.name);
    switch (door) {
      case TripReadyDoor.sharePlan:
        // The realistic map card (real route + markers) with the plan's
        // headline.
        await _shareRouteMapImage(
          archetype: RouteShareCardService.instance.planArchetype(places, days),
        );
      case TripReadyDoor.planTogether:
        await openPlanTogether(context, ref, trip);
      case TripReadyDoor.export:
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => TripDetailsScreen(trip: trip, openExport: true),
        ));
    }
  }

  /// Plan for the checklist's Optimize step, on a day that can be
  /// optimized: the day on screen when it holds two places or more, else
  /// the first day that does. Opening it on a day with fewer was a dead end
  /// ("Add places to this day first").
  void _openChecklistPlan() {
    if (!mounted) return;
    final allDays = ref.read(allDaysModeProvider);
    final day = checklistPlanDay(
      ref.read(tripProvider).pinnedLocations,
      selected: allDays ? null : ref.read(selectedDateProvider),
    );
    if (day != null) {
      ref.read(allDaysModeProvider.notifier).state = false;
      ref.read(selectedDateProvider.notifier).state = day;
      showPlanSheet(context, initial: PlanScope.day);
      return;
    }
    showPlanSheet(context, initial: allDays ? PlanScope.trip : PlanScope.day);
  }

  Widget _buildMapScreenContent(BuildContext context) {
    // A tap on a route line selects it (highlight + chip) and leaves the
    // camera alone — the chip is placed near the map's centre, where the
    // person is looking. The camera moves for a leg only on request: the
    // sheet's Show-on-map button and its previous/next stepper, and when
    // the sheet opens (both below).

    // PERFORMANCE: Only listen to optimizedRoute changes, not entire TripState
    ref.listen<List<LatLng>>(
      tripProvider.select((s) => s.optimizedRoute),
      (previous, next) {
        // A new route (re-optimize, preview, clear): the old leg index
        // means nothing now, so no stale chip or highlight survives it.
        if (!identical(previous, next)) {
          ref.read(mapUIStateProvider.notifier).clearHighlights();
        }
        final selectedDate = ref.read(selectedDateProvider);
        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        final isPastDate = selectedDate.isBefore(today);

        // If we are on a past date and a route has just been loaded...
        if (isPastDate && next.isNotEmpty && (previous?.isEmpty ?? true)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _zoomToFitRoute(next);
          });
        }
      },
    );

    // Listen for when the "View Route" button is pressed on a historical trip.
    ref.listen<bool>(TripBottomSheet.viewHistoricalRouteProvider,
        (previous, next) {
      if (next) {
        final route = ref.read(tripProvider).optimizedRoute;
        if (route.isNotEmpty) {
          _zoomToFitRoute(route);
        }
        // Reset the trigger
        ref.read(TripBottomSheet.viewHistoricalRouteProvider.notifier).state =
            false;
      }
    });

    // Listen for the zoom trigger after route optimization
    // Switching the unvisited preview on frames those places at once —
    // they are usually nowhere near the day the map was showing.
    ref.listen<bool>(showUnvisitedOnMapProvider, (previous, next) {
      if (!next || (previous ?? false)) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _zoomToFitTrip();
      });
    });

    ref.listen<int>(zoomToFitRouteTrigger, (previous, next) {
      if (next <= (previous ?? 0)) return;
      // A From/To preview is ONE leg between two pins: frame that pair (its
      // polyline, which starts and ends at the pins) instead of the whole
      // day — fitting every stop zoomed the pair out to nothing.
      final tripState = ref.read(tripProvider);
      if (tripState.isRoutePreview && tripState.optimizedRoute.isNotEmpty) {
        _zoomToFitRoute(tripState.optimizedRoute, padding: 90.0);
        return;
      }
      _zoomToFitTrip();
    });

    // The "aha" moment: a delight event (optimization / day completion) passed
    // every eligibility gate. Let the user see the optimized route settle for a
    // beat, then run the sentiment-gated review flow. All caps/cooldown live in
    // ReviewPromptService; this only ever fires when it's appropriate to ask.
    ref.listen<int>(reviewPromptTriggerProvider, (previous, next) {
      if (next <= (previous ?? 0)) return;
      Future.delayed(const Duration(milliseconds: 1400), () {
        if (mounted) showReviewSentimentFlow(context);
      });
    });

    ref.listen<int>(selectedTabIndexProvider, (prev, next) {
      if (next == 1 && prev != 1) {
        // User deliberately switched to the map — an unambiguous
        // "I'm looking at the map now" signal.
        _openLocationGate();
        // The trip or day changed while the map was out of sight (the
        // cold-start move to the trip's own day): frame it now.
        if (_framedFor != _frameKey()) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _updateCameraForCurrentDate();
          });
        }
      }
      // Battery: stop GPS + compass whenever the map tab is hidden and
      // restart them on return (see _syncSensorsToTabVisibility).
      _syncSensorsToTabVisibility(next == 1);
    });
    // An area circle was tapped: its card, then what was picked on it.
    ref.listen<MapArea?>(areaTapRequestProvider, (previous, next) {
      if (next == null) return;
      ref.read(areaTapRequestProvider.notifier).state = null;
      unawaited(_openAreaCard(next));
    });

    // A route made on the map: the result card (the reward) sits under the
    // day's stops, out of sight while the sheet is folded. Raise the sheet;
    // the card scrolls itself into view.
    ref.listen<OptimizeResult?>(optimizeResultProvider, (previous, next) {
      if (next == null || identical(next, previous) || next.screen != 'map') {
        return;
      }
      final ctrl = _sheetController;
      if (ctrl == null || !ctrl.isAttached) return;
      if (ctrl.size < 0.5) {
        ctrl.animateTo(
          0.85,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });

    // Location card's map button → collapse the plan sheet and fly to the
    // spot. Listen is safe: the tap happens on this (onstage) screen.
    ref.listen<MapZoomToLocationRequest?>(mapZoomToLocationRequestProvider,
        (prev, next) {
      if (next == null) return;
      ref.read(mapZoomToLocationRequestProvider.notifier).state = null;
      _sheetController?.animateTo(
        TripBottomSheet.collapsedSizeFor(context),
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
      _mapController?.animateCamera(
        CameraUpdate.newCameraPosition(
          CameraPosition(target: next.target, zoom: 16.5),
        ),
      );
    });

    // Leg sheet's "Show on map": collapse the plan sheet, fit the camera
    // to the leg's bounds, and highlight it so the chip appears.
    ref.listen<MapZoomToLegRequest?>(mapZoomToLegRequestProvider, (prev, next) {
      if (next == null) return;
      ref.read(mapZoomToLegRequestProvider.notifier).state = null; // consume
      final polys = ref.read(tripProvider).legPolylines;
      if (next.legIndex < 0 || next.legIndex >= polys.length) return;
      _sheetController?.animateTo(
        TripBottomSheet.collapsedSizeFor(context),
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
      final id = 'leg_${next.legIndex}';
      if (ref.read(tappedPolylineIdProvider) != id) {
        ref.read(mapUIStateProvider.notifier).setTappedPolyline(id);
      }
      _zoomToFitLeg(next.legIndex);
    });

    // A route-leg chip was tapped → open its sheet. The markers live in a
    // FutureProvider with no BuildContext, so the tap arrives as a request
    // that we consume here.
    ref.listen<RouteLegSheetRequest?>(routeLegSheetRequestProvider,
        (prev, next) {
      if (next == null) return;
      ref.read(routeLegSheetRequestProvider.notifier).state = null; // consume
      _legSheetOpen = true;
      if (next.legIndex >= 0) {
        // Frame the leg in the space above the sheet. A selected run of
        // this leg stays selected (and is what gets framed); otherwise the
        // whole leg becomes the selection.
        final tapped = ref.read(tappedPolylineIdProvider);
        final m = RegExp(r'^leg_(\d+)(?:_s(\d+))?$').firstMatch(tapped ?? '');
        int? runIndex;
        if (m != null && int.parse(m.group(1)!) == next.legIndex) {
          runIndex = m.group(2) == null ? null : int.parse(m.group(2)!);
        } else {
          ref
              .read(mapUIStateProvider.notifier)
              .setTappedPolyline('leg_${next.legIndex}');
        }
        _zoomToFitLeg(next.legIndex, runIndex: runIndex);
      }
      showRouteLegSheet(
        context,
        origin: next.origin,
        destination: next.destination,
        distanceLabel: next.distanceLabel,
        durationLabel: next.durationLabel,
        legIndex: next.legIndex,
        mode: next.mode,
        transit: next.transit,
      ).whenComplete(() => _legSheetOpen = false);
    });

    ref.listen<int>(startupPromptsResolvedProvider, (prev, next) {
      if (next != (prev ?? 0)) {
        // MainScreen bumps this at the END of its startup chain, once the
        // consent and tracking prompts have resolved. For a launch that
        // lands on the map, this is the first moment the map is genuinely
        // uncovered.
        _openLocationGate();
      }
    });

    // Trip ready (flow plan step 8): after an Optimize, the trip-ready
    // sheet when every day is in order, or "Almost ready" when one day is
    // left. Decided when the route's free slot comes (after a route comes
    // one thing at a time, flow plan 4.3; a privacy question or the
    // paywall takes the slot, MainScreen._runAfterRoute), by the tracker's
    // own test, so the sheet never contradicts its tracker. Each is shown
    // once per trip; this listener owns the shown flags.
    ref.listen<int>(tripReadyCheckTrigger, (previous, next) {
      if (next <= (previous ?? 0)) return;
      _planCardWaiting = true;
    });
    ref.listen<int>(afterRouteSlotProvider, (previous, next) {
      if (next <= (previous ?? 0) || !_planCardWaiting) return;
      _planCardWaiting = false;
      Future.delayed(const Duration(milliseconds: 300), _showTripReadyMoment);
    });

    // Share-route requests from outside this screen (the bottom-sheet summary
    // button) — capture a live map snapshot for the realistic share image.
    ref.listen<int>(shareRouteMapTrigger, (previous, next) {
      if (next <= (previous ?? 0)) return;
      _shareRouteMapImage();
    });

    // A route card from the trip page's Export. Watched, not listened: the
    // request is made while this screen sits offstage in the tab stack,
    // where listeners don't fire. The check runs after the frame and keeps
    // checking until the day's route is drawn.
    final routeCardDay = ref.watch(routeCardRequestProvider);
    if (routeCardDay != null && routeCardDay != _routeCardDay) {
      _routeCardDay = routeCardDay;
      _routeCardAskedAt = DateTime.now();
      _routeCardTimer?.cancel();
      _routeCardTimer = Timer.periodic(
          const Duration(milliseconds: 400), (_) => _checkRouteCardRequest());
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _checkRouteCardRequest());
    }

    // Auto-frame the map when the user changes the selected date: zoom to
    // fit the day's stops, or fall back to the device location when the
    // day is empty. Date changes are synchronous, so a post-frame callback
    // is enough — pinnedLocations is already correct.
    ref.listen<DateTime>(selectedDateProvider, (previous, next) {
      if (previous == null || previous == next) return;
      // The highlighted leg and its chip were this day's; on another day
      // the same index is a different leg (or none). The focused building
      // belongs to a pin of this day too.
      ref.read(mapUIStateProvider.notifier).clearHighlights();
      ref.read(focusedPlaceProvider.notifier).state = null;
      // All-days mode owns the camera — don't re-frame per selected date.
      if (ref.read(allDaysModeProvider)) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _updateCameraForCurrentDate();
      });
    });

    // Share asked for from the sheet (result card, the day's list).
    ref.listen<int>(mapShareRouteRequestProvider, (previous, next) {
      if (previous != next) unawaited(_shareRouteMapImage());
    });

    // "SHOW DAY 2" follows what the map shows, not only the camera: a new
    // day, a pin filter or a place added or removed re-checks it (a camera
    // move that follows re-checks again when it settles).
    void recheckOffScreen() => WidgetsBinding.instance
        .addPostFrameCallback((_) => unawaited(_updateDayOffScreen()));
    ref.listen<DateTime>(selectedDateProvider, (_, __) => recheckOffScreen());
    ref.listen<bool>(allDaysModeProvider, (_, __) => recheckOffScreen());
    ref.listen<MapPinFilter>(
        mapPinFilterProvider, (_, __) => recheckOffScreen());
    ref.listen<int>(locationsForSelectedDateProvider.select((l) => l.length),
        (_, __) => recheckOffScreen());

    // Entering All-days mode frames the whole trip; leaving it restores the
    // selected day's framing.
    ref.listen<bool>(allDaysModeProvider, (previous, next) {
      if (previous == next) return;
      ref.read(mapUIStateProvider.notifier).clearHighlights();
      _allDaysRoutesFitSig = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (next) {
          _zoomToFitAllDays();
        } else {
          _updateCameraForCurrentDate();
        }
      });
    });

    // Day routes stream in asynchronously after the mode flips on (Directions
    // per day). Re-fit when they FIRST land so long road detours aren't
    // cropped — the initial fit only knew the stop coordinates. Later
    // geometry changes (a place added or removed re-routes its day) do not
    // move the camera: same rule as the single-day listener below.
    ref.listen<AsyncValue<Map<DateTime, List<LatLng>>>>(allDayRoutesProvider,
        (previous, next) {
      final routes = next.valueOrNull;
      if (routes == null || routes.isEmpty) return;
      if (!ref.read(allDaysModeProvider)) return;
      if (_allDaysRoutesFitSig != null) return; // only the first landing
      // Cheap geometry signature: day keys + per-day point counts (+ end
      // points). Recomputes triggered by unrelated state churn produce the
      // SAME geometry from the route cache — those must never move the
      // camera; only routes genuinely (re)landing may.
      final sig = (routes.entries.toList()
            ..sort((a, b) => a.key.compareTo(b.key)))
          .map((e) => '${e.key.toIso8601String()}#${e.value.length}'
              '#${e.value.isEmpty ? '' : '${e.value.first.latitude.toStringAsFixed(5)},${e.value.last.longitude.toStringAsFixed(5)}'}')
          .join('|');
      if (sig == _allDaysRoutesFitSig) return;
      _allDaysRoutesFitSig = sig;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _zoomToFitAllDays();
      });
    });

    // Showing or hiding a day from the legend changes what is on the map —
    // re-frame to the days now shown. (The provider is rebuilt empty when
    // the mode flips; that transition is handled by the listener above.)
    ref.listen<Set<DateTime>>(hiddenTripDaysProvider, (previous, next) {
      if (previous == null ||
          (previous.length == next.length && previous.containsAll(next))) {
        return;
      }
      if (!ref.read(allDaysModeProvider)) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _zoomToFitAllDays();
      });
    });

    // The map trip switched (or was dropped). The locations list refreshes
    // asynchronously via _initSyncListener, so we mark a pending camera
    // move here and execute it once pinnedLocations next emits below —
    // that way we always frame the *new* trip's locations, never the old
    // ones.
    ref.listen<String?>(localActiveTripIdProvider, (previous, next) {
      if (previous == next) return;
      _pendingTripCameraMove = true;
      // All-days mode belongs to the trip it was opened for. On a switch
      // the day chips (its only exit affordance) change or vanish, so drop
      // back to single-day mode rather than stranding the map in a stale
      // overlay.
      ref.read(allDaysModeProvider.notifier).state = false;
    });

    ref.listen<List<LocationModel>>(
      tripProvider.select((s) => s.pinnedLocations),
      (previous, next) {
        // Trip activation / switch / deactivation: gated by the flag
        // set in the localActiveTripIdProvider listener above.
        if (_pendingTripCameraMove) {
          _pendingTripCameraMove = false;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _updateCameraForCurrentDate();
          });
          return;
        }

        // A place added or removed (by this device or by a travel buddy
        // through the sync listener) used to re-frame the whole day here.
        // That yanked the map away from wherever the person was looking —
        // mid-pan, zoomed on a street — every time anyone touched the
        // list. Owner call (2026-10-12): never move the camera for an
        // add or a delete. The change is announced instead: this device's
        // own adds and removals already toast, a buddy's add arrives as
        // the "New stop added" notification. The camera still moves for a
        // trip switch (above), a day change, All-days mode and Optimize.
      },
    );

    // Listen for theme or label visibility changes to update the map style instantly.
    ref.listen<bool>(showPlaceNamesProvider, (_, showLabels) async {
      if (_mapController != null) {
        final themeMode = ref.read(themeProvider);
        final style = await MapWidget.getMapStyle(themeMode, showLabels);
        _mapController!.setMapStyle(style);
      }
    });
    ref.listen<ThemeMode>(themeProvider, (_, themeMode) async {
      if (_mapController != null) {
        final showLabels = ref.read(showPlaceNamesProvider);
        final style = await MapWidget.getMapStyle(themeMode, showLabels);
        _mapController!.setMapStyle(style);
      }
    });

    return Scaffold(
      // Don't reflow the body when the soft keyboard appears — the search
      // results render inside the search-bar overlay and the bottom sheet
      // already handles scroll. Resizing on every keyboard frame caused
      // the visible "page pulls down" jank when the input was focused.
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          // Map — wrapped in a MediaQuery that zeroes viewInsets and
          // viewPadding for THIS subtree only. The google_maps_flutter
          // platform view (GMSMapView/MKMapView on iOS) reads inherited
          // MediaQuery values and shifts its native frame downward when
          // the keyboard opens, which exposes the scaffold background
          // strip at the top of the screen on focus. Other widgets in
          // the Stack (search bar, banners, FAB, bottom sheet) keep the
          // original MediaQuery — the wrap is scoped to just the map so
          // it can't break their own keyboard handling.
          MediaQuery(
            data: MediaQuery.of(context).copyWith(
              viewInsets: EdgeInsets.zero,
              viewPadding: MediaQuery.of(context).padding,
            ),
            // A finger on the map means the framing is the user's now:
            // pulling the sheet up or down must not re-frame it.
            child: Listener(
              onPointerDown: (_) => _fitStillShown = false,
              child: MapWidget(
                onMapCreated: _onMapCreated,
                onMapLongPress: _onMapLongPress,
                onMarkerTap: _onMarkerTapped,
                onCameraIdle: _onCameraIdle,
                bottomPadding: _mapBottomPadding(),
              ),
            ),
          ),

          // Trip Name Overlay - Beautiful header showing active trip
          Positioned(
            top: 50,
            left: 16,
            right: 16,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Consumer(
                  key: _topChromeKey,
                  builder: (context, ref, child) {
                    final activeTripAsync =
                        ref.watch(realtimeActiveTripProvider);

                    return activeTripAsync.when(
                      // A reload (manual refresh, day added, collaborator edit)
                      // re-resolves the SAME trip through an AsyncLoading tick.
                      // Without this the banner dropped out for those frames and
                      // the search bar jumped up and back — the refresh button's
                      // "page reloaded" flash. Keep drawing the previous trip.
                      skipLoadingOnReload: true,
                      data: (activeTrip) {
                        if (activeTrip == null) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const _PickTripPill(),
                              const SizedBox(height: 12),
                              child!,
                            ],
                          );
                        }

                        return Column(
                          children: [
                            // Board App-19: one bar for the day on the
                            // map (tap for the day picker) and the layers
                            // button beside it.
                            _MapDayBar(
                                onLayers: () => _openMapLayers(context),
                                onHideTrip: _hideTripFromMap),
                            const SizedBox(height: 12),
                            child!,
                          ],
                        );
                      },
                      loading: () => child!,
                      error: (_, __) => child!,
                    );
                  },
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // "Add a place" (flow plan 4.3): a search bar that
                          // opens the add sheet instead of focusing an inline
                          // TextField, which caused keyboard-driven layout
                          // shifts on this screen (the map "pulled down" on
                          // focus). Next to it the visible Nearby button; the
                          // long hold on the map stays as its shortcut.
                          Expanded(
                            child: _MapAddBar(
                              onTap: () => showAddPlaceSheet(
                                context,
                                trip: ref
                                    .read(realtimeActiveTripProvider)
                                    .valueOrNull,
                                day: ref.read(selectedDateProvider),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          _MapNearbyButton(onTap: _openNearbyHere),
                        ],
                      ),
                      // Under the search bar: the refresh icon (right) keeps
                      // its column; the tag
                      // legend overlays it on the left. A Stack so the legend
                      // starts right under the search bar without pushing the
                      // two down, and stays out of the measured chrome height
                      // (it has no background, pins may pass behind it).
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          const Column(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              // The refresh moved into the layers sheet;
                              // this keeps the legend's slot (and its tap
                              // area) where it was.
                              SizedBox(height: 58, width: double.infinity),
                            ],
                          ),
                          // Entire-trip mode: the day colour key takes the
                          // same slot (each legend hides in the other's
                          // mode) and doubles as the per-day show/hide.
                          // NOT Positioned: a Positioned child paints past
                          // its parent but can't be tapped there, which left
                          // every row below the chip/refresh column dead.
                          // In flow, the Stack — and the measured chrome —
                          // grow to contain it, so the day fit also keeps
                          // pins from hiding behind an interactive legend.
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Hide visited / Showing to visit (flow A):
                              // under the add bar, inside the slot kept
                              // for it, so it never pushes the bar down.
                              _PinFilterBar(onChanged: _zoomToFitTrip),
                              // "Showing the places you didn't visit":
                              // the preview's one line of explanation.
                              const UnvisitedPreviewBanner(),
                              const DayLegend(),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                // Toasts shown on the map hang here, under the bars,
                // never on them (Sam, 2026-12-18).
                const ToastAnchor(),
              ],
            ),
          ),

          // Floating Action Buttons for Map Controls — flips to a
          // horizontal row when the search bar is focused so it doesn't
          // crowd the search results column. Direction is driven by the
          // focus ValueNotifier (so only this subtree rebuilds), and the
          // bounding-box change is smoothed with AnimatedSize.
          //
          // Positioned is INSIDE the ValueListenableBuilder so both the
          // bottom offset and the FAB axis can react to focus together:
          //   • Vertical (default): 16px gap above the collapsed sheet.
          //   • Horizontal (focused): the row drops well below the sheet
          //     top so it visibly hugs the sheet rather than floating
          //     high above it.
          //
          // Position is anchored against `View.physicalSize` — the OS-
          // reported screen size in logical pixels — instead of
          // `MediaQuery.size.height` so the FAB doesn't shift with
          // keyboard events. The search bar pushes a separate screen
          // now, so there is no inline keyboard event on this screen
          // to begin with — but anchoring against physicalSize keeps
          // the position correct even if something else (Android
          // adjustResize, system UI change) ever does shrink the
          // logical screen height.
          Builder(
            builder: (context) {
              final view = View.of(context);
              final screenH = view.physicalSize.height / view.devicePixelRatio;
              // Anchored on the sheet's real top edge, plus a clear gap,
              // riding down with it when it is pulled below its strip.
              return AnimatedBuilder(
                animation:
                    _sheetController ?? const AlwaysStoppedAnimation(0.0),
                builder: (context, column) => Positioned(
                  bottom: screenH * _sheetFloorFraction() + 28,
                  right: 16,
                  child: column!,
                ),
                child: AnimatedBuilder(
                  // Fade the FAB column as the plan sheet expands over its
                  // zone — half-visible buttons ghosting through the glass
                  // read as tappable (the confusion that briefly sent this
                  // sheet chasing a globe background). Fully gone by 0.5
                  // extent; IgnorePointer so invisible buttons can't be hit.
                  animation:
                      _sheetController ?? const AlwaysStoppedAnimation(0.0),
                  builder: (context, child) {
                    final extent = (_sheetController?.isAttached ?? false)
                        ? _sheetController!.size
                        : 0.15;
                    final covered = ((extent - 0.30) / 0.20).clamp(0.0, 1.0);
                    return IgnorePointer(
                      ignoring: covered > 0.95,
                      child: Opacity(opacity: 1.0 - covered, child: child),
                    );
                  },
                  child: AnimatedSize(
                    duration: const Duration(milliseconds: 250),
                    curve: Curves.easeInOut,
                    alignment: Alignment.bottomRight,
                    child: Consumer(
                      builder: (context, ref, _) {
                        final hasSelectedDayRoute = ref.watch(tripProvider
                            .select((s) => s.optimizedRoute.isNotEmpty));
                        final isGenerating =
                            ref.watch(isGeneratingRouteProvider);
                        final isPreview = ref.watch(
                            tripProvider.select((s) => s.isRoutePreview));

                        // Board App-19: only "my location" on the map;
                        // fit, share, refresh and clearing the day's
                        // route live in the layers sheet. A route from
                        // a place's sheet (a preview) keeps its Clear
                        // route here: it is the way back to the day.
                        final fabs = <Widget>[
                          // My location, and beside it "SHOW DAY 2" while
                          // part of the day is off screen (flow A).
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_dayOffScreen) ...[
                                _ShowDayButton(onTap: () {
                                  _zoomToFitTrip();
                                }),
                                const SizedBox(width: 8),
                              ],
                              LinesSquareButton(
                                key: const ValueKey('map-my-location'),
                                icon: Icons.my_location,
                                tooltip: 'My location',
                                onTap: _goToCurrentLocation,
                              ),
                            ],
                          ),
                          if (isPreview && hasSelectedDayRoute && !isGenerating)
                            ClearRouteButton(
                              onPressed: () {
                                AnalyticsService.instance
                                    .routeCleared(preview: isPreview);
                                ref
                                    .read(tripProvider.notifier)
                                    .clearRouteByUser();
                              },
                            ),
                        ];

                        // Always vertical now — the inline search bar
                        // (which previously flipped this to horizontal on
                        // focus) is gone, replaced by a button that pushes
                        // a separate screen.
                        const gap = SizedBox(height: 12);
                        final children = <Widget>[];
                        for (var i = 0; i < fabs.length; i++) {
                          if (i > 0) children.add(gap);
                          children.add(fabs[i]);
                        }

                        // Right-aligned: the round buttons share one
                        // width, the labelled Clear route pill is wider.
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: children,
                        );
                      },
                    ),
                  ),
                ),
              );
            },
          ),

          // Trip bottom sheet. (The Listener that previously wrapped
          // this sheet to dismiss the inline search keyboard is gone —
          // search now lives on its own pushed screen, so there's no
          // FocusNode on this screen to unfocus.)
          TripBottomSheet(
            sheetController: _sheetController,
            onUserSettle: _onSheetSettledByUser,
            onLocationTap: _zoomToLocation,
            // onGoToCurrentLocation is now handled by the FAB
            // onZoomToFitTrip is now handled by the FAB
            highlightedLocationIndex: _highlightedLocationIndex,
          ),

          // Loading overlay — covers the map during the initial data sync so
          // the user never sees the blink that occurs while marker bitmaps are
          // being generated for the first time.  The overlay fades out once:
          //   1. performInitialLocationSync() has completed (remote data written
          //      to Hive), AND
          //   2. cachedMarkerBitmapsProvider has finished its async bitmap
          //      generation (the expensive part that would cause the blink).
          Consumer(
            builder: (context, ref, _) {
              final syncDone = ref.watch(initialSyncCompleteProvider);
              final markersAsync = ref.watch(cachedMarkerBitmapsProvider);
              // Ready when sync is done AND the first set of bitmaps is computed.
              // Keeping both conditions prevents the overlay from dismissing
              // prematurely while bitmap generation is still in flight.
              final isReady = syncDone && markersAsync.hasValue;
              // The faded-out overlay stays mounted (AnimatedOpacity keeps
              // its child), and its indeterminate spinner used to keep
              // ticking every vsync behind opacity 0 — dirtying the tree and
              // re-rendering the whole map tab (six blur layers over the
              // platform view) at 30-60 fps forever, on EVERY tab since an
              // IndexedStack doesn't mute offstage tickers. Measured on the
              // simulator: ~45 fps / 50% CPU idle → 0 fps once the spinner
              // leaves the tree. (Do NOT wrap this in TickerMode — that also
              // mutes the fade itself, and the overlay never dismisses.)
              return AnimatedOpacity(
                opacity: isReady ? 0.0 : 1.0,
                duration: const Duration(milliseconds: 500),
                child: IgnorePointer(
                  ignoring: isReady,
                  child: _buildLoadingOverlay(context, spinning: !isReady),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  /// [spinning] false removes the indeterminate spinner from the tree (its
  /// ticker is disposed) — the overlay is fading out at that point, so the
  /// missing spinner is invisible, and nothing keeps scheduling frames.
  Widget _buildLoadingOverlay(BuildContext context, {required bool spinning}) {
    return Container(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: SafeArea(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 80,
                height: 80,
                decoration: BoxDecoration(
                  color: Theme.of(context)
                      .colorScheme
                      .primary
                      .withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(22),
                ),
                child: Icon(
                  Icons.map_outlined,
                  size: 40,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
              const SizedBox(height: 24),
              Text(
                'Loading your locations...',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: 24,
                height: 24,
                child: spinning
                    ? CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: Theme.of(context).colorScheme.primary,
                      )
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Manual "pull everything again" for when realtime missed something:
  /// the same work the app does at start — remote locations into the Hive
  /// cache (the repository skips Supabase for guests on its own) plus a
  /// trips/shared-trips refetch (guests re-read the local store).
  /// The layers button: "On the map" holds only what the map shows (areas
  /// with their distance, place names) and a quiet Refresh (flow A, Sam
  /// 2026-12-16). The day's actions moved to where they are needed: Hide
  /// visited on the map ([_PinFilterBar]), Show day by My location, Share
  /// on the Optimize result card and the day's list, another trip in the
  /// day bar's picker, Clear route on the leg box and the result card.
  Future<void> _openMapLayers(BuildContext context) async {
    final String view;
    if (ref.read(allDaysModeProvider)) {
      view = 'ALL DAYS';
    } else {
      final trip = ref.read(realtimeActiveTripProvider).valueOrNull;
      final locations = ref.read(tripProvider).pinnedLocations;
      final days = contiguousTripDates([
        trip?.startDate,
        trip?.endDate,
        for (final loc in locations) ...[
          loc.scheduledDate,
          loc.scheduledEndDate
        ],
      ]);
      final selected = dayKey(ref.read(selectedDateProvider));
      final i = days.indexWhere((d) => d.isAtSameMomentAs(selected));
      view = i >= 0 ? 'DAY ${i + 1}' : '';
    }
    final choice = await showMapLayersSheet(context,
        eyebrow: view.isEmpty ? 'MAP' : 'MAP · $view');
    if (choice == 'refresh' && mounted) await _manualRefresh();
  }

  Future<void> _manualRefresh() async {
    if (_isManualRefreshing) return;
    setState(() => _isManualRefreshing = true);
    try {
      final repository = ref.read(locationRepositoryProvider);
      // Re-arm realtime first: a channel that died while the app was in the
      // background comes back here, so the refresh fixes "no live updates"
      // as well as stale data.
      repository.subscribeToRealtimeChanges();
      // Re-read the clock so the pins' opening-hours status is as of now.
      ref.read(pinClockProvider.notifier).state = DateTime.now();
      final results = await Future.wait<Object?>([
        performInitialLocationSync(repository),
        // Floor so the spinner reads as action, not flicker.
        Future.delayed(const Duration(milliseconds: 600)),
      ]);
      ref.invalidate(userTripsProvider);
      ref.invalidate(sharedTripsProvider);
      if (!mounted) return;
      // Be honest: the fetch failing used to be swallowed and still toast
      // "up to date" — with a member's deleted stop still on the map.
      if (results.first != true) {
        AppToast.error(context,
            'Couldn\'t reach the server — showing what\'s on this device.');
        return;
      }
      AppToast.success(context, 'Everything is up to date');
    } catch (e) {
      debugPrint('Manual refresh failed: $e');
      if (mounted) {
        AppToast.error(
            context, 'Refresh failed. Please check your connection.');
      }
    } finally {
      if (mounted) setState(() => _isManualRefreshing = false);
    }
  }

  Future<void> _goToCurrentLocation() async {
    // Explicit user action on the map — the OS prompt is legitimate here
    // even if the startup gate never opened (e.g. user raced past it).
    LocationService.promptsAllowed = true;
    // Try to get current location from state first
    LatLng? currentLocation = ref.read(tripProvider).currentLocation;

    // If location isn't available in the state, try to fetch it again.
    if (currentLocation == null) {
      try {
        // Check if location services are enabled first
        final serviceEnabled = await LocationService.isLocationServiceEnabled();
        if (!serviceEnabled) {
          if (!mounted) return;
          final shouldOpenSettings = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Location Services Disabled'),
              content: const Text(
                'Location services are turned off on your device. Please enable them in Settings to use this feature.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: const Text('Open Settings'),
                ),
              ],
            ),
          );

          if (shouldOpenSettings == true) {
            // On iOS, this opens Location Services settings
            await LocationService.openLocationSettings();
          }
          return;
        }

        currentLocation = await LocationService.getCurrentLocation();
        if (currentLocation != null) {
          ref
              .read(tripProvider.notifier)
              .updateCurrentLocation(currentLocation);
        } else {
          // Location service returned null (likely permission denied)
          if (!mounted) return;
          AppToast.warning(
            context,
            'Location permission denied. Please enable it to use this feature.',
          );
          return;
        }
      } catch (e) {
        debugPrint("Failed to get current location on demand: $e");
        if (!mounted) return;
        AppToast.error(
            context, 'Failed to get your location. Please try again.');
        return;
      }
    }

    // The button proves location is usable right now; if the sensors are
    // off (first fix failed earlier, permission granted later) this is
    // the moment to start them, so the dot follows from here on.
    if (!_isTrackingLocation && mounted) _startLocationTracking();

    if (_mapController != null && mounted) {
      _mapController?.animateCamera(
        CameraUpdate.newCameraPosition(
            CameraPosition(target: currentLocation, zoom: 16.0)),
      ); // Uses theme colors

      // Collapse the bottom sheet to show more of the map
      _sheetController?.animateTo(
        TripBottomSheet.collapsedSizeFor(context), // the sheet's floor
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );

      // Clear highlighting
      setState(() {
        _highlightedLocationIndex = null;
      });
      ref.read(mapUIStateProvider.notifier).clearHighlights();
    } else if (mounted) {
      AppToast.warning(
        context,
        'Current location is not available. Please enable location services.',
      );
    }
  }

  /// Automatic camera reframe called when the selected date changes or the
  /// active trip is swapped/deactivated. Picks the natural framing for the
  /// new context:
  ///   • Day has stops → [_zoomToFitTrip] (also honors the
  ///     "include current location in fit" setting).
  ///   • Day is empty → recenter on the device's known [currentLocation].
  ///
  /// Stays silent if the map isn't ready or the device location is unknown:
  /// this is a background camera move, so it must never pop a permission
  /// dialog or snackbar the way the manual "My location" FAB does.
  void _updateCameraForCurrentDate() {
    if (_mapController == null) return;
    _framedFor = _frameKey();
    final locations = ref.read(locationsForSelectedDateProvider);
    if (locations.isNotEmpty) {
      _zoomToFitTrip();
      return;
    }
    final current = ref.read(tripProvider).currentLocation;
    if (current == null) return;
    _mapController!.animateCamera(
      CameraUpdate.newCameraPosition(
        CameraPosition(target: current, zoom: 16.0),
      ),
    );
  }

  /// Resolves and caches the country of the device's [location] so
  /// [_zoomToFitTrip] can compare it against the active trip's country without
  /// an async hop. Re-geocodes only after ~5km of movement (country
  /// granularity), so it costs at most one network call per meaningful move.
  Future<void> _resolveCurrentLocationCountry(LatLng location) async {
    final last = _currentLocationCountryFor;
    if (last != null &&
        _currentLocationCountry != null &&
        _metersBetween(last, location) < 5000) {
      return; // still near the last resolve — reuse the cached country
    }
    final country = await LocationService.getCountryCodeForLocation(location);
    if (!mounted || country == null) return;
    _currentLocationCountry = country;
    _currentLocationCountryFor = location;
  }

  double _metersBetween(LatLng a, LatLng b) {
    const earthRadius = 6371000.0; // meters
    final dLat = (b.latitude - a.latitude) * math.pi / 180.0;
    final dLng = (b.longitude - a.longitude) * math.pi / 180.0;
    final lat1 = a.latitude * math.pi / 180.0;
    final lat2 = b.latitude * math.pi / 180.0;
    final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1) *
            math.cos(lat2) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return 2 * earthRadius * math.asin(math.min(1.0, math.sqrt(h)));
  }

  void _zoomToFitTrip() {
    if (_mapController == null) return;

    // In All-days mode the whole trip is on screen, so every "fit the route"
    // request (FAB, optimize flow, share) means "fit every day", not the
    // selected date.
    if (ref.read(allDaysModeProvider)) {
      _zoomToFitAllDays();
      return;
    }

    // The unvisited preview: frame the leftovers alone — no route, no pin
    // filter, no device position (the trip is over; the phone may be home).
    if (ref.read(unvisitedPreviewActiveProvider)) {
      final leftovers = ref.read(mapLocationsForSelectedDateProvider);
      if (leftovers.isEmpty) return;
      _fitPointsInWindow(
        [for (final l in leftovers) l.coordinates],
        _browsingFitWindow(),
      );
      return;
    }

    // The day fit frames exactly what the pin filter shows: All → every
    // stop on the day, Active / Skipped / Done → just those. The filter bar
    // never leaves a filter that would hide everything (it snaps back to
    // All), but guard anyway so a fit can never frame nothing.
    final allOnDate = ref.read(locationsForSelectedDateProvider);
    final filter = ref.read(mapPinFilterProvider);
    final shown = allOnDate
        .where((l) =>
            pinMatchesFilter(filter, isSkipped: l.isSkipped, isDone: l.isDone))
        .toList();
    final locations = shown.isEmpty ? allOnDate : shown;
    final shownIds = {for (final l in locations) l.id};
    final excludedIds = <String>{
      for (final l in allOnDate)
        if (!shownIds.contains(l.id)) l.id,
    };
    final includeCurrent = ref.read(includeCurrentInFitProvider);
    final currentLocation = ref.read(tripProvider).currentLocation;

    // Keep the current-location country fresh (cheap after the first resolve)
    // so the cross-country check has an answer on the next fit even if the
    // device has since moved.
    if (currentLocation != null) {
      _resolveCurrentLocationCountry(currentLocation);
    }

    // If the device is in a different country than the active trip, never fold
    // the current location into the bounds — a trip in Japan shouldn't zoom out
    // to a phone in Cambodia. This OVERRIDES the "include current location"
    // preference, which only makes sense within a single country.
    final tripCountry =
        ref.read(realtimeActiveTripProvider).valueOrNull?.countryCode;
    final currentCountry = _currentLocationCountry;
    final bool crossCountry;
    if (tripCountry != null) {
      crossCountry = currentCountry != null &&
          tripCountry.toUpperCase() != currentCountry.toUpperCase();
    } else {
      // No trip country (anonymous session, or a trip with no country tagged):
      // the country comparison has nothing to compare against, so fall back to
      // proximity — a device implausibly far from every stop is in a different
      // region and must not be folded into the bounds (e.g. a phone in Cambodia
      // framing the Lisbon sample trip).
      crossCountry = currentLocation != null &&
          locations.isNotEmpty &&
          minMetersToAny(currentLocation, locations.map((l) => l.coordinates)) >
              kForeignFallbackMeters;
    }

    if (crossCountry) {
      // Announce it once — but only when the preference would otherwise have
      // included the location and there are stops to frame. Deduped so
      // background / repeated fits don't spam the toast.
      if (includeCurrent && currentLocation != null && locations.isNotEmpty) {
        final key =
            tripCountry != null ? '$tripCountry>$currentCountry' : 'far';
        if (_crossCountryFitNoticeKey != key) {
          _crossCountryFitNoticeKey = key;
          final where = tripCountry != null
              ? (findCountryByCode(tripCountry)?.name ?? "the trip's country")
              : null;
          AppToast.info(
            context,
            where != null
                ? "You're not in $where right now, so your current location "
                    "isn't included in the map view."
                : "Your current location is far from your stops, so it isn't "
                    "included in the map view.",
          );
        }
      }
    } else {
      // Countries match (or one is unknown, or in range) — let a later
      // mismatch re-notify.
      _crossCountryFitNoticeKey = null;
    }

    final currentForFit =
        (includeCurrent && !crossCountry) ? currentLocation : null;

    // Build the points list before the small-list short-circuit so the
    // current-location preference also takes effect when there's only 0–1
    // stops on the date.
    final points = <LatLng>[
      ...locations.map((loc) => loc.coordinates),
      if (currentForFit != null) currentForFit,
    ];

    if (points.length < 2) {
      if (points.isNotEmpty) {
        _zoomToLocation(points.first);
      }
      return;
    }

    // Same leading-vector framing as the share capture, constrained to the
    // BROWSING window (below the search bar, above the collapsed sheet).
    // Route geometry rides in the extents so the drawn road never clips —
    // except legs touching an excluded (done/skipped) stop, which would drag
    // the frame right back to the pin the filter just dropped.
    final tripState = ref.read(tripProvider);
    final legDetails = tripState.legDetails;
    final legPoints = <LatLng>[
      for (var i = 0; i < tripState.legPolylines.length; i++)
        if (excludedIds.isEmpty ||
            i >= legDetails.length ||
            (!excludedIds.contains(legDetails[i]['fromId']) &&
                !excludedIds.contains(legDetails[i]['toId'])))
          ...tripState.legPolylines[i],
    ];
    _fitPointsLeadingVector(
      orientStops: locations.map((l) => l.coordinates).toList(),
      extents: [...points, ...legPoints],
      window: _browsingFitWindow(),
      instant: false,
    );
  }

  /// Fits every day of the active trip at once: all stops plus every day's
  /// route geometry (so a long detour on any day stays in frame). Used by
  /// All-days mode for the fit FAB, the mode-entry zoom, and the share
  /// capture. The device location is deliberately excluded — the whole-trip
  /// overview frames the trip, not the viewer.
  void _zoomToFitAllDays() {
    if (_mapController == null) return;

    // Only the days the legend shows — a hidden day must not stretch the
    // frame (its route geometry stays cached, just not framed).
    final stopsByDay = ref.read(visibleAllDayStopsProvider);
    final allRoutes = ref.read(allDayRoutesProvider).valueOrNull ?? const {};
    final routes = {
      for (final e in allRoutes.entries)
        if (stopsByDay.containsKey(e.key)) e.key: e.value,
    };

    // Same rule as the day fit: frame what the pin filter shows. Route
    // geometry rides along only under All — a filtered view's routes still
    // run through the hidden pins and would drag the frame back to them.
    final filter = ref.read(mapPinFilterProvider);
    final allStops = <LocationModel>[
      for (final dayStops in stopsByDay.values) ...dayStops,
    ];
    final shownStops = allStops
        .where((l) =>
            pinMatchesFilter(filter, isSkipped: l.isSkipped, isDone: l.isDone))
        .toList();
    final framed = shownStops.isEmpty ? allStops : shownStops;
    final stops = <LatLng>[for (final loc in framed) loc.coordinates];
    final points = <LatLng>[
      ...stops,
      if (filter == MapPinFilter.all)
        for (final route in routes.values) ...route,
    ];

    if (points.length < 2) {
      if (points.isNotEmpty) {
        _zoomToLocation(points.first);
      }
      return;
    }

    _fitPointsLeadingVector(
      orientStops: stops,
      extents: points,
      window: _browsingFitWindow(),
      instant: false,
    );
  }

  /// Share-capture framing. Unlike the browsing fits, this ignores every
  /// piece of on-screen chrome — `takeSnapshot()` returns only the map
  /// layer, so content "under" the search bar or FABs is fully visible in
  /// the capture. What DOES matter is the share card's cover-crop: the
  /// snapshot is center-cropped to the chosen format's portrait canvas
  /// ([cardAspect] = width:height, 9:16 story or 4:5 post), so all points
  /// (stops + full route geometry, all days in All-days mode) are fitted
  /// into that central vertical window with only a slim margin — far-flung
  /// stops fill the tall card instead of huddling in a padded corner.
  void _zoomToFitForShare(double cardAspect) {
    if (_mapController == null) return;

    // Stops drive the ORIENTATION (the "leading vector" is fitted through
    // the plotted locations); stops + route geometry drive the EXTENTS so
    // no road bulge gets cropped.
    final List<LatLng> stops;
    final List<LatLng> points;
    if (ref.read(allDaysModeProvider)) {
      // Frame what the legend shows — the card carries the same legend.
      final stopsByDay = ref.read(visibleAllDayStopsProvider);
      final allRoutes = ref.read(allDayRoutesProvider).valueOrNull ?? const {};
      final routes = {
        for (final e in allRoutes.entries)
          if (stopsByDay.containsKey(e.key)) e.key: e.value,
      };
      stops = <LatLng>[
        for (final dayStops in stopsByDay.values)
          for (final loc in dayStops) loc.coordinates,
      ];
      points = <LatLng>[
        ...stops,
        for (final route in routes.values) ...route,
      ];
    } else {
      final tripState = ref.read(tripProvider);
      stops = ref
          .read(locationsForSelectedDateProvider)
          .map((loc) => loc.coordinates)
          .toList();
      points = <LatLng>[
        ...stops,
        for (final leg in tripState.legPolylines) ...leg,
      ];
    }

    if (stops.length < 2 || points.length < 2) {
      // Nothing meaningful to frame tightly — fall back to the normal fit.
      _zoomToFitTrip();
      return;
    }

    _fitPointsLeadingVector(
      orientStops: stops,
      extents: points,
      window: _shareCropWindow(cardAspect),
      // moveCamera (NOT animate): an animated sweep could still be
      // mid-flight when the snapshot fires — the "locations cut off"
      // failure mode.
      instant: true,
    );
  }

  /// Small pre-share chooser: which destination shape to render. Tapping a
  /// row opens the OS share sheet — on iOS that sheet natively contains
  /// "Save Image" (it appears now that NSPhotoLibraryAddUsageDescription is
  /// declared; iOS hides the action without it). Android's system sheet
  /// can't host custom actions, so ONLY there each row keeps a download
  /// button that saves the card straight to the gallery. Returns null when
  /// dismissed.
  /// The ✕ on the day bar: the map shows no trip (the places saved
  /// without one), with Undo to put the trip and its day back. Lives here,
  /// not in the bar: the bar is gone once the trip is.
  Future<void> _hideTripFromMap() async {
    final trip = ref.read(realtimeActiveTripProvider).valueOrNull;
    if (trip == null) return;
    final day = ref.read(selectedDateProvider);
    AppHaptics.tick();
    await showNoTripOnMap(ref);
    if (!mounted) return;
    AppToast.info(
      context,
      '${trip.name.trim()} is off the map.',
      actionLabel: 'Undo',
      onAction: () {
        if (!mounted) return;
        openTripOnMap(ref, trip, source: 'undo_hide_trip', day: day);
      },
    );
  }

  Future<({ShareCardFormat format, bool save, bool asIs})?>
      _pickShareFormat() async {
    final androidSaveButton = defaultTargetPlatform == TargetPlatform.android;
    // Lines: the eyebrow names what is shared, one row per shape.
    final allDays = ref.read(allDaysModeProvider);
    final String eyebrow;
    if (allDays) {
      eyebrow = 'All days';
    } else {
      final day = ref.read(selectedDateProvider);
      final axis = ref.read(activeTripDayAxisProvider);
      final i = axis.indexWhere((d) => DateUtils.isSameDay(d, day));
      eyebrow = i >= 0 ? 'Day ${i + 1}' : 'This day';
    }
    final picked = await showLinesSheet<(_ShareShape, bool)>(
      context,
      eyebrow: eyebrow,
      title: 'Share the route',
      titleSize: 30,
      builder: (ctx) {
        final p = LinesPalette.of(ctx);
        Widget row(
            _ShareShape shape, IconData icon, String title, String subtitle) {
          return InkWell(
            key: Key('share-shape-${shape.name}'),
            onTap: () {
              AppHaptics.tick();
              Navigator.of(ctx).pop((shape, false));
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 64),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  children: [
                    Icon(icon, size: 22, color: p.ink),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(title.toUpperCase(),
                              style: LinesType.heading(p.ink, size: 19)),
                          Text(subtitle,
                              style: LinesType.body(p.quiet, size: 13)
                                  .copyWith(height: 18 / 13)),
                        ],
                      ),
                    ),
                    // Android's share sheet has no "Save image", so the
                    // row keeps its own.
                    if (androidSaveButton)
                      IconButton(
                        key: Key('share-save-${shape.name}'),
                        icon: Icon(Icons.download_rounded, color: p.ink),
                        tooltip: 'Save to gallery',
                        onPressed: () => Navigator.of(ctx).pop((shape, true)),
                      )
                    else
                      Icon(Icons.chevron_right_rounded,
                          size: 22, color: p.quiet),
                  ],
                ),
              ),
            ),
          );
        }

        final rule = Divider(height: 1, thickness: 1, color: p.rule);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            rule,
            row(
                _ShareShape.story,
                Icons.smartphone_rounded,
                'Story',
                'Full screen, 9:16. For Instagram and Facebook Stories '
                    'and WhatsApp status.'),
            rule,
            row(_ShareShape.post, Icons.grid_on_rounded, 'Post',
                '4:5. Fits an Instagram or Facebook post without cropping.'),
            rule,
            // As framed: no auto zoom, the map exactly as it is now.
            row(_ShareShape.screenshot, Icons.crop_free_rounded, 'Screenshot',
                'The map exactly as you framed it.'),
            rule,
          ],
        );
      },
    );
    if (picked == null) return null;
    final (shape, save) = picked;
    return switch (shape) {
      _ShareShape.story => (
          format: ShareCardFormat.story,
          save: save,
          asIs: false
        ),
      _ShareShape.post => (
          format: ShareCardFormat.post,
          save: save,
          asIs: false
        ),
      _ShareShape.screenshot => (
          format: ShareCardFormat.story,
          save: save,
          asIs: true
        ),
    };
  }

  /// The on-screen region fitted content should occupy while BROWSING:
  /// below the top overlay (trip banner, pin filter bar and search bar),
  /// above the collapsed trip sheet, clear of the FAB
  /// column — and inset for the pin BITMAP, not just the coordinate: the
  /// pin is anchored on its tip, so a point framed exactly on the window's
  /// top edge would still draw its head under the chrome, and one on the
  /// bottom edge would hang its name under the sheet.
  /// Bottom edge of the top overlay (banner, filter bar, search field) in
  /// screen pixels — measured as laid out, since its height changes with
  /// the trip banner, the filter bar (hidden when the day is empty) and the
  /// Pro status. The constants are only a pre-layout fallback.
  double _topChromeBottom() {
    final chrome = _topChromeKey.currentContext?.findRenderObject();
    if (chrome is RenderBox && chrome.hasSize) {
      return chrome.localToGlobal(Offset.zero).dy + chrome.size.height;
    }
    final hasActiveTrip =
        ref.read(realtimeActiveTripProvider).valueOrNull != null;
    const topMargin = 50.0;
    final bannerH = hasActiveTrip ? 72.0 + 12.0 : 44.0 + 12.0;
    const filterBarH = 46.0;
    const searchBarHeight = 60.0;
    return MediaQuery.of(context).padding.top +
        topMargin +
        bannerH +
        filterBarH +
        searchBarHeight;
  }

  /// Where the sheet's top edge rests, as a fraction of the screen: the
  /// lowest rest (just the day's title bar) or the day's strip. A sheet
  /// pulled up over the map still counts as the strip, the height it
  /// drops back to.
  /// The map's bottom padding, in logical px: the height of the rest the
  /// sheet sits at (the low rest or the middle one; higher rests keep the
  /// middle one), so Google's logo shows just above the sheet (Google
  /// requires it visible). The camera's centre is the middle of the map
  /// above it ([_cameraCentreY]). Null until first changed: the middle rest.
  double? _mapPadBottom;
  Timer? _padTimer;

  double _mapBottomPadding() =>
      _mapPadBottom ??
      _padForSheetSize(TripBottomSheet.collapsedSizeFor(context));

  /// The padding for a sheet at [size] (a fraction of the screen).
  double _padForSheetSize(double size) {
    final h = MediaQuery.sizeOf(context).height;
    final peek = TripBottomSheet.peekSizeFor(context);
    final collapsed = TripBottomSheet.collapsedSizeFor(context);
    final rest = size < (peek + collapsed) / 2 ? peek : collapsed;
    return (h * rest).roundToDouble();
  }

  /// The sheet moved (by a finger or by code): once it has been still for a
  /// moment, move the padding to its rest.
  void _onSheetSizeForPadding() {
    _padTimer?.cancel();
    _padTimer = Timer(const Duration(milliseconds: 150), () {
      if (mounted) _applyMapPadding(keepView: true);
    });
  }

  /// Sets the padding for where the sheet now rests. A padding change moves
  /// the camera's centre, so with [keepView] the camera is scrolled by the
  /// same amount and what the map shows stays where it was.
  void _applyMapPadding({required bool keepView}) {
    final ctrl = _sheetController;
    if (ctrl == null || !ctrl.isAttached) return;
    final old = _mapBottomPadding();
    final next = _padForSheetSize(ctrl.size);
    if ((next - old).abs() < 1) return;
    setState(() => _mapPadBottom = next);
    if (keepView) {
      _mapController?.moveCamera(CameraUpdate.scrollBy(0, -(next - old) / 2));
    }
  }

  /// Screen y of the camera's target: the middle of the padded map.
  double _cameraCentreY(Size size) => (size.height - _mapBottomPadding()) / 2;

  double _sheetFloorFraction() {
    final collapsed = TripBottomSheet.collapsedSizeFor(context);
    final ctrl = _sheetController;
    if (ctrl == null || !ctrl.isAttached) return collapsed;
    return math.min(ctrl.size, collapsed);
  }

  /// The last fit made for the browsing window, so it can be made again
  /// when the sheet's resting height changes the window.
  ({
    List<LatLng> orientStops,
    List<LatLng> extents,
    double zoom
  })? _lastBrowsingFit;

  /// False once a finger has touched the map after that fit.
  bool _fitStillShown = false;

  /// The sheet came to rest after a drag or a handle tap: if the map still
  /// shows the last fit, fit the same stops into the room the map has now
  /// (more when the sheet went down, less when it came back up).
  Future<void> _onSheetSettledByUser(double size) async {
    _padTimer?.cancel();
    final fit = _lastBrowsingFit;
    final controller = _mapController;
    if (size >= 0.5 || fit == null || !_fitStillShown || controller == null) {
      _applyMapPadding(keepView: true);
      return; // pulled up over the map, or nothing of ours to re-frame
    }
    // A camera move made by code since (a place's map button, my location)
    // changed the zoom: that framing is not ours to undo.
    final zoom = await controller.getZoomLevel();
    if (!mounted) return;
    if ((zoom - fit.zoom).abs() > 0.05) {
      _applyMapPadding(keepView: true);
      return;
    }
    // The re-fit below places the camera for the new padding itself.
    _applyMapPadding(keepView: false);
    _fitPointsLeadingVector(
      orientStops: fit.orientStops,
      extents: fit.extents,
      window: _browsingFitWindow(),
      instant: false,
    );
  }

  Rect _browsingFitWindow() {
    final size = MediaQuery.of(context).size;
    const buffer = 20.0;

    final chromeBottom = _topChromeBottom();
    final top = chromeBottom + buffer + MarkerUtils.pinAboveAnchorPx;
    // The sheet's top edge is exactly collapsedSize of the screen up from the
    // bottom — use the sheet's own constant (a stale hardcoded fraction here
    // is why fitted stops used to hide behind it), plus a slightly larger
    // buffer so pins never kiss the sheet's rounded corner, plus the room
    // the pin's name label needs under the point.
    final bottom = size.height -
        (size.height * _sheetFloorFraction() + buffer + 8.0) -
        MarkerUtils.pinBelowAnchorPx;
    const left = 16.0 + buffer;
    final right = size.width - (40.0 + 16.0 + 40.0); // FAB + margin + buffer
    return Rect.fromLTRB(
        left, top, math.max(right, left + 1), math.max(bottom, top + 1));
  }

  /// The centered window (of [cardAspect] = width:height, e.g. 9:16 story or
  /// 4:5 post) the share card keeps after cover-cropping the snapshot, inset
  /// by a slim margin. Chrome is irrelevant here — the snapshot is the raw
  /// map layer.
  Rect _shareCropWindow(double cardAspect) {
    final size = MediaQuery.of(context).size;
    double cropW = size.width;
    double cropH = size.height;
    if (size.width / size.height < cardAspect) {
      // Screen taller/narrower than 9:16 (every modern phone) → the card
      // keeps full width and crops top/bottom.
      cropH = size.width / cardAspect;
    } else {
      cropW = size.height * cardAspect;
    }
    const innerMargin = 28.0;
    final left = (size.width - cropW) / 2 + innerMargin;
    final top = (size.height - cropH) / 2 + innerMargin;
    return Rect.fromLTRB(left, top, size.width - left, size.height - top);
  }

  /// Leading-vector camera fit — the one framing algorithm behind BOTH the
  /// zoom-to-fit affordances and the share capture.
  ///
  /// Treats [orientStops] as points in the (Web-Mercator) plane, fits the
  /// invisible best-fit line through them (principal axis), and rotates the
  /// camera so that axis runs along [window]'s TALL dimension; then picks
  /// the maximum zoom that keeps every point of [extents] (stops + route
  /// geometry) inside [window]. Off-center windows — the browsing frame
  /// sits high because of the collapsed sheet — are compensated by shifting
  /// the camera target so content centers in the WINDOW, not the screen.
  ///
  /// [instant] uses moveCamera, required before a snapshot so the capture
  /// can never race an animation; browsing fits animate.
  void _fitPointsLeadingVector({
    required List<LatLng> orientStops,
    required List<LatLng> extents,
    required Rect window,
    required bool instant,
  }) {
    if (_mapController == null || extents.isEmpty) return;
    final size = MediaQuery.of(context).size;
    final availW = math.max(window.width, 1.0);
    final availH = math.max(window.height, 1.0);

    // Planar coords: x east (0..1), n north (mercator, flipped north-positive).
    double mercYOf(double latDeg) {
      final s = math.sin(latDeg * math.pi / 180).clamp(-0.9999999, 0.9999999);
      return 0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi);
    }

    (double, double) plane(LatLng p) =>
        ((p.longitude + 180) / 360.0, -mercYOf(p.latitude));

    // Principal axis of the stops via the 2x2 covariance eigenvector. A
    // round blob (no dominant axis) stays north-up — rotation buys nothing.
    double bearingDeg = 0;
    final stopPts = orientStops.map(plane).toList(growable: false);
    var mx = 0.0, mn = 0.0;
    if (stopPts.isNotEmpty) {
      for (final (x, n) in stopPts) {
        mx += x;
        mn += n;
      }
      mx /= stopPts.length;
      mn /= stopPts.length;
    }
    if (stopPts.length >= 2) {
      var sxx = 0.0, snn = 0.0, sxn = 0.0;
      for (final (x, n) in stopPts) {
        final dx = x - mx, dn = n - mn;
        sxx += dx * dx;
        snn += dn * dn;
        sxn += dx * dn;
      }
      final tr = sxx + snn;
      final det =
          math.sqrt(math.max((sxx - snn) * (sxx - snn) + 4 * sxn * sxn, 0.0));
      final l1 = (tr + det) / 2, l2 = (tr - det) / 2;
      if (l2 <= 1e-24 || l1 / math.max(l2, 1e-24) > 1.4) {
        // Compass bearing of the major axis = atan2(east, north), folded to
        // (-90, 90] — an axis has no direction, prefer least rotation.
        final phi = 0.5 * math.atan2(2 * sxn, sxx - snn);
        bearingDeg = math.atan2(math.cos(phi), math.sin(phi)) * 180 / math.pi;
        while (bearingDeg > 90) {
          bearingDeg -= 180;
        }
        while (bearingDeg <= -90) {
          bearingDeg += 180;
        }
      }
    }
    final br = bearingDeg * math.pi / 180;
    // With bearing b the compass direction b points UP on screen.
    final ux = math.sin(br), un = math.cos(br);
    final rx = math.cos(br), rn = -math.sin(br);

    // Extents in the ROTATED screen frame.
    var minV = double.infinity, maxV = -double.infinity;
    var minH = double.infinity, maxH = -double.infinity;
    for (final p in extents) {
      final (x, n) = plane(p);
      final dx = x - mx, dn = n - mn;
      final v = dx * ux + dn * un; // along screen-up
      final h = dx * rx + dn * rn; // along screen-right
      minV = math.min(minV, v);
      maxV = math.max(maxV, v);
      minH = math.min(minH, h);
      maxH = math.max(maxH, h);
    }
    final spanV = math.max(maxV - minV, 1e-12);
    final spanH = math.max(maxH - minH, 1e-12);

    // Max zoom fitting the rotated box: world-units × 256·2^z = px.
    const tileSize = 256.0;
    final zoomForV = math.log(availH / (tileSize * spanV)) / math.ln2;
    final zoomForH = math.log(availW / (tileSize * spanH)) / math.ln2;
    final zoom = math.min(zoomForV, zoomForH).clamp(2.0, 17.5).toDouble();
    final scale = tileSize * math.pow(2.0, zoom).toDouble();

    // Content center in world coords…
    final midV = (minV + maxV) / 2, midH = (minH + maxH) / 2;
    final cxw = mx + ux * midV + rx * midH;
    final cnw = mn + un * midV + rn * midH;
    // …then shift the camera target so that center lands at the WINDOW
    // center rather than the screen center (T = C − r·Δx/s + u·Δy/s, with
    // Δ = windowCenter − camera centre in screen px, +y down; the camera
    // centre is the middle of the map above the bottom padding).
    final dxPx = window.center.dx - size.width / 2;
    final dyPx = window.center.dy - _cameraCentreY(size);
    final tx = cxw - rx * (dxPx / scale) + ux * (dyPx / scale);
    final tn = cnw - rn * (dxPx / scale) + un * (dyPx / scale);

    final ty = -tn; // back to mercator-y (south-positive)
    final targetLat =
        (2 * math.atan(math.exp((0.5 - ty) * 2 * math.pi)) - math.pi / 2) *
            180 /
            math.pi;
    final targetLng = tx * 360.0 - 180.0;

    final camera = CameraPosition(
      target: LatLng(targetLat, targetLng),
      zoom: zoom,
      bearing: (bearingDeg + 360) % 360,
    );
    if (instant) {
      _mapController!.moveCamera(CameraUpdate.newCameraPosition(camera));
    } else {
      _mapController!.animateCamera(CameraUpdate.newCameraPosition(camera));
      final browsing = window == _browsingFitWindow();
      _lastBrowsingFit = browsing
          ? (orientStops: orientStops, extents: extents, zoom: zoom)
          : null;
      _fitStillShown = browsing;
    }
  }

  void _zoomToLocation(LatLng coordinates) {
    if (_mapController != null) {
      _mapController!.animateCamera(
        CameraUpdate.newCameraPosition(
          CameraPosition(
            target: coordinates,
            zoom: 16.0,
          ),
        ),
      );

      // Clear highlighting when zooming to location
      setState(() {
        _highlightedLocationIndex = null;
      });
      ref.read(mapUIStateProvider.notifier).clearHighlights();
    }
  }

  void _zoomToFitLeg(int legIndex, {int? runIndex}) {
    if (_mapController == null) return;

    final tripState = ref.read(tripProvider);
    if (legIndex < 0 || legIndex >= tripState.legPolylines.length) return;

    // A tapped RUN of a transit leg frames its own geometry; anything
    // missing falls back to the whole leg.
    List<LatLng> legPoints = tripState.legPolylines[legIndex];
    if (runIndex != null && legIndex < tripState.legDetails.length) {
      final runs = tripState.legDetails[legIndex]['transitSteps'] as List?;
      if (runs != null && runIndex >= 0 && runIndex < runs.length) {
        final runPoints =
            ((runs[runIndex] as Map)['points'] as List).cast<LatLng>();
        if (runPoints.length >= 2) legPoints = runPoints;
      }
    }
    if (legPoints.length < 2) return;

    // Framed in the part of the screen the person can actually see: under
    // the top chrome and above whichever sheet is up. Uniform padding
    // framed legs under the plan sheet, which read as "zoomed in and cut
    // off".
    _fitPointsInWindow(
      legPoints,
      _legSheetOpen ? _legSheetFitWindow() : _browsingFitWindow(),
    );
  }

  /// The screen area left for the map while the leg sheet is open at its
  /// opening height: the strip between the top chrome and the sheet's top
  /// edge, same sides as [_browsingFitWindow]. That strip is short (about
  /// 120 px on a phone), so it is used edge to edge: no pin padding — a leg
  /// is framed by its geometry, not its pins — and slim gaps under the
  /// chrome and above the sheet. With the browsing window's pin padding
  /// the strip collapsed to a few dozen pixels and the fit zoomed out to a
  /// whole country.
  Rect _legSheetFitWindow() {
    final base = _browsingFitWindow();
    final size = MediaQuery.of(context).size;
    const sheetInitialSize = 0.55; // showRouteLegSheet's initialChildSize
    final bottom = size.height * (1 - sheetInitialSize) - 12.0;
    var top = _topChromeBottom() + 8.0;
    if (bottom - top < 90.0) {
      // Chrome taller than usual (small screen, big text): frame under
      // the status bar instead; the chrome is translucent over the map.
      top = MediaQuery.of(context).padding.top + 8.0;
    }
    return Rect.fromLTRB(base.left, top, base.right, math.max(bottom, top + 1));
  }

  /// Frames [points] inside [window] (screen pixels) with the map level:
  /// the zoom that fits their mercator extent in the window, and a target
  /// shifted so the extent's centre lands on the window's centre, not the
  /// screen's. Leg framing must not rotate the map the way the day fit
  /// does; a leg is read against the stops around it.
  void _fitPointsInWindow(List<LatLng> points, Rect window) {
    if (_mapController == null || points.isEmpty) return;
    final size = MediaQuery.of(context).size;
    final availW = math.max(window.width, 1.0);
    final availH = math.max(window.height, 1.0);

    double mercYOf(double latDeg) {
      final s = math.sin(latDeg * math.pi / 180).clamp(-0.9999999, 0.9999999);
      return 0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi);
    }

    double latOfMercY(double y) {
      // Inverse of mercYOf: y = 0.5 - atanh(sin lat) / 2π.
      final n = 2 * math.pi * (0.5 - y);
      return 180 / math.pi * math.atan(0.5 * (math.exp(n) - math.exp(-n)));
    }

    var minX = double.infinity, maxX = -double.infinity;
    var minY = double.infinity, maxY = -double.infinity;
    for (final p in points) {
      final x = (p.longitude + 180) / 360.0;
      final y = mercYOf(p.latitude);
      minX = math.min(minX, x);
      maxX = math.max(maxX, x);
      minY = math.min(minY, y);
      maxY = math.max(maxY, y);
    }
    final spanX = math.max(maxX - minX, 1e-12);
    final spanY = math.max(maxY - minY, 1e-12);

    const tileSize = 256.0;
    final zoomForX = math.log(availW / (tileSize * spanX)) / math.ln2;
    final zoomForY = math.log(availH / (tileSize * spanY)) / math.ln2;
    final zoom = math.min(zoomForX, zoomForY).clamp(2.0, 17.5).toDouble();
    final scale = tileSize * math.pow(2.0, zoom).toDouble();

    // Shift the target so the window's centre, not the screen's, holds
    // the extent's centre.
    final dxPx = window.center.dx - size.width / 2;
    final dyPx = window.center.dy - _cameraCentreY(size);
    final cx = (minX + maxX) / 2 - dxPx / scale;
    final cy = (minY + maxY) / 2 - dyPx / scale;
    final target = LatLng(latOfMercY(cy), cx * 360.0 - 180.0);
    _mapController!.animateCamera(CameraUpdate.newCameraPosition(
      CameraPosition(target: target, zoom: zoom),
    ));
  }

  void _zoomToFitRoute(List<LatLng> routePoints, {double padding = 60.0}) {
    if (_mapController == null || routePoints.isEmpty) return;

    if (routePoints.length == 1) {
      _mapController!
          .animateCamera(CameraUpdate.newLatLngZoom(routePoints.first, 15.0));
      return;
    }

    double minLat = routePoints.first.latitude;
    double maxLat = routePoints.first.latitude;
    double minLng = routePoints.first.longitude;
    double maxLng = routePoints.first.longitude;

    for (final point in routePoints) {
      minLat = math.min(minLat, point.latitude);
      maxLat = math.max(maxLat, point.latitude);
      minLng = math.min(minLng, point.longitude);
      maxLng = math.max(maxLng, point.longitude);
    }

    final bounds = LatLngBounds(
      southwest: LatLng(minLat, minLng),
      northeast: LatLng(maxLat, maxLng),
    );

    _mapController!
        .animateCamera(CameraUpdate.newLatLngBounds(bounds, padding));
  }
}

/// The words for the map's pin filters, on the filter chip.
const kPinFilterLabels = {
  MapPinFilter.all: 'All places',
  MapPinFilter.active: 'To visit',
  MapPinFilter.skipped: 'Skipped',
  MapPinFilter.done: 'Done',
};

/// How many of [scope] each pin filter shows.
Map<MapPinFilter, int> pinFilterCounts(List<LocationModel> scope) => {
      for (final f in MapPinFilter.values)
        f: scope
            .where((l) =>
                pinMatchesFilter(f, isSkipped: l.isSkipped, isDone: l.isDone))
            .length,
    };

/// The map's one pin filter, shown at the moment it is needed (flow A,
/// Sam 2026-12-16): once a stop of the day is visited (done or skipped)
/// and some are still to visit, "HIDE VISITED · 2" under the add bar hides
/// the visited pins; then "SHOWING TO VISIT · 3 ✕" brings them back.
/// Nothing while there is nothing to hide. A pure VIEW toggle: MapWidget
/// leaves hidden pins out, nothing is written. A filter that would hide
/// every pin snaps back to all.
class _PinFilterBar extends ConsumerWidget {
  /// Called after a tap: the map fits what it shows now.
  final VoidCallback? onChanged;

  const _PinFilterBar({this.onChanged});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final allDays = ref.watch(allDaysModeProvider);
    final List<LocationModel> scope = allDays
        ? ref
            .watch(visibleAllDayStopsProvider)
            .values
            .expand((stops) => stops)
            .toList()
        : ref.watch(locationsForSelectedDateProvider);
    // The ended trip's leftovers preview has its own banner and filter.
    if (ref.watch(unvisitedPreviewActiveProvider)) {
      return const SizedBox.shrink();
    }
    final filter = ref.watch(mapPinFilterProvider);
    final counts = pinFilterCounts(scope);
    final p = LinesPalette.of(context);

    void set(MapPinFilter f) {
      ref.read(mapPinFilterProvider.notifier).state = f;
      onChanged?.call();
    }

    if (filter == MapPinFilter.all) {
      final done = counts[MapPinFilter.done]!;
      final skipped = counts[MapPinFilter.skipped]!;
      final toVisit = counts[MapPinFilter.active]!;
      // Nothing visited yet, or nothing left to visit: no chip.
      if (done + skipped == 0 || toVisit == 0) return const SizedBox.shrink();
      return _chip(
        p,
        key: const ValueKey('map-hide-visited'),
        filled: false,
        label: '${done == 0 ? 'HIDE SKIPPED' : 'HIDE VISITED'} · '
            '${done + skipped}',
        icon: Icons.visibility_off_outlined,
        iconLabel: null,
        leadingIcon: true,
        onTap: () => set(MapPinFilter.active),
      );
    }

    // Self-heal: a filter that would hide every pin snaps back to All.
    if (counts[filter] == 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        if (ref.read(mapPinFilterProvider) == filter) {
          ref.read(mapPinFilterProvider.notifier).state = MapPinFilter.all;
        }
      });
      return const SizedBox.shrink();
    }

    return _chip(
      p,
      key: const ValueKey('map-filter-chip'),
      filled: true,
      label: 'SHOWING ${kPinFilterLabels[filter]!.toUpperCase()} · '
          '${counts[filter]}',
      icon: Icons.close_rounded,
      iconLabel: 'Show all',
      leadingIcon: false,
      onTap: () => set(MapPinFilter.all),
    );
  }

  Widget _chip(
    LinesPalette p, {
    required Key key,
    required bool filled,
    required String label,
    required IconData icon,
    required String? iconLabel,
    required bool leadingIcon,
    required VoidCallback onTap,
  }) {
    final ink = filled ? p.onAction : p.ink;
    final iconWidget =
        Icon(icon, size: 18, color: ink, semanticLabel: iconLabel);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Material(
          color: filled ? p.action : p.surface,
          shape: RoundedRectangleBorder(
            side: filled ? BorderSide.none : BorderSide(color: p.ink, width: 2),
            borderRadius: BorderRadius.circular(4),
          ),
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(4),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 36),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                    leadingIcon ? 10 : 12, 6, leadingIcon ? 12 : 8, 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (leadingIcon) ...[iconWidget, const SizedBox(width: 6)],
                    Text(label, style: LinesType.button(ink, size: 14)),
                    if (!leadingIcon) ...[
                      const SizedBox(width: 8),
                      iconWidget,
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The day picker's trip tabs: every trip the map can show (the current
/// one filled), and "NO TRIP" for the places saved without one. A tap puts
/// that trip on the map; the picker stays open on its days.
class _TripTabs extends ConsumerStatefulWidget {
  const _TripTabs({
    required this.choices,
    required this.onMapId,
    required this.noTripTab,
  });

  final List<MapTripChoice> choices;
  final String? onMapId;
  final bool noTripTab;

  @override
  ConsumerState<_TripTabs> createState() => _TripTabsState();
}

class _TripTabsState extends ConsumerState<_TripTabs> {
  final _current = GlobalKey();

  @override
  void initState() {
    super.initState();
    // The trip on the map in view, however long the row is.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _current.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(ctx, alignment: 0.5, duration: Duration.zero);
      }
    });
  }

  Widget _tab(LinesPalette p,
      {required Key key,
      required String label,
      required bool on,
      required VoidCallback onTap}) {
    return Padding(
      key: on ? _current : null,
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: on ? p.ink : p.surface,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: p.ink, width: 2),
          borderRadius: BorderRadius.circular(4),
        ),
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(4),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 200, minHeight: 40),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: LinesType.button(on ? p.surface : p.ink, size: 15),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return SizedBox(
      height: 64,
      child: ListView(
        key: const ValueKey('day-picker-trip-tabs'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
        children: [
          for (final c in widget.choices)
            _tab(
              p,
              key: ValueKey('day-picker-trip-${c.trip.id}'),
              label: c.trip.name.toUpperCase(),
              on: c.trip.id == widget.onMapId,
              onTap: () {
                if (c.trip.id == widget.onMapId) return;
                openTripOnMap(ref, c.trip, source: 'day_picker');
              },
            ),
          if (widget.noTripTab)
            _tab(
              p,
              key: const ValueKey('day-picker-no-trip'),
              label: 'NO TRIP',
              on: widget.onMapId == null,
              onTap: () => showNoTripOnMap(ref),
            ),
        ],
      ),
    );
  }
}

/// "SHOW DAY 2" (or "SHOW THE TRIP" in All days): frames the day again
/// after the person panned or zoomed away. Same frame as My location.
class _ShowDayButton extends ConsumerWidget {
  const _ShowDayButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = LinesPalette.of(context);
    final String label;
    if (ref.watch(allDaysModeProvider)) {
      label = 'SHOW THE TRIP';
    } else if (ref.watch(unvisitedPreviewActiveProvider)) {
      label = 'SHOW THEM ALL';
    } else {
      final trip = ref.watch(realtimeActiveTripProvider).valueOrNull;
      final locations =
          ref.watch(tripProvider.select((s) => s.pinnedLocations));
      final days = contiguousTripDates([
        trip?.startDate,
        trip?.endDate,
        for (final loc in locations) ...[
          loc.scheduledDate,
          loc.scheduledEndDate,
        ],
      ]);
      final selected = dayKey(ref.watch(selectedDateProvider));
      final i = days.indexWhere((d) => d.isAtSameMomentAs(selected));
      label = i >= 0 ? 'SHOW DAY ${i + 1}' : 'SHOW THE DAY';
    }
    return Material(
      color: p.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: p.ink, width: 2),
        borderRadius: BorderRadius.circular(4),
      ),
      child: InkWell(
        key: const ValueKey('map-show-day'),
        borderRadius: BorderRadius.circular(4),
        onTap: onTap,
        child: SizedBox(
          height: 48,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.zoom_out_map_rounded, size: 20, color: p.ink),
                const SizedBox(width: 8),
                Text(label, style: LinesType.button(p.ink, size: 16)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Where the day bar sits when no trip is on the map (Lines, like
/// [_MapDayBar]): "NO TRIP ON THE MAP / PICK A TRIP" in the same outlined
/// box. One tap opens the switch sheet (which points to the Trips tab when
/// there is no trip to pick).
class _PickTripPill extends StatelessWidget {
  const _PickTripPill();

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Material(
      color: p.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: p.ink, width: 2),
        borderRadius: BorderRadius.circular(4),
      ),
      child: InkWell(
        key: const ValueKey('map-pick-trip'),
        borderRadius: BorderRadius.circular(4),
        onTap: () => showSwitchTripSheet(context),
        child: SizedBox(
          height: 52,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Icon(Icons.work_outline_rounded, size: 22, color: p.ink),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('NO TRIP ON THE MAP',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: LinesType.eyebrow(p.quiet, size: 11)),
                      Text('PICK A TRIP',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: LinesType.heading(p.ink, size: 18)
                              .copyWith(height: 1.1)),
                    ],
                  ),
                ),
                Icon(Icons.keyboard_arrow_down_rounded,
                    color: p.ink, semanticLabel: 'Pick a trip'),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Frosted day-selector pill on the right edge of the active-trip badge.
///
/// Shows the selected day's date with its 1-based index in the trip
/// ("Day 3" under "Sep 9") — or "Entire trip" while All-days mode is on —
/// plus a chevron so it reads as tappable. Tapping opens [_DayPickerSheet].
/// Replaces the old owner pill and shows for EVERY active trip, owned or
/// shared. The leading dot is the selected day's route color, so the pill,
/// the day chips and the map polylines all speak the same legend.
/// Board App-19: "[1] SEOUL · FRI 18 DEC ⌄", the day on the map (tap for
/// the day picker), with the layers button beside it.
class _MapDayBar extends ConsumerWidget {
  const _MapDayBar({required this.onLayers, required this.onHideTrip});

  final VoidCallback onLayers;

  /// The ✕ at the bar's end: no trip on the map, just the map.
  final VoidCallback onHideTrip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = LinesPalette.of(context);
    final trip = ref.watch(realtimeActiveTripProvider).valueOrNull;
    final locations = ref.watch(tripProvider.select((s) => s.pinnedLocations));
    final days = contiguousTripDates([
      trip?.startDate,
      trip?.endDate,
      for (final loc in locations) ...[
        loc.scheduledDate,
        loc.scheduledEndDate,
      ],
    ]);
    final allDays = ref.watch(allDaysModeProvider);
    final selected = dayKey(ref.watch(selectedDateProvider));
    final dayIndex = days.indexWhere((d) => d.isAtSameMomentAs(selected));
    final color = ref.watch(tripDayColorsProvider)[selected] ??
        (dayIndex >= 0 ? p.day(dayIndex) : p.ink);

    final String day;
    if (allDays) {
      day = 'ALL DAYS';
    } else if (ref.watch(activeTripDayLabelerProvider).tbd) {
      day = dayIndex >= 0 ? 'DAY ${dayIndex + 1}' : 'OFF PLAN';
    } else {
      day = DateFormat('EEE d MMM').format(selected).toUpperCase();
    }
    final name = (trip?.name ?? '').trim().toUpperCase();

    return Row(
      children: [
        Expanded(
          child: Material(
            color: p.surface,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              side: BorderSide(color: p.ink, width: 2),
              borderRadius: BorderRadius.circular(4),
            ),
            child: SizedBox(
              height: 52,
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      key: const ValueKey('map-day-bar'),
                      onTap: () => _DayPickerSheet.show(context),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Row(
                          children: [
                            if (!allDays && dayIndex >= 0) ...[
                              DayNumberSquare(
                                  number: dayIndex + 1, color: color),
                              const SizedBox(width: 10),
                            ],
                            Expanded(
                              child: Text(
                                name.isEmpty ? day : '$name · $day',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: LinesType.heading(p.ink, size: 18),
                              ),
                            ),
                            Icon(Icons.keyboard_arrow_down_rounded,
                                color: p.ink, semanticLabel: 'Pick a day'),
                          ],
                        ),
                      ),
                    ),
                  ),
                  // Its own cell, ruled off like a segment, so it is never
                  // the day picker's tap.
                  Container(width: 2, color: p.ink),
                  Tooltip(
                    message: 'Take the trip off the map',
                    child: InkWell(
                      key: const ValueKey('map-hide-trip'),
                      onTap: onHideTrip,
                      child: SizedBox(
                        width: 48,
                        height: 52,
                        child: Icon(Icons.close_rounded,
                            color: p.ink,
                            semanticLabel: 'Take the trip off the map'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        LinesSquareButton(
          key: const ValueKey('map-layers'),
          icon: Icons.layers_outlined,
          tooltip: 'Map layers',
          onTap: onLayers,
          size: 52,
        ),
      ],
    );
  }
}

/// Day picker opened from [_MapDayBar]: one row per trip day
/// (stacked vertically), an "Entire trip" row on top mirroring the sheet's
/// All-days chip, and — with write access — the same add/remove-day actions
/// as the trip sheet's day strip, via the shared [TripDayService] so the
/// two surfaces can't drift. Stays open after add/remove so several days
/// can be added in one visit; every row rebuilds live off the providers.
class _DayPickerSheet extends ConsumerStatefulWidget {
  const _DayPickerSheet();

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: LinesPalette.of(context).surface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (_) => const _DayPickerSheet(),
    );
  }

  @override
  ConsumerState<_DayPickerSheet> createState() => _DayPickerSheetState();
}

class _DayPickerSheetState extends ConsumerState<_DayPickerSheet> {
  ScrollController? _scroll;

  // Row heights used to seed the scroll offset so the SELECTED day is
  // already in view when a long trip opens the sheet.
  static const double _rowExtent = 48;

  ScrollController _controllerFor(int selIndex) {
    if (_scroll != null) return _scroll!;
    final target = selIndex <= 2 ? 0.0 : (selIndex - 2) * _rowExtent;
    _scroll = ScrollController(initialScrollOffset: target);
    return _scroll!;
  }

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  Future<void> _addDay(Trip trip, List<DateTime> days) async {
    final range = await TripDayService.addDayAtEnd(
      context,
      ref,
      trip: trip,
      days: days,
    );
    if (range != null && mounted) {
      ref.read(allDaysModeProvider.notifier).state = false;
      ref.read(selectedDateProvider.notifier).state = range.changedDay;
    }
  }

  Future<void> _removeDay(Trip trip, List<DateTime> days) async {
    final range = await TripDayService.removeLastDay(
      context,
      ref,
      trip: trip,
      days: days,
    );
    if (range != null && mounted) {
      final selected = dayKey(ref.read(selectedDateProvider));
      if (selected.isAtSameMomentAs(range.changedDay)) {
        ref.read(selectedDateProvider.notifier).state = range.end;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final trip = ref.watch(realtimeActiveTripProvider).valueOrNull;
    final locations = ref.watch(tripProvider.select((s) => s.pinnedLocations));
    final days = contiguousTripDates([
      trip?.startDate,
      trip?.endDate,
      for (final loc in locations) ...[
        // Unscheduled rows (null) don't define trip days.
        loc.scheduledDate,
        loc.scheduledEndDate,
      ],
    ]);

    final allDays = ref.watch(allDaysModeProvider);
    final selected = dayKey(ref.watch(selectedDateProvider));
    final dayColors = ref.watch(tripDayColorsProvider);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    // An ended trip keeps its days: no adding or removing them.
    final tripLast = trip?.endDate ?? trip?.startDate;
    final tripEnded = tripLast != null && dayKey(tripLast).isBefore(today);

    final canEdit = trip != null &&
        (ref.watch(hasActiveTripWriteAccessProvider).valueOrNull ?? false);

    // Stops scheduled per day — the same isActiveOnDate the planner uses.
    // An ended trip's unvisited places are off their days (they have their
    // own row below), so they are not counted here.
    final leftovers = ref.watch(endedTripUnvisitedProvider);
    final leftoverIds = {for (final l in leftovers) l.id};
    final stopCount = <DateTime, int>{
      for (final d in days)
        d: locations
            .where((l) => l.isActiveOnDate(d) && !leftoverIds.contains(l.id))
            .length,
    };
    final previewOn = ref.watch(showUnvisitedOnMapProvider);

    final selIndex = days.indexWhere((d) => d.isAtSameMomentAs(selected));

    final maxHeight = MediaQuery.of(context).size.height * 0.62;

    final choices = mapTripChoices(ref.watch(userTripsProvider).valueOrNull,
        ref.watch(sharedTripsProvider).valueOrNull);
    final onMapId = ref.watch(localActiveTripIdProvider);
    final noTripTab =
        onMapId == null || ref.watch(ownLoosePlaceCountProvider) > 0;
    final tripTabs = choices.length + (noTripTab ? 1 : 0) >= 2
        ? _TripTabs(choices: choices, onMapId: onMapId, noTripTab: noTripTab)
        : null;

    ButtonStyle outlined(Color ink) => OutlinedButton.styleFrom(
          minimumSize: const Size(0, 48),
          foregroundColor: ink,
          side: BorderSide(color: ink, width: 2),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        );

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 10),
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                    color: p.rule, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            // With more than one trip to show, they sit on top as tabs
            // (flow A: "Show another trip" left the layers sheet); else
            // the trip's name.
            if (tripTabs != null)
              tripTabs
            else if (trip != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 2),
                child: Text(trip.name.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: LinesType.eyebrow(p.quiet)),
              ),
            Padding(
              padding: EdgeInsets.fromLTRB(20, trip == null ? 16 : 0, 20, 6),
              child: Text('Pick a day', style: LinesType.heading(p.ink)),
            ),
            Flexible(
              child: days.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                      child: Text(
                        'Add places or trip dates to build your '
                        'day-by-day list.',
                        style: LinesType.body(p.quiet, size: 15),
                      ),
                    )
                  : ListView(
                      controller: _controllerFor(selIndex),
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(0, 2, 0, 8),
                      children: [
                        _entireTripRow(p, days.length, allDays),
                        for (var i = 0; i < days.length; i++)
                          _dayRow(
                            p,
                            index: i,
                            day: days[i],
                            isSelected:
                                !allDays && days[i].isAtSameMomentAs(selected),
                            isToday: days[i].isAtSameMomentAs(today),
                            routeColor: dayColors[days[i]] ?? p.day(i),
                            stops: stopCount[days[i]] ?? 0,
                          ),
                        if (leftovers.isNotEmpty)
                          _unvisitedRow(p,
                              count: leftovers.length, active: previewOn),
                      ],
                    ),
            ),
            if (canEdit && days.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const ValueKey('day-picker-add-day'),
                        onPressed: tripEnded ? null : () => _addDay(trip, days),
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label:
                            Text('ADD A DAY', style: LinesType.button(p.ink)),
                        style: outlined(p.ink),
                      ),
                    ),
                    if (days.length > 1) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const ValueKey('day-picker-remove-day'),
                          onPressed:
                              tripEnded ? null : () => _removeDay(trip, days),
                          icon: const Icon(Icons.remove_rounded, size: 18),
                          label: Text('REMOVE LAST',
                              style: LinesType.button(p.quiet)),
                          style: outlined(p.rule).copyWith(
                              foregroundColor: WidgetStatePropertyAll(p.quiet)),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// ALL DAYS: every day's places on the map at once (board App-21).
  Widget _entireTripRow(LinesPalette p, int dayCount, bool active) {
    return _pickerRow(
      p,
      key: const ValueKey('day-picker-all-days'),
      selected: active,
      leading: Container(
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          border: Border.all(color: p.ink, width: 2),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Icon(Icons.layers_outlined, size: 16, color: p.ink),
      ),
      title: 'ALL DAYS',
      subtitle: '$dayCount day${dayCount == 1 ? '' : 's'} on the map',
      onTap: () {
        ref.read(allDaysModeProvider.notifier).state = true;
        Navigator.of(context).pop();
      },
    );
  }

  /// The ended trip's leftovers, as a destination of their own: tapping it
  /// previews them on the map (alone, with a banner), the way a day row
  /// shows that day.
  Widget _unvisitedRow(LinesPalette p,
      {required int count, required bool active}) {
    return _pickerRow(
      p,
      key: const ValueKey('day-picker-not-visited'),
      selected: active,
      leading: Icon(Icons.flag_outlined, size: 22, color: p.error),
      title: 'NOT VISITED',
      subtitle: 'The trip ended: show these on the map',
      trailing: '$count place${count == 1 ? '' : 's'}',
      onTap: () {
        ref.read(allDaysModeProvider.notifier).state = false;
        ref.read(showUnvisitedOnMapProvider.notifier).state = true;
        Navigator.of(context).pop();
      },
    );
  }

  Widget _dayRow(
    LinesPalette p, {
    required int index,
    required DateTime day,
    required bool isSelected,
    required bool isToday,
    required Color routeColor,
    required int stops,
  }) {
    final undated = ref.watch(activeTripDayLabelerProvider).tbd;
    return _pickerRow(
      p,
      key: ValueKey('day-picker-day-${index + 1}'),
      selected: isSelected,
      leading: DayNumberSquare(number: index + 1, color: routeColor),
      title: undated
          ? 'DAY ${index + 1}'
          : 'DAY ${index + 1} · '
              '${DateFormat('EEE d MMM').format(day).toUpperCase()}',
      badge: isToday ? 'TODAY' : null,
      trailing:
          stops > 0 ? '$stops ${stops == 1 ? 'stop' : 'stops'}' : 'No places',
      onTap: () {
        AppHaptics.tick();
        ref.read(allDaysModeProvider.notifier).state = false;
        ref.read(showUnvisitedOnMapProvider.notifier).state = false;
        ref.read(selectedDateProvider.notifier).state = day;
        Navigator.of(context).pop();
      },
    );
  }

  /// One row: the day's square, its name in capitals, what it holds on the
  /// right; the shown day sits on a pale band with a tick.
  Widget _pickerRow(
    LinesPalette p, {
    Key? key,
    required bool selected,
    required Widget leading,
    required String title,
    String? subtitle,
    String? trailing,
    String? badge,
    required VoidCallback onTap,
  }) {
    return Material(
      key: key,
      color: selected ? p.pale : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 16, 10),
          child: Row(
            children: [
              SizedBox(width: 28, child: Center(child: leading)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: LinesType.button(p.ink, size: 17),
                          ),
                        ),
                        if (badge != null) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(
                              color: p.action,
                              borderRadius: BorderRadius.circular(2),
                            ),
                            child: Text(badge,
                                style: LinesType.button(p.onAction, size: 11)),
                          ),
                        ],
                      ],
                    ),
                    if (subtitle != null)
                      Text(subtitle, style: LinesType.body(p.quiet, size: 13)),
                  ],
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 8),
                Text(trailing, style: LinesType.body(p.quiet, size: 14)),
              ],
              SizedBox(
                width: 30,
                child: selected
                    ? Icon(Icons.check_rounded, size: 20, color: p.ink)
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The map's "Add a place" bar (Lines map mockup): white, a 2 px ink
/// frame, the search icon and the name. Opens the add sheet.
class _MapAddBar extends StatelessWidget {
  const _MapAddBar({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final lines = LinesPalette.of(context);
    return Material(
      color: lines.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: lines.ink, width: 2),
        borderRadius: BorderRadius.circular(4),
      ),
      child: InkWell(
        key: const ValueKey('map-add-place'),
        borderRadius: BorderRadius.circular(4),
        onTap: onTap,
        child: SizedBox(
          height: 44,
          child: Row(
            children: [
              const SizedBox(width: 12),
              Icon(Icons.search, size: 22, color: lines.ink),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Add a place',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: LinesType.body(lines.quiet,
                      size: 15, weight: FontWeight.w500),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "NEARBY" next to the add bar: the ink-filled button of the mockup.
class _MapNearbyButton extends StatelessWidget {
  const _MapNearbyButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final lines = LinesPalette.of(context);
    return Material(
      color: lines.action,
      borderRadius: BorderRadius.circular(4),
      child: InkWell(
        key: const ValueKey('map-nearby'),
        borderRadius: BorderRadius.circular(4),
        onTap: onTap,
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          child:
              Text('NEARBY', style: LinesType.button(lines.onAction, size: 18)),
        ),
      ),
    );
  }
}

/// The three shapes of the route picture ([_MapScreenState._pickShareFormat]).
enum _ShareShape { story, post, screenshot }
