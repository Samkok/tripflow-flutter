import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../core/haptics.dart';
import '../core/lines.dart';
import 'lines_kit.dart';

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// One month of days in the Lines look: square cells, the picked range as
/// a pale band with its two ends filled in the action colour, today edged
/// in ink, days with places marked by a dot, days outside
/// [firstDate]..[lastDate] greyed and not tappable.
class LinesMonthGrid extends StatelessWidget {
  const LinesMonthGrid({
    super.key,
    required this.month,
    required this.firstDate,
    required this.lastDate,
    required this.onTap,
    this.start,
    this.end,
    this.band,
    this.marked = const {},
    this.cellHeight = 46,
  });

  /// Any day of the month to draw.
  final DateTime month;
  final DateTime firstDate;
  final DateTime lastDate;
  final ValueChanged<DateTime> onTap;

  /// The pick: one day ([end] null or equal) or a range.
  final DateTime? start;
  final DateTime? end;

  /// A range drawn as a quiet band only (the trip's dates behind a
  /// single-day pick).
  final DateTimeRange? band;

  /// Days that carry a dot (days with places).
  final Set<DateTime> marked;
  final double cellHeight;

  /// 0 = Sunday, as [MaterialLocalizations.firstDayOfWeekIndex].
  static int firstWeekday(BuildContext context) =>
      MaterialLocalizations.of(context).firstDayOfWeekIndex;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final first = DateTime(month.year, month.month, 1);
    final days = DateTime(month.year, month.month + 1, 0).day;
    final lead = (first.weekday % 7 - firstWeekday(context) + 7) % 7;
    final rows = ((lead + days) / 7).ceil();
    final today = _day(DateTime.now());
    final s = start == null ? null : _day(start!);
    final e = end == null ? s : _day(end!);
    final lo = _day(firstDate);
    final hi = _day(lastDate);

    Widget cell(int index) {
      final n = index - lead + 1;
      if (n < 1 || n > days) return const SizedBox.shrink();
      final date = DateTime(month.year, month.month, n);
      final enabled = !date.isBefore(lo) && !date.isAfter(hi);
      final isEnd = s != null && (date == s || date == e);
      final inPick = s != null &&
          e != null &&
          !date.isBefore(s) &&
          !date.isAfter(e) &&
          s != e;
      final inBand = band != null &&
          !date.isBefore(_day(band!.start)) &&
          !date.isAfter(_day(band!.end));
      // The band runs on between cells and stops half way into the pick's
      // own two ends.
      final fg = isEnd
          ? p.onAction
          : enabled
              ? p.ink
              : p.quiet.withValues(alpha: 0.45);
      return Semantics(
        button: enabled,
        selected: isEnd,
        label: DateFormat('EEEE d MMMM y').format(date),
        excludeSemantics: true,
        child: GestureDetector(
          key: Key('cal-${DateFormat('yyyy-MM-dd').format(date)}'),
          behavior: HitTestBehavior.opaque,
          onTap: enabled ? () => onTap(date) : null,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (inBand && !inPick)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: ColoredBox(color: p.pale),
                ),
              if (inPick)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                            child: ColoredBox(
                                color: date != s
                                    ? p.paleStrong
                                    : Colors.transparent)),
                        Expanded(
                            child: ColoredBox(
                                color: date != e
                                    ? p.paleStrong
                                    : Colors.transparent)),
                      ]),
                ),
              Center(
                child: Container(
                  width: 40,
                  height: cellHeight - 8,
                  decoration: BoxDecoration(
                    color: isEnd ? p.action : null,
                    borderRadius: BorderRadius.circular(4),
                    border: !isEnd && date == today
                        ? Border.all(color: p.ink, width: 1.5)
                        : null,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        '$n',
                        style: LinesType.body(fg,
                            size: 16,
                            weight: isEnd || date == today
                                ? FontWeight.w700
                                : FontWeight.w500),
                      ),
                      if (marked.contains(date))
                        Container(
                          width: 5,
                          height: 5,
                          margin: const EdgeInsets.only(top: 2),
                          decoration: BoxDecoration(
                            color: isEnd ? p.onAction : p.actionText,
                            shape: BoxShape.circle,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var r = 0; r < rows; r++)
          SizedBox(
            height: cellHeight,
            child: Row(children: [
              for (var c = 0; c < 7; c++) Expanded(child: cell(r * 7 + c)),
            ]),
          ),
      ],
    );
  }
}

