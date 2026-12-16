import '../models/location_model.dart';
import '../services/timing_simulation.dart';

/// How a chip beside a stop on the day's list reads: [warn] in the
/// closing yellow, [alert] in red.
enum StopChipTone { warn, alert }

/// How long before closing a stop is left for its closing time to show
/// ("Closes 16:00", board App-09).
const kClosesSoonWindow = Duration(hours: 1);

/// The chip a stop on the day's list carries for its times, or null:
/// what goes wrong with the plan in red ("Closes 4:00 PM" when the stay
/// runs past it or it is closed on arrival, "Closed this day", "Late by
/// 15 min" for a stop held at a time); a wait for it to open, or a
/// closing time within [kClosesSoonWindow] of leaving, in yellow.
/// [closedAllDayShown]: the row already says it might be closed that day
/// (Google lists no hours for it), so no second chip for that.
({String label, StopChipTone tone})? stopTimingChip({
  required LocationModel stop,
  required StopTiming timing,
  required String Function(DateTime) clock,
  bool closedAllDayShown = false,
}) {
  final warnings = [...timing.warnings]
    ..sort((a, b) => b.kind.index.compareTo(a.kind.index));
  if (warnings.isNotEmpty) {
    final w = warnings.first;
    final overrun = w.overrun ?? Duration.zero;
    switch (w.kind) {
      case WarningKind.closedAllDay:
        return closedAllDayShown
            ? null
            : (label: 'Closed this day', tone: StopChipTone.alert);
      case WarningKind.closedOnArrival:
        return (
          label: 'Closes ${clock(timing.arrival.subtract(overrun))}',
          tone: StopChipTone.alert
        );
      case WarningKind.willOverrunClose:
        return (
          label: 'Closes ${clock(timing.departure.subtract(overrun))}',
          tone: StopChipTone.alert
        );
      case WarningKind.missesSetTime:
        return (label: 'Late by ${_short(overrun)}', tone: StopChipTone.alert);
      case WarningKind.notOpenYet:
        final opens = timing.arrival.add(w.wait ?? Duration.zero);
        return (label: 'Opens ${clock(opens)}', tone: StopChipTone.warn);
    }
  }
  final intervals = effectiveHoursIntervalsOn(stop, timing.arrival);
  if (intervals == null) return null;
  for (final iv in intervals) {
    if (timing.arrival.isBefore(iv.open) ||
        !timing.arrival.isBefore(iv.close)) {
      continue;
    }
    final left = iv.close.difference(timing.departure);
    if (!left.isNegative && left <= kClosesSoonWindow) {
      return (label: 'Closes ${clock(iv.close)}', tone: StopChipTone.warn);
    }
  }
  return null;
}

/// "15 min", "1 h 05".
String _short(Duration d) {
  final m = d.inMinutes < 1 ? 1 : d.inMinutes;
  if (m < 60) return '$m min';
  return '${m ~/ 60} h ${(m % 60).toString().padLeft(2, '0')}';
}
