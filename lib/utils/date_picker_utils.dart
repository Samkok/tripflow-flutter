import 'package:flutter/material.dart';
import '../widgets/lines_calendar.dart';

/// A utility class for showing a custom date picker with highlighted dates.
class DatePickerUtils {
  /// Shows a custom date picker dialog that highlights specific dates with a
  /// marker dot. [highlightedDates] are the dates that contain locations.
  /// [highlightRange] (the trip's start→end) renders as a soft contiguous
  /// band behind the day cells, so the trip reads as a row on the calendar.
  static Future<DateTime?> showCustomDatePicker({
    required BuildContext context,
    required DateTime initialDate,
    required DateTime firstDate,
    required DateTime lastDate,
    required Set<DateTime> highlightedDates,
    DateTimeRange? highlightRange,
    String eyebrow = 'Date',
    String title = 'Which day?',
    String confirmLabel = 'Pick',
  }) {
    // The Lines calendar (lines_calendar.dart): one month at a time, the
    // trip's dates as a band, a dot on each day with places.
    return showLinesDatePicker(
      context,
      initialDate: _dateOnly(initialDate),
      firstDate: _dateOnly(firstDate),
      lastDate: _dateOnly(lastDate),
      marked: {for (final d in highlightedDates) _dateOnly(d)},
      band: highlightRange == null
          ? null
          : DateTimeRange(
              start: _dateOnly(highlightRange.start),
              end: _dateOnly(highlightRange.end),
            ),
      eyebrow: eyebrow,
      title: title,
      confirmLabel: confirmLabel,
    );
  }
}

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);
