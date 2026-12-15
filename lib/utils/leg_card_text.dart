import '../models/location_model.dart';

/// The words on the travel-between-stops sheet (board App-10): its
/// eyebrow, and the title and second line of each way-to-travel card.

/// "STOP 1 TO STOP 2 · DAY 1". Stops are numbered as on the map: the
/// day's start is "THE START" (its pin is the flag), done and skipped
/// places have no number. Either end without a number drops the stops
/// part; no day number drops the day.
String legStopsEyebrow({
  required List<LocationModel> ordered,
  required String? startLocationId,
  required String fromId,
  required String toId,
  int? dayNumber,
}) {
  final numbers = <String, int>{};
  var n = 0;
  for (final l in ordered) {
    if (l.id == startLocationId) {
      numbers[l.id] = 0;
    } else if (!l.isDone && !l.isSkipped) {
      numbers[l.id] = ++n;
    }
  }
  String? name(String id) {
    if (id == 'current_location') return 'YOUR LOCATION';
    final k = numbers[id];
    if (k == null) return null;
    return k == 0 ? 'THE START' : 'STOP $k';
  }

  final a = name(fromId);
  final b = name(toId);
  return [
    if (a != null && b != null) '$a TO $b',
    if (dayNumber != null) 'DAY $dayNumber',
  ].join(' · ');
}

/// "14 MIN", "1 H", "1 H 5 MIN".
String capsDuration(Duration d) {
  final m = d.inMinutes < 1 ? 1 : d.inMinutes;
  if (m < 60) return '$m MIN';
  final h = m ~/ 60;
  final r = m % 60;
  return r == 0 ? '$h H' : '$h H $r MIN';
}

/// "BUS", "METRO", "TRAIN" … for a ride's vehicle type.
String vehicleWord(String? vehicleType) => switch (vehicleType) {
      'BUS' || 'INTERCITY_BUS' || 'TROLLEYBUS' => 'BUS',
      'SUBWAY' || 'METRO_RAIL' => 'METRO',
      'TRAM' => 'TRAM',
      'LIGHT_RAIL' => 'LIGHT RAIL',
      'MONORAIL' => 'MONORAIL',
      'TRAIN' ||
      'HEAVY_RAIL' ||
      'RAIL' ||
      'COMMUTER_TRAIN' ||
      'HIGH_SPEED_TRAIN' ||
      'LONG_DISTANCE_TRAIN' =>
        'TRAIN',
      'FERRY' => 'FERRY',
      'CABLE_CAR' || 'GONDOLA_LIFT' => 'CABLE CAR',
      'FUNICULAR' => 'FUNICULAR',
      _ => 'RIDE',
    };

/// A card's title before its time: "WALK", "DRIVE", one ride as its
/// vehicle and line ("BUS 206"), several as "2 RIDES".
String legModeTitle(String mode, List<Map<String, dynamic>>? rides) {
  switch (mode) {
    case 'walk':
      return 'WALK';
    case 'drive':
      return 'DRIVE';
    case 'bicycle':
      return 'BIKE';
    case 'two_wheeler':
      return 'MOTORBIKE';
    case 'direct':
      return 'NO ROUTE';
  }
  if (rides == null || rides.isEmpty) return 'TRANSIT';
  if (rides.length > 1) return '${rides.length} RIDES';
  final ride = rides.first;
  final line = ((ride['lineShort'] as String?) ?? '').trim();
  final word = vehicleWord(ride['vehicleType'] as String?);
  return (line.isEmpty ? word : '$word $line').toUpperCase();
}

/// A transit card's second line. One ride: "Leaves 16:52 · 6 stops ·
/// every 8 min"; several: "206 › 5 · leaves 16:52". [leaves] is left out
/// when the time is not the itinerary's own (a probe made for now).
String legTransitLine(List<Map<String, dynamic>> rides, {String? leaves}) {
  final String text;
  if (rides.length == 1) {
    final r = rides.first;
    final stops = (r['stopCount'] as num?)?.toInt() ?? 0;
    final headway = (r['headwaySeconds'] as num?)?.toInt() ?? 0;
    text = [
      if (leaves != null) 'leaves $leaves',
      if (stops > 0) '$stops stop${stops == 1 ? '' : 's'}',
      if (headway > 0) 'every ${(headway / 60).round().clamp(1, 999)} min',
    ].join(' · ');
  } else {
    final lines = [
      for (final r in rides) ((r['lineShort'] as String?) ?? '').trim()
    ].where((s) => s.isNotEmpty);
    text = [
      if (lines.isNotEmpty) lines.join(' › '),
      if (leaves != null) 'leaves $leaves',
    ].join(' · ');
  }
  return text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);
}

/// "2.4 km" or "800 m", with Google's "via …" when it has one.
String legDistanceLine(double metres, String? description) {
  final d = metres >= 1000
      ? '${(metres / 1000).toStringAsFixed(1)} km'
      : '${metres.round()} m';
  final via = description?.trim() ?? '';
  return via.isEmpty ? d : '$d · $via';
}

/// A leg as one line on the day's list (board App-09): "20 MIN WALK",
/// "12 MIN DRIVE", "BUS 206 · 15 MIN", "2 RIDES · 40 MIN"; no route found
/// is "NO ROUTE · 168 M". The leg sheet holds the rest.
String legListLabel({
  required String mode,
  required List<Map<String, dynamic>>? rides,
  required Duration? duration,
  required double metres,
}) {
  if (mode == 'direct') {
    final distance = metres >= 1000
        ? '${(metres / 1000).toStringAsFixed(1)} KM'
        : '${metres.round()} M';
    return 'NO ROUTE · $distance';
  }
  final title = legModeTitle(mode, rides);
  if (duration == null || duration == Duration.zero) return title;
  final time = capsDuration(duration);
  return mode == 'transit' ? '$title · $time' : '$time $title';
}
