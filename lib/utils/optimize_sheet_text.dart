import '../models/stop_hold.dart';

/// The words on the Optimize sheet (board App-07): what its START and END
/// boxes say, and the note about held stops.

/// A START box's second line: what the start is, then when the day
/// leaves ("Your stay · leave at 1:00 PM").
String optimizeStartLine({
  required bool isStay,
  required bool isCurrentLocation,
  bool isDone = false,
  bool isSkipped = false,
  required String leaveAt,
}) {
  final what = isStay
      ? 'Your stay'
      : isCurrentLocation
          ? 'Where you are'
          : isDone
              ? 'Done, as a starting point only'
              : isSkipped
                  ? 'Skipped, as a starting point only'
                  : 'A stop on this day';
  return '$what · leave at $leaveAt';
}

/// The END box: a picked last stop, back to the stay on a round trip
/// ("Same as start" when the day also starts there), else wherever the
/// route ends.
({String title, String line}) optimizeEndText({
  required bool roundTrip,
  required bool startIsStay,
  String? stayName,
  String? lastStopName,
}) {
  if (lastStopName != null) {
    return (
      title: lastStopName,
      line: roundTrip ? 'Last stop, then back to your stay' : 'The last stop',
    );
  }
  if (roundTrip) {
    return startIsStay
        ? (title: 'Same as start', line: 'Back to your stay')
        : (title: 'Back to your stay', line: stayName ?? 'Your stay');
  }
  return (
    title: 'Where the route ends',
    line: 'The stop farthest from your start',
  );
}

/// "Pontochō is held at 6:00 PM. The route fits around it." for one held
/// stop, "3 stops are held. The route fits around them." for more; null
/// for none. [clock] writes a minute of the day as the phone shows times.
String? optimizeHoldNote(
    List<(String, StopHold)> held, String Function(int minute) clock) {
  if (held.isEmpty) return null;
  if (held.length > 1) {
    return '${held.length} stops are held. The route fits around them.';
  }
  final (name, hold) = held.single;
  final how = switch (hold.kind) {
    HoldKind.first => 'first',
    HoldKind.last => 'last',
    HoldKind.time => 'at ${clock(hold.minute!)}',
  };
  return '$name is held $how. The route fits around it.';
}
