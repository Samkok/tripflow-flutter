import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/services/map_poi_taps.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('parseMapPoiTap', () {
    test('reads the native arguments', () {
      final poi = parseMapPoiTap({
        'placeId': 'ChIJ-yasaka',
        'name': 'Yasaka Shrine',
        'latitude': 35.0037,
        'longitude': 135.7785,
      });
      expect(poi, isNotNull);
      expect(poi!.placeId, 'ChIJ-yasaka');
      expect(poi.name, 'Yasaka Shrine');
      expect(poi.position.latitude, 35.0037);
      expect(poi.position.longitude, 135.7785);
    });

    test('keeps the first line of a two-line name', () {
      final poi = parseMapPoiTap({
        'placeId': 'p',
        'name': 'Yasaka Shrine\n八坂神社',
        'latitude': 35,
        'longitude': 135,
      });
      expect(poi!.name, 'Yasaka Shrine');
      expect(poi.position.latitude, 35.0, reason: 'ints are fine');
    });

    test('unusable arguments give null', () {
      expect(parseMapPoiTap(null), isNull);
      expect(parseMapPoiTap('x'), isNull);
      expect(parseMapPoiTap({'placeId': '', 'latitude': 1, 'longitude': 2}),
          isNull);
      expect(parseMapPoiTap({'placeId': 'p', 'latitude': 1}), isNull);
    });

    test('a missing name is empty, not a failure', () {
      final poi =
          parseMapPoiTap({'placeId': 'p', 'latitude': 1, 'longitude': 2});
      expect(poi!.name, '');
    });
  });

  test('a tap sent on the map\'s channel reaches the listener', () async {
    final taps = <MapPoi>[];
    final listener = MapPoiTaps(taps.add)..attach(7);
    addTearDown(listener.detach);

    const codec = StandardMethodCodec();
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
      'plugins.flutter.dev/google_maps_poi_tap_7',
      codec.encodeMethodCall(const MethodCall('poiTap', {
        'placeId': 'p-1',
        'name': 'Kodai-ji',
        'latitude': 35.0,
        'longitude': 135.78,
      })),
      (_) {},
    );
    expect(taps.single.placeId, 'p-1');

    // Another map: the old channel goes quiet.
    listener.attach(8);
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
      'plugins.flutter.dev/google_maps_poi_tap_7',
      codec.encodeMethodCall(const MethodCall('poiTap', {
        'placeId': 'p-2',
        'latitude': 1.0,
        'longitude': 2.0,
      })),
      (_) {},
    );
    expect(taps, hasLength(1));
  });

  test('other methods are ignored', () async {
    final taps = <MapPoi>[];
    await MapPoiTaps(taps.add).handle(const MethodCall('somethingElse', {
      'placeId': 'p',
      'latitude': 1.0,
      'longitude': 2.0,
    }));
    expect(taps, isEmpty);
  });

  // The channel name and method are spelled three times (Dart, Java,
  // Objective-C). If one drifts, taps silently stop arriving.
  test('the native copies use the same channel and method', () {
    expect(
        mapPoiTapChannelName(3), 'plugins.flutter.dev/google_maps_poi_tap_3');
    final java = File('third_party/google_maps_flutter_android/android/src/'
            'main/java/io/flutter/plugins/googlemaps/GoogleMapController.java')
        .readAsStringSync();
    final objc = File('third_party/google_maps_flutter_ios/ios/Classes/'
            'GoogleMapController.m')
        .readAsStringSync();
    expect(java, contains('"plugins.flutter.dev/google_maps_poi_tap_" + id'));
    expect(java, contains('invokeMethod("poiTap"'));
    expect(java, contains('setOnPoiClickListener'));
    expect(objc, contains('@"plugins.flutter.dev/google_maps_poi_tap_%lld"'));
    expect(objc, contains('invokeMethod:@"poiTap"'));
    expect(objc, contains('didTapPOIWithPlaceID'));
    for (final key in ['placeId', 'name', 'latitude', 'longitude']) {
      expect(java, contains('"$key"'));
      expect(objc, contains('@"$key"'));
    }
  });
}
