import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

/// One of Google's own places on the map (a shop, a temple, a station), as
/// the map reports a tap on it.
class MapPoi {
  final String placeId;
  final String name;
  final LatLng position;

  const MapPoi({
    required this.placeId,
    required this.name,
    required this.position,
  });
}

/// The channel our copy of the map plugin reports POI taps on, one per map
/// (third_party/README.md). Must match the native side.
String mapPoiTapChannelName(int mapId) =>
    'plugins.flutter.dev/google_maps_poi_tap_$mapId';

/// The native side's arguments → a [MapPoi]; null when they are unusable.
///
/// Google sometimes sends a two-line name (the local name under the
/// English one): only the first line is kept.
MapPoi? parseMapPoiTap(Object? arguments) {
  if (arguments is! Map) return null;
  final placeId = arguments['placeId'];
  final name = arguments['name'];
  final lat = arguments['latitude'];
  final lng = arguments['longitude'];
  if (placeId is! String || placeId.isEmpty) return null;
  if (lat is! num || lng is! num) return null;
  final firstLine = name is String ? name.split('\n').first.trim() : '';
  return MapPoi(
    placeId: placeId,
    name: firstLine,
    position: LatLng(lat.toDouble(), lng.toDouble()),
  );
}

/// Listens for taps on Google's places on one map at a time. [attach] it to
/// each new map (the id changes when the map is rebuilt) and [detach] when
/// the screen goes.
class MapPoiTaps {
  MapPoiTaps(this.onTap);

  final void Function(MapPoi poi) onTap;
  MethodChannel? _channel;

  void attach(int mapId) {
    detach();
    final channel = MethodChannel(mapPoiTapChannelName(mapId));
    channel.setMethodCallHandler(handle);
    _channel = channel;
  }

  void detach() {
    _channel?.setMethodCallHandler(null);
    _channel = null;
  }

  /// Visible for tests: one message from the native side.
  Future<void> handle(MethodCall call) async {
    if (call.method != 'poiTap') return;
    final poi = parseMapPoiTap(call.arguments);
    if (poi != null) onTap(poi);
  }
}