/// The weekday letters over a [LinesMonthGrid], from the locale's first
/// day of the week.
class LinesWeekdayRow extends StatelessWidget {
  const LinesWeekdayRow({super.key});

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final names = MaterialLocalizations.of(context).narrowWeekdays;
    final first = LinesMonthGrid.firstWeekday(context);
    return SizedBox(
      height: 28,
      child: Row(children: [
        for (var i = 0; i < 7; i++)
          Expanded(
            child: Center(
              child: Text(names[(first + i) % 7],
                  style: LinesType.eyebrow(p.quiet, size: 13)),
            ),
          ),
      ]),
    );
  }
}

String _short(DateTime d) => DateFormat('EEE d MMM').format(d).toUpperCase();

/// "14–17 APR", "28 APR – 2 MAY", "30 DEC 2026 – 2 JAN 2027".
String linesRangeLabel(DateTime a, DateTime b) {
  if (a.year != b.year) {
    return '${DateFormat('d MMM y').format(a)} – '
            '${DateFormat('d MMM y').format(b)}'
        .toUpperCase();
  }
  if (a.month == b.month) {
    return a.day == b.day
        ? DateFormat('d MMM').format(a).toUpperCase()
        : '${a.day}–${DateFormat('d MMM').format(b)}'.toUpperCase();
  }
  return '${DateFormat('d MMM').format(a)} – ${DateFormat('d MMM').format(b)}'
      .toUpperCase();
}

/// Pick a start and an end day in a Lines sheet: the months scroll, the
/// first tap is the start, the next tap on or after it the end (a tap
/// before it starts again). Returns null when closed.
Future<DateTimeRange?> showLinesDateRangePicker(
  BuildContext context, {
  required DateTime firstDate,
  required DateTime lastDate,
  DateTimeRange? initial,
  String eyebrow = 'Dates',
  String title = 'When is the trip?',
  String confirmLabel = 'Save',
}) {
  return showLinesSheet<DateTimeRange>(
    context,
    eyebrow: eyebrow,
    title: title,
    titleSize: 32,
    builder: (_) => LinesRangePickerBody(
      firstDate: firstDate,
      lastDate: lastDate,
      initial: initial,
      confirmLabel: confirmLabel,
    ),
  );
}

/// The body of [showLinesDateRangePicker].
class LinesRangePickerBody extends StatefulWidget {
  const LinesRangePickerBody({
    super.key,
    required this.firstDate,
    required this.lastDate,
    this.initial,
    this.confirmLabel = 'Save',
  });

  final DateTime firstDate;
  final DateTime lastDate;
  final DateTimeRange? initial;
  final String confirmLabel;

  @override
  State<LinesRangePickerBody> createState() => _LinesRangePickerBodyState();
}

class _LinesRangePickerBodyState extends State<LinesRangePickerBody> {
  DateTime? _start;
  DateTime? _end;
  late final ScrollController _scroll;
  late final List<DateTime> _months;
  static const _monthHeight = 30 + 6 * 46.0 + 16;

