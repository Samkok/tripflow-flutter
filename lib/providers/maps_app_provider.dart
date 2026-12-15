import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:voyza/main.dart' show SharedPrefsCache;

import '../utils/external_app_links.dart';

/// The maps apps this phone can hand directions to: Apple Maps and Google
/// Maps on iOS, Google Maps elsewhere.
List<MapsApp> mapsAppChoices([TargetPlatform? platform]) =>
    (platform ?? defaultTargetPlatform) == TargetPlatform.iOS
        ? const [MapsApp.google, MapsApp.apple]
        : const [MapsApp.google];

/// The maps app "Go" hands to: the last one picked in Directions or the
/// travel sheet, Google Maps until then. Remembered across launches.
const _mapsAppKey = 'directions_maps_app';
final mapsAppProvider = StateProvider<MapsApp>((ref) {
  ref.listenSelf((_, next) {
    SharedPrefsCache.maybeInstance?.setString(_mapsAppKey, next.name);
  });
  final saved = SharedPrefsCache.maybeInstance?.getString(_mapsAppKey);
  final app = MapsApp.values.where((a) => a.name == saved).firstOrNull;
  return app != null && mapsAppChoices().contains(app) ? app : MapsApp.google;
});
