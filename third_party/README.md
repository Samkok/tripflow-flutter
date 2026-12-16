# Our copies of other packages

## google_maps_flutter_android and google_maps_flutter_ios

Copies of the map plugin's Android part (2.18.2) and iOS part (2.15.5), taken unchanged from pub.dev except for one addition. `pubspec.yaml` points to them with `dependency_overrides`. The Dart package `google_maps_flutter` (2.13.1) and its platform interface still come from pub.dev.

**Why:** Google's map already reports a tap on one of its own places (a shop, a temple, a station): `GoogleMap.setOnPoiClickListener` on Android, `mapView:didTapPOIWithPlaceID:name:location:` on iOS. The Flutter plugin does not pass it on, so the app could not tell which place was tapped. An open Flutter proposal adds the same callback ("Add onPointOfInterestTap", flutter/packages#11872); until something like it is released, these copies do it.

**What was added (search for "Local patch"):**

- Android, `android/src/main/java/io/flutter/plugins/googlemaps/GoogleMapController.java`: the controller implements `GoogleMap.OnPoiClickListener`, switches it on and off with the other map listeners, and sends each tap on a method channel.
- iOS, `ios/Classes/GoogleMapController.m`: a `poiTapChannel` property, created next to the plugin's own callback API, and the `didTapPOIWithPlaceID` delegate method that sends each tap on it.
- Channel: `plugins.flutter.dev/google_maps_poi_tap_<mapId>`, one per map, method `poiTap`, arguments `placeId`, `name`, `latitude`, `longitude`. The app side is `lib/services/map_poi_taps.dart`.

Nothing else in the plugins changed: pins, circles, polygons, route lines, ground overlays, camera, tap and long press work as before. The `example/` and `test/` folders were left out.

`test/services/map_poi_taps_test.dart` reads both native files and fails if the channel name, method or argument names drift apart from the Dart side.

**Updating to a newer plugin version:**

1. Copy the new version from `~/.pub-cache/hosted/pub.dev/google_maps_flutter_android-<version>` (and `_ios-<version>`) over the folder here, without `example/` and `test/`.
2. Put the "Local patch" blocks back (they are small; the old copy is in git).
3. `flutter pub get`, `flutter test test/services/map_poi_taps_test.dart`, then build both apps and tap a place on a real phone.

**Removing them:** when `google_maps_flutter` ships a POI tap callback, delete both folders and the `dependency_overrides` block, and switch `lib/services/map_poi_taps.dart` to the official callback.
