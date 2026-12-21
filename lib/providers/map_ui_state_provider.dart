import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/main.dart' show SharedPrefsCache;

class MapUIState {
  final bool isFabMenuOpen;
  final bool showPolylineInfoOverlay;
  final String? tappedPolylineId;
  final int? highlightedLocationIndex;
  final String routeDescription;
  final String formattedDuration;
  final String formattedDistance;
  final int currentLegIndex;

  const MapUIState({
    this.isFabMenuOpen = false,
    this.showPolylineInfoOverlay = false,
    this.tappedPolylineId,
    this.highlightedLocationIndex,
    this.routeDescription = '',
    this.formattedDuration = '',
    this.formattedDistance = '',
    this.currentLegIndex = -1,
  });

  MapUIState copyWith({
    bool? isFabMenuOpen,
    bool? showPolylineInfoOverlay,
    String? tappedPolylineId,
    int? highlightedLocationIndex,
    String? routeDescription,
    String? formattedDuration,
    String? formattedDistance,
    int? currentLegIndex,
    bool clearTappedPolyline = false,
    bool clearHighlightedLocation = false,
  }) {
    return MapUIState(
      isFabMenuOpen: isFabMenuOpen ?? this.isFabMenuOpen,
      showPolylineInfoOverlay:
          showPolylineInfoOverlay ?? this.showPolylineInfoOverlay,
      tappedPolylineId: clearTappedPolyline
          ? null
          : (tappedPolylineId ?? this.tappedPolylineId),
      highlightedLocationIndex: clearHighlightedLocation
          ? null
          : (highlightedLocationIndex ?? this.highlightedLocationIndex),
      routeDescription: routeDescription ?? this.routeDescription,
      formattedDuration: formattedDuration ?? this.formattedDuration,
      formattedDistance: formattedDistance ?? this.formattedDistance,
      currentLegIndex: currentLegIndex ?? this.currentLegIndex,
    );
  }
}

class MapUIStateNotifier extends StateNotifier<MapUIState> {
  MapUIStateNotifier() : super(const MapUIState());

  void toggleFabMenu() {
    state = state.copyWith(isFabMenuOpen: !state.isFabMenuOpen);
  }

  void closeFabMenu() {
    state = state.copyWith(isFabMenuOpen: false);
  }

  void showPolylineInfo({
    required String routeDescription,
    required String formattedDuration,
    required String formattedDistance,
    required int legIndex,
  }) {
    state = state.copyWith(
      showPolylineInfoOverlay: true,
      routeDescription: routeDescription,
      formattedDuration: formattedDuration,
      formattedDistance: formattedDistance,
      currentLegIndex: legIndex,
      highlightedLocationIndex: legIndex,
    );
  }

  void hidePolylineInfo() {
    state = state.copyWith(
      showPolylineInfoOverlay: false,
      clearTappedPolyline: true,
      clearHighlightedLocation: true,
    );
  }

  void setTappedPolyline(String? polylineId) {
    state = state.copyWith(
      tappedPolylineId: polylineId,
      clearTappedPolyline: polylineId == null,
    );
  }

  void clearHighlights() {
    state = state.copyWith(
      showPolylineInfoOverlay: false,
      clearTappedPolyline: true,
      clearHighlightedLocation: true,
    );
  }
}

final mapUIStateProvider =
    StateNotifierProvider<MapUIStateNotifier, MapUIState>((ref) {
  return MapUIStateNotifier();
});

/// Whether pins carry their names. Remembered across launches; read
/// synchronously so the first frame is already right, and never before the
/// prefs cache exists (a bare container in a test just gets the default).
const _showPlaceNamesKey = 'map_show_place_names';
final showPlaceNamesProvider = StateProvider<bool>((ref) {
  ref.listenSelf((_, next) {
    SharedPrefsCache.maybeInstance?.setBool(_showPlaceNamesKey, next);
  });
  return SharedPrefsCache.maybeInstance?.getBool(_showPlaceNamesKey) ?? true;
});

/// Whether the map draws areas (circles around places close together).
/// Remembered across launches, like [showPlaceNamesProvider].
const _showAreasKey = 'map_show_areas';
final showAreasProvider = StateProvider<bool>((ref) {
  ref.listenSelf((_, next) {
    SharedPrefsCache.maybeInstance?.setBool(_showAreasKey, next);
  });
  return SharedPrefsCache.maybeInstance?.getBool(_showAreasKey) ?? true;
});

