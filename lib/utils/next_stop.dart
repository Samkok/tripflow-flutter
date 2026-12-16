import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../models/saved_location.dart' show OpeningPeriod;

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

/// Minutes on foot between two points, roughly: as the crow flies plus a
/// third for streets, at 80 m a minute (the area card's rule). At least 1.
int aboutWalkMinutes(LatLng a, LatLng b) {
  final m = Geolocator.distanceBetween(
      a.latitude, a.longitude, b.latitude, b.longitude);
  final minutes = (m * 1.3 / 80).round();
  return minutes < 1 ? 1 : minutes;
}

/// "1 min away" on foot, or "12 km away" when walking would take over an
/// hour (the next stop card's pill).
String awayLabel(LatLng from, LatLng stop) {
  final minutes = aboutWalkMinutes(from, stop);
  if (minutes <= 60) return '$minutes min away';
  final km = Geolocator.distanceBetween(
          from.latitude, from.longitude, stop.latitude, stop.longitude) /
      1000;
  return '${km < 10 ? km.toStringAsFixed(1) : km.round()} km away';
}

/// "13 min walk", "10 min by transit", "8 min drive", "6 min by bike".
String legTimeText(String? mode, Duration time) {
  final minutes = time.inSeconds < 60 ? 1 : (time.inSeconds / 60).round();
  final when = minutes >= 60
      ? '${minutes ~/ 60} h${minutes % 60 == 0 ? '' : ' ${minutes % 60} min'}'
      : '$minutes min';
  return switch (mode) {
    'walk' || 'direct' => '$when walk',
    'transit' => '$when by transit',
    'bicycle' => '$when by bike',
    'two_wheeler' => '$when by motorbike',
    _ => '$when drive',
  };
}

/// "open until 16:30" for the opening period that holds [now] (or opens
/// later today), "open 24 hours", "might be closed today", or null when
/// the hours aren't known.
String? openUntilOn(List<OpeningPeriod>? hours, DateTime now) {
  if (hours == null || hours.isEmpty) return null;
  if (hours.length == 1 && hours.first.isAlwaysOpen) return 'open 24 hours';
  final googleDay = now.weekday % 7;
  final minute = now.hour * 60 + now.minute;
  final today = hours.where((p) => p.openDay == googleDay).toList()
    ..sort((a, b) => a.openMinutes.compareTo(b.openMinutes));
  if (today.isEmpty) return 'might be closed today';
  String clock(int m) =>
      '${((m ~/ 60) % 24).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
  for (final p in today) {
    final close = p.closeMinutes;
    if (close == null) return 'opens ${clock(p.openMinutes)}';
    // A period past midnight closes "tomorrow": still open now.
    final closesLater = p.closeDay != null && p.closeDay != p.openDay;
    if (minute < p.openMinutes) {
      return 'opens ${clock(p.openMinutes)}, until ${clock(close)}';
    }
    if (closesLater || minute < close) return 'open until ${clock(close)}';
  }
  return 'closed for today';
}

const _countWords = [
  'Zero',
  'One',
  'Two',
  'Three',
  'Four',
  'Five',
  'Six',
  'Seven',
  'Eight',
  'Nine',
  'Ten',
];

/// The stamp's line: "3 of 5 today. Two more to go." / "5 of 5 today.
/// That's the day."
String stampCountLine(int done, int total) {
  final left = total - done;
  final head = '$done of $total today.';
  if (left <= 0) return "$head That's the day.";
  final word = left < _countWords.length ? _countWords[left] : '$left';
  return '$head $word more to go.';
}
