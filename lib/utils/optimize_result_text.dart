import '../services/timing_simulation.dart';

/// The words on the card after Optimize (board App-08).

/// A travel time beside its bar: "41 min", "1 h 01", "2 h".
String resultDuration(Duration d) {
  final m = d.inMinutes;
  if (m < 60) return '$m min';
  final rest = m % 60;
  return rest == 0
      ? '${m ~/ 60} h'
      : '${m ~/ 60} h ${rest.toString().padLeft(2, '0')}';
}

/// The badge: "40 MIN SAVED", "1 H 05 SAVED".
String savedBadge(Duration saved) =>
    '${resultDuration(saved).toUpperCase()} SAVED';

/// A span inside a button: "30 MIN", "1 H", "1 H 15 MIN".
String _span(Duration d) {
  final m = d.inMinutes.abs();
  final h = m ~/ 60;
  final rest = m % 60;
  if (h == 0) return '$rest MIN';
  return rest == 0 ? '$h H' : '$h H $rest MIN';
}

/// The start-time fix: "START 1 H EARLIER", "START 30 MIN LATER".
String startShiftLabel(DateTime from, DateTime to) {
  final shift = to.difference(from);
  return shift.isNegative
      ? 'START ${_span(shift)} EARLIER'
      : 'START ${_span(shift)} LATER';
}

/// The move fix: "MOVE TO DAY 4", or "MOVE TO NEXT DAY" past the trip's
/// last day (or on a day off the plan).
String moveLabel(int? nextDayNumber) =>
    nextDayNumber == null ? 'MOVE TO NEXT DAY' : 'MOVE TO DAY $nextDayNumber';

/// A timing problem in two lines (board App-08): what is wrong with the
/// place, then what the day's start leads to. "Tōfuku-ji closes 4:00 PM" /
/// "With a 1:00 PM start you would arrive at 4:00 PM." [clock] writes a
/// time as the phone shows times; [start] is the day's start so written.
({String title, String line}) timingProblemText({
  required String name,
  required StopTiming stop,
  required String start,
  required String Function(DateTime) clock,
}) {
  final w = stop.warnings.first;
  final arrive = 'With a $start start you would arrive at '
      '${clock(stop.arrival)}.';
  switch (w.kind) {
    case WarningKind.closedOnArrival:
      final overrun = w.overrun;
      return (
        title: overrun == null
            ? '$name is closed when you arrive'
            : '$name closes ${clock(stop.arrival.subtract(overrun))}',
        line: arrive,
      );
    case WarningKind.willOverrunClose:
      final overrun = w.overrun;
      return (
        title: overrun == null
            ? '$name closes during your stay'
            : '$name closes ${clock(stop.departure.subtract(overrun))}',
        line: 'With a $start start you would arrive at '
            '${clock(stop.arrival)} and stay past closing.',
      );
    case WarningKind.missesSetTime:
      final late = w.overrun;
      return (
        title: late == null
            ? '$name misses its set time'
            : '$name is held at ${clock(stop.arrival.subtract(late))}',
        line: arrive,
      );
    case WarningKind.notOpenYet:
      final wait = w.wait;
      return (
        title: wait == null
            ? '$name is not open yet'
            : '$name opens at ${clock(stop.arrival.add(wait))}',
        line: arrive,
      );
    case WarningKind.closedAllDay:
      return (
        title: '$name is closed that day',
        line: 'Move it to another day.',
      );
  }
}