final fabMenuOpenProvider = Provider<bool>((ref) {
  return ref.watch(mapUIStateProvider.select((state) => state.isFabMenuOpen));
});

final tappedPolylineIdProvider = Provider<String?>((ref) {
  return ref
      .watch(mapUIStateProvider.select((state) => state.tappedPolylineId));
});

final highlightedLocationIndexProvider = Provider<int?>((ref) {
  return ref.watch(
      mapUIStateProvider.select((state) => state.highlightedLocationIndex));
});

// Providers for multi-select functionality in the trip list
final isSelectionModeProvider = StateProvider<bool>((ref) => false);
final selectedLocationsProvider = StateProvider<Set<String>>((ref) => {});

/// The selection was started from the map's list (its SELECT button), not
/// from a trip page: each of the two only shows a selection it started.
final mapListSelectingProvider = StateProvider<bool>((ref) => false);

// Provider for the currently selected date for filtering locations
final selectedDateProvider = StateProvider<DateTime>((ref) {
  final now = DateTime.now();
  // Default to today at midnight to ignore time component
  return DateTime(now.year, now.month, now.day);
});

/// Device compass heading in degrees clockwise from north, or null when no
/// reliable heading exists (no magnetometer, simulator, uncalibrated).
/// Written ONLY by MapScreen's throttled + ≥3°-gated compass subscription
/// and watched ONLY by finalMarkersProvider, which aims the current-location
/// beam via Marker.rotation. Deliberately NOT part of TripState: a heading
/// tick must never wake trip-state listeners.
final deviceHeadingProvider = StateProvider<double?>((_) => null);

/// One-shot "collapse the plan sheet and zoom the map to this spot"
/// request, fired by a location card's map button and consumed by
/// MapScreen. A fresh object every time (no ==) so repeat taps on the
/// same location still fire.
class MapZoomToLocationRequest {
  MapZoomToLocationRequest(this.target);
  final LatLng target;
}

final mapZoomToLocationRequestProvider =
    StateProvider<MapZoomToLocationRequest?>((_) => null);

/// "Share the route as a picture", asked for from the map's sheet (the
/// Optimize result card's SHARE THIS DAY, the day list's SHARE). MapScreen
/// owns the share (it frames the camera and snapshots the map) and runs it
/// each time this count goes up.
final mapShareRouteRequestProvider = StateProvider<int>((_) => 0);

/// Where the map was last left: its centre after the last gesture or
/// animation settled. Written once per camera idle (no per-frame work) and
/// READ, never watched, by the leg chip so it sits near what the person is
/// looking at instead of at the segment's geometric midpoint, which for a
/// long ride is usually off screen.
final mapCameraTargetProvider = StateProvider<LatLng?>((_) => null);

/// One-shot "frame this route leg on the map" request, fired by the
/// route-leg sheet's Show-on-map button. MapScreen consumes it: collapses
/// the plan sheet, fits the camera to the leg's bounds, and highlights it.
class MapZoomToLegRequest {
  MapZoomToLegRequest(this.legIndex);
  final int legIndex;
}

final mapZoomToLegRequestProvider =
    StateProvider<MapZoomToLegRequest?>((_) => null);

/// Which of the active trip's pins the map shows, by stop status. A pure
/// VIEW filter: nothing is written, no marker bitmaps are rebuilt — MapWidget
/// just leaves hidden pins out of the set it hands to GoogleMap, so a toggle
/// is an instant marker diff. Routes, zones and the current-location dot are
/// never filtered. Written by the filter bar under the active-trip badge.
enum MapPinFilter { all, active, skipped, done }

final mapPinFilterProvider =
    StateProvider<MapPinFilter>((_) => MapPinFilter.all);

/// The one place the filter's meaning lives — the bar's counts and the
/// widget's marker filtering both call this, so they can never disagree.
bool pinMatchesFilter(
  MapPinFilter filter, {
  required bool isSkipped,
  required bool isDone,
}) =>
    switch (filter) {
      MapPinFilter.all => true,
      MapPinFilter.active => !isSkipped && !isDone,
      MapPinFilter.skipped => isSkipped,
      MapPinFilter.done => isDone,
    };
