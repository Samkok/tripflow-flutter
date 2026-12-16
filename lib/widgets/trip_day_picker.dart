import 'package:flutter/material.dart';

import '../core/haptics.dart';
import '../core/lines.dart';
import '../utils/trip_day_labels.dart';
import '../utils/trip_dates.dart';
import 'lines_kit.dart';

/// Day picker for trips without dates: a list of "Day 1 … Day N" instead
/// of a calendar. [days] is the trip's day list ([contiguousTripDates]);
/// [marked] days show a dot (they already hold places); [selected] is
/// pre-highlighted. Returns the picked day (a date on the anchor) or null
/// when dismissed.
Future<DateTime?> showTripDayPicker(
  BuildContext context, {
  required List<DateTime> days,
  required DayLabeler labeler,
  DateTime? selected,
  Set<DateTime> marked = const {},
  String title = 'Pick a day',
}) {
  return showLinesSheet<DateTime>(
    context,
    eyebrow: 'No dates yet · days are numbered',
    title: title,
    titleSize: 32,
    builder: (ctx) => _DayList(
      days: days,
      labeler: labeler,
      selected: selected == null ? null : dayKey(selected),
      marked: {for (final d in marked) dayKey(d)},
    ),
  );
}

/// Two-step range picker (first day, then last day) for a stay on a trip
/// without dates. Returns null when either step is dismissed.
Future<DateTimeRange?> showTripDayRangePicker(
  BuildContext context, {
  required List<DateTime> days,
  required DayLabeler labeler,
  DateTimeRange? initial,
}) async {
  final first = await showTripDayPicker(
    context,
    days: days,
    labeler: labeler,
    selected: initial?.start,
    title: 'First day of the stay',
  );
  if (first == null || !context.mounted) return null;
  final after = days.where((d) => !dayKey(d).isBefore(first)).toList();
  final initialEnd = initial != null && !dayKey(initial.end).isBefore(first)
      ? initial.end
      : first;
  final last = await showTripDayPicker(
    context,
    days: after,
    labeler: labeler,
    selected: initialEnd,
    title: 'Last day of the stay',
  );
  if (last == null) return null;
  return DateTimeRange(start: first, end: last);
}

/// The days as Lines rows: the day's colour square with its number,
/// "DAY 3", "Has places", a tick on the current one.
class _DayList extends StatelessWidget {
  final List<DateTime> days;
  final DayLabeler labeler;
  final DateTime? selected;
  final Set<DateTime> marked;

  const _DayList({
    required this.days,
    required this.labeler,
    required this.selected,
    required this.marked,
  });

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return ConstrainedBox(
      constraints:
          BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.55),
      child: ListView.separated(
        shrinkWrap: true,
        itemCount: days.length,
        separatorBuilder: (_, __) =>
            Divider(height: 1, thickness: 1, color: p.rule),
        itemBuilder: (context, i) {
          final day = dayKey(days[i]);
          final isSelected = selected != null && day == selected;
          final n = labeler.dayNumber(day);
          return InkWell(
            key: Key('trip-day-$n'),
            onTap: () {
              AppHaptics.tick();
              Navigator.of(context).pop(day);
            },
            child: Container(
              color: isSelected ? p.pale : null,
              constraints: const BoxConstraints(minHeight: 56),
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
              child: Row(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: p.day(n - 1),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text('$n',
                        style: LinesType.heading(Colors.white, size: 17)),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(labeler(day).toUpperCase(),
                            style: LinesType.heading(p.ink, size: 19)),
                        if (marked.contains(day))
                          Text('Has places',
                              style: LinesType.body(p.quiet, size: 13)),
                      ],
                    ),
                  ),
                  if (isSelected)
                    Icon(Icons.check_rounded, color: p.actionText, size: 22),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