  @override
  void initState() {
    super.initState();
    final i = widget.initial;
    if (i != null) {
      _start = _day(i.start);
      _end = _day(i.end);
    }
    final lo = DateTime(widget.firstDate.year, widget.firstDate.month);
    final hi = DateTime(widget.lastDate.year, widget.lastDate.month);
    _months = [
      for (var m = lo; !m.isAfter(hi); m = DateTime(m.year, m.month + 1)) m,
    ];
    final focus = _start ?? _day(DateTime.now());
    final at = _months
        .indexWhere((m) => m.year == focus.year && m.month == focus.month);
    // Opens on the month of the current pick, or this month.
    _scroll =
        ScrollController(initialScrollOffset: (at < 0 ? 0 : at) * _monthHeight);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _tap(DateTime d) {
    AppHaptics.tick();
    setState(() {
      if (_start == null || _end != null || d.isBefore(_start!)) {
        _start = d;
        _end = null;
      } else {
        _end = d;
      }
    });
  }

  Widget _box(String label, DateTime? d, {required bool active, Key? key}) {
    final p = LinesPalette.of(context);
    return Expanded(
      child: Container(
        key: key,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 9),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
              color: active ? p.action : p.rule, width: active ? 2.5 : 1.5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label.toUpperCase(),
                style: LinesType.eyebrow(p.quiet, size: 12)),
            const SizedBox(height: 2),
            Text(d == null ? 'Pick a day' : _short(d),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: d == null
                    ? LinesType.body(p.quiet, size: 16)
                    : LinesType.heading(p.ink, size: 20)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final h = MediaQuery.sizeOf(context).height;
    final end = _end;
    final start = _start;
    final days = start != null && end != null
        ? DateTime.utc(end.year, end.month, end.day)
                .difference(DateTime.utc(start.year, start.month, start.day))
                .inDays +
            1
        : null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          _box('From', start,
              active: start == null || end != null,
              key: const Key('range-from')),
          const SizedBox(width: 10),
          _box('To', end,
              active: start != null && end == null, key: const Key('range-to')),
        ]),
        const SizedBox(height: 8),
        const LinesWeekdayRow(),
        Divider(height: 1, thickness: 1, color: p.rule),
        SizedBox(
          height: (h * 0.42).clamp(260.0, 460.0),
          child: ListView.builder(
            controller: _scroll,
            key: const Key('range-months'),
            itemCount: _months.length,
            itemExtent: _monthHeight,
            itemBuilder: (context, i) {
              final m = _months[i];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 10),
                  Text(DateFormat('MMMM y').format(m).toUpperCase(),
                      style: LinesType.heading(p.ink, size: 18)),
                  const SizedBox(height: 2),
                  LinesMonthGrid(
                    month: m,
                    firstDate: widget.firstDate,
                    lastDate: widget.lastDate,
                    start: start,
                    end: end,
                    onTap: _tap,
                  ),
                ],
              );
            },
          ),
        ),
        Divider(height: 1, thickness: 1, color: p.rule),
        const SizedBox(height: 12),
        LinesButton(
          key: const Key('range-save'),
          label: start == null
              ? widget.confirmLabel
              : end == null
                  ? 'Now pick the last day'
                  : '${widget.confirmLabel} · ${linesRangeLabel(start, end)}'
                      '${days == null ? '' : ' · $days ${days == 1 ? 'DAY' : 'DAYS'}'}',
          onPressed: start != null && end != null
              ? () => Navigator.of(context)
                  .pop(DateTimeRange(start: start, end: end))
              : null,
        ),
      ],
    );
  }
}

/// Pick one day in a Lines sheet: a month at a time, with the trip's
/// dates as a quiet band and a dot on each day with places. Returns null
/// when closed.
Future<DateTime?> showLinesDatePicker(
  BuildContext context, {
  required DateTime initialDate,
  required DateTime firstDate,
  required DateTime lastDate,
  Set<DateTime> marked = const {},
  DateTimeRange? band,
  String eyebrow = 'Date',
  String title = 'Which day?',
  String confirmLabel = 'Pick',
}) {
  return showLinesSheet<DateTime>(
    context,
    eyebrow: eyebrow,
    title: title,
    titleSize: 32,
    builder: (_) => LinesDatePickerBody(
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
      marked: {for (final d in marked) _day(d)},
      band: band,
      confirmLabel: confirmLabel,
    ),
  );
}

