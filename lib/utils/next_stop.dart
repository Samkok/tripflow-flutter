import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

/// Today's next stop (flow plan, "On the trip"): on a day that is today,
/// the first of the day's stops, in the day's order, that is neither done
/// nor skipped. Null on any other day, or when every stop is done.
String? nextStopIdOn<T>(
  List<T> dayInOrder, {
  required DateTime day,
  required DateTime now,
  required String Function(T) id,
  required bool Function(T) done,
  required bool Function(T) skipped,
}) {
  if (day.year != now.year || day.month != now.month || day.day != now.day) {
    return null;
  }
  for (final s in dayInOrder) {
    if (!done(s) && !skipped(s)) return id(s);
  }
  return null;
}

/// The stop before [id] in the day's order, skipped ones passed over:
/// where a traveller comes from ("From the previous stop"). Null for the
/// first stop, or when [id] is not on the day.
T? previousStopBefore<T extends Object>(
  List<T> dayInOrder,
  String id, {
  String Function(T)? idOf,
  bool Function(T)? skipped,
}) {
  String key(T s) => idOf != null ? idOf(s) : (s as dynamic).id as String;
  bool isSkipped(T s) =>
      skipped != null ? skipped(s) : (s as dynamic).isSkipped as bool;
  final at = dayInOrder.indexWhere((s) => key(s) == id);
  for (var i = at - 1; i >= 0; i--) {
    if (!isSkipped(dayInOrder[i])) return dayInOrder[i];
  }
  return null;
}

/// "450 m" / "1.2 km" / "12 km", as the crow flies.
String formatCrowDistance(LatLng a, LatLng b) {
  final m = Geolocator.distanceBetween(
      a.latitude, a.longitude, b.latitude, b.longitude);
  if (m < 1000) return '${((m / 10).round() * 10).clamp(10, 990)} m';
  if (m < 10000) return '${(m / 1000).toStringAsFixed(1)} km';
  return '${(m / 1000).round()} km';
}
