import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'station_gates.dart' show bearingDegrees, metersBetween;

/// "Ginkaku-ji, the Philosopher's Path and Nanzen-ji" — up to three names,
/// then "and 2 more".
String joinPlaceNames(List<String> names) {
  if (names.isEmpty) return '';
  if (names.length == 1) return names.first;
  if (names.length <= 3) {
    return '${names.sublist(0, names.length - 1).join(', ')} '
        'and ${names.last}';
  }
  return '${names.take(3).join(', ')} and ${names.length - 3} more';
}

/// The line under "3 PLACES TO SORT" on the All days sheet (board App-21).
///
/// When the places to sort lie close together ([clusterRadius] around
/// their centre) and clearly apart from the planned days' places, it says
/// where: "… sit together in the north-east, away from the other days." —
/// the hint that they make a day of their own. Otherwise it only says they
/// are on no day yet.
String toSortSummary({
  required List<String> names,
  required List<LatLng> toSort,
  required List<LatLng> onDays,
  double clusterRadius = 2500,
  double apart = 1500,
}) {
  final who = joinPlaceNames(names);
  final plain =
      names.length == 1 ? '$who is on no day yet.' : '$who are on no day yet.';
  if (toSort.length < 2 || onDays.isEmpty) return plain;

  LatLng centre(List<LatLng> pts) => LatLng(
        pts.map((p) => p.latitude).reduce((a, b) => a + b) / pts.length,
        pts.map((p) => p.longitude).reduce((a, b) => a + b) / pts.length,
      );
  final c = centre(toSort);
  if (toSort.any((p) => metersBetween(c, p) > clusterRadius)) return plain;
  // Apart = no planned place near the group, not just a distant centre.
  final nearest =
      onDays.map((p) => metersBetween(c, p)).reduce((a, b) => a < b ? a : b);
  if (nearest < apart) return plain;

  final dir = compassPoint(bearingDegrees(centre(onDays), c));
  return '$who sit together in the $dir, away from the other days.';
}

/// "north", "north-east", … for a bearing in degrees (0 = north).
String compassPoint(double bearing) {
  const points = [
    'north',
    'north-east',
    'east',
    'south-east',
    'south',
    'south-west',
    'west',
    'north-west',
  ];
  final b = (bearing % 360 + 360) % 360;
  return points[((b + 22.5) ~/ 45) % 8];
}