/// The body of [showLinesDatePicker].
class LinesDatePickerBody extends StatefulWidget {
  const LinesDatePickerBody({
    super.key,
    required this.initialDate,
    required this.firstDate,
    required this.lastDate,
    this.marked = const {},
    this.band,
    this.confirmLabel = 'Pick',
  });

  final DateTime initialDate;
  final DateTime firstDate;
  final DateTime lastDate;
  final Set<DateTime> marked;
  final DateTimeRange? band;
  final String confirmLabel;

  @override
  State<LinesDatePickerBody> createState() => _LinesDatePickerBodyState();
}

class _LinesDatePickerBodyState extends State<LinesDatePickerBody> {
  late DateTime _picked = _day(widget.initialDate);
  late DateTime _month = DateTime(_picked.year, _picked.month);

  bool get _canBack => DateTime(_month.year, _month.month)
      .isAfter(DateTime(widget.firstDate.year, widget.firstDate.month));
  bool get _canNext => DateTime(_month.year, _month.month)
      .isBefore(DateTime(widget.lastDate.year, widget.lastDate.month));

  Widget _arrow(IconData icon, String tip, VoidCallback? onTap, Key key) {
    final p = LinesPalette.of(context);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(4),
      side: BorderSide(color: onTap == null ? p.rule : p.ink, width: 2),
    );
    return Material(
      key: key,
      color: p.surface,
      shape: shape,
      child: InkWell(
        customBorder: shape,
        onTap: onTap,
        child: Tooltip(
          message: tip,
          child: SizedBox(
            width: 44,
            height: 44,
            child: Icon(icon, color: onTap == null ? p.rule : p.ink),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          _arrow(
              Icons.chevron_left_rounded,
              'Previous month',
              _canBack
                  ? () => setState(
                      () => _month = DateTime(_month.year, _month.month - 1))
                  : null,
              const Key('cal-prev')),
          Expanded(
            child: Center(
              child: Text(DateFormat('MMMM y').format(_month).toUpperCase(),
                  key: const Key('cal-month'),
                  style: LinesType.heading(p.ink, size: 20)),
            ),
          ),
          _arrow(
              Icons.chevron_right_rounded,
              'Next month',
              _canNext
                  ? () => setState(
                      () => _month = DateTime(_month.year, _month.month + 1))
                  : null,
              const Key('cal-next')),
        ]),
        const SizedBox(height: 8),
        const LinesWeekdayRow(),
        LinesMonthGrid(
          month: _month,
          firstDate: widget.firstDate,
          lastDate: widget.lastDate,
          start: _picked,
          band: widget.band,
          marked: widget.marked,
          onTap: (d) {
            AppHaptics.tick();
            setState(() => _picked = d);
          },
        ),
        if (widget.marked.isNotEmpty || widget.band != null) ...[
          const SizedBox(height: 6),
          Row(children: [
            if (widget.band != null) ...[
              Container(width: 18, height: 10, color: p.pale),
              const SizedBox(width: 6),
              Text('Trip dates', style: LinesType.body(p.quiet, size: 13)),
              const SizedBox(width: 16),
            ],
            if (widget.marked.isNotEmpty) ...[
              Container(
                width: 6,
                height: 6,
                decoration:
                    BoxDecoration(color: p.actionText, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
              Text('Has places', style: LinesType.body(p.quiet, size: 13)),
            ],
          ]),
        ],
        const SizedBox(height: 14),
        LinesButton(
          key: const Key('cal-pick'),
          label: '${widget.confirmLabel} · ${_short(_picked)}',
          onPressed: () => Navigator.of(context).pop(_picked),
        ),
      ],
    );
  }
}
