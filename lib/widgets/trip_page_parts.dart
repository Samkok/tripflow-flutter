import 'package:flutter/material.dart';

import '../core/lines.dart';

/// The pieces of the trip page (Lines board App-03) and of a day's own
/// page (App-06): a day as one short row with its little line of stops,
/// the "To sort" row, and the title of a day's page.

/// The square with a day's number, on the day's colour.
class DayNumberSquare extends StatelessWidget {
  final int number;
  final Color color;
  final double size;

  const DayNumberSquare({
    super.key,
    required this.number,
    required this.color,
    this.size = 26,
  });

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        '$number',
        style: LinesType.button(p.onDay(color), size: size * 0.6)
            .copyWith(height: 1),
      ),
    );
  }
}

/// A small label, as "2 OF 4 DAYS IN ORDER" beside the dates: a cyan
/// chip in colour B.
class LinesOutlineChip extends StatelessWidget {
  final String label;

  const LinesOutlineChip(this.label, {super.key});

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: p.accent,
        border: Border.all(color: p.accent, width: 1.5),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(label, style: LinesType.eyebrow(p.onAccent, size: 12)),
    );
  }
}

/// A day's stops as circles on a straight line, under its row: solid in
/// the day's colour once the day is a route, dashed and pale before, a
/// grey rule when the day has nothing yet. Done stops are filled.
class DayStopsLine extends StatelessWidget {
  final Color color;

  /// One entry per place on the day, in its order: true when done.
  final List<bool> done;
  final bool routed;

  const DayStopsLine({
    super.key,
    required this.color,
    required this.done,
    required this.routed,
  });

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return SizedBox(
      height: 16,
      width: double.infinity,
      child: CustomPaint(
        painter: _DayStopsPainter(
          color: done.isEmpty
              ? p.rule
              : (routed ? color : color.withValues(alpha: 0.42)),
          fill: p.surface,
          done: done,
          dashed: done.isNotEmpty && !routed,
        ),
      ),
    );
  }
}

class _DayStopsPainter extends CustomPainter {
  final Color color;
  final Color fill;
  final List<bool> done;
  final bool dashed;

  _DayStopsPainter({
    required this.color,
    required this.fill,
    required this.done,
    required this.dashed,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final n = done.length;
    // Many stops on a narrow phone: smaller circles, never touching.
    final r = n > 12 ? 4.5 : 6.5;
    final line = Paint()
      ..color = color
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke;
    final from = n == 0 ? 0.0 : r;
    final to = size.width - (n == 0 ? 0 : r);
    if (dashed) {
      const dash = 7.0, gap = 5.0;
      for (var x = from; x < to; x += dash + gap) {
        canvas.drawLine(
            Offset(x, y), Offset((x + dash).clamp(from, to), y), line);
      }
    } else {
      canvas.drawLine(Offset(from, y), Offset(to, y), line);
    }
    if (n == 0) return;
    final ring = Paint()
      ..color = color
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke;
    final inside = Paint()..color = fill;
    final filled = Paint()..color = color;
    for (var i = 0; i < n; i++) {
      final x = n == 1 ? from : from + (to - from) * i / (n - 1);
      final c = Offset(x, y);
      canvas.drawCircle(c, r, done[i] ? filled : inside);
      canvas.drawCircle(c, r, ring);
    }
  }

  @override
  bool shouldRepaint(_DayStopsPainter old) =>
      old.color != color ||
      old.fill != fill ||
      old.dashed != dashed ||
      old.done.length != done.length ||
      !Iterable.generate(done.length).every((i) => old.done[i] == done[i]);
}

/// What sits at the end of a day's row.
enum DayRowEnd {
  /// The day's page.
  open,

  /// Optimize, in the day's colour: the day has places not in order.
  optimize,

  /// Add a place: the day has none yet.
  add,
}

/// One day on the trip page: its number on its colour, the date, one line
/// saying what it holds, and its stops as a little line. Tapping it opens
/// the day's page.
class DayRow extends StatelessWidget {
  final int number;
  final Color color;
  final String title;
  final bool isToday;
  final String line;
  final List<bool> done;
  final bool routed;
  final DayRowEnd end;
  final VoidCallback onTap;
  final VoidCallback? onOptimize;
  final VoidCallback? onAdd;

  /// Under the day's line: what this day asks for now (flow A): the places
  /// missed on a day that has passed, or Remove day on an empty last day.
  final Widget? footer;

  /// Colour B: a pale band in the day's colour behind the row, edge to
  /// edge of the page (the day that wants you next).
  final Color? tint;

  /// How far the page pads its rows; the band reaches past it.
  static const double pageInset = 16;

  const DayRow({
    super.key,
    this.tint,
    required this.number,
    required this.color,
    required this.title,
    required this.isToday,
    required this.line,
    required this.done,
    required this.routed,
    required this.end,
    required this.onTap,
    this.onOptimize,
    this.onAdd,
    this.footer,
  });

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final Widget trailing = switch (end) {
      DayRowEnd.optimize when onOptimize != null => Material(
          key: ValueKey('day-row-optimize-$number'),
          color: color,
          borderRadius: BorderRadius.circular(3),
          child: InkWell(
            onTap: onOptimize,
            borderRadius: BorderRadius.circular(3),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              child: Text('OPTIMIZE',
                  style: LinesType.button(p.onDay(color), size: 14)
                      .copyWith(height: 1.1)),
            ),
          ),
        ),
      DayRowEnd.add when onAdd != null => IconButton(
          key: ValueKey('day-row-add-$number'),
          onPressed: onAdd,
          icon: Icon(Icons.add_rounded, color: p.ink),
          iconSize: 26,
          visualDensity: VisualDensity.compact,
          tooltip: 'Add a place on this day',
        ),
      _ => Padding(
          padding: const EdgeInsets.all(8),
          child: Icon(Icons.arrow_forward_rounded, color: p.ink, size: 24),
        ),
    };
    final row = InkWell(
      key: ValueKey('day-row-$number'),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(0, 16, 0, 16),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: p.rule, width: 1)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: DayNumberSquare(number: number, color: color),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              title.toUpperCase(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: LinesType.heading(p.ink, size: 22)
                                  .copyWith(height: 1.1),
                            ),
                          ),
                          if (isToday) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: p.action,
                                borderRadius: BorderRadius.circular(3),
                              ),
                              child: Text('TODAY',
                                  style:
                                      LinesType.eyebrow(p.onAction, size: 11)),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        line,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: LinesType.body(p.quiet, size: 13),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                trailing,
              ],
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.only(left: 38, right: 4),
              child: DayStopsLine(color: color, done: done, routed: routed),
            ),
            if (footer != null) ...[
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.only(left: 38),
                child: footer!,
              ),
            ],
          ],
        ),
      ),
    );
    final band = tint;
    if (band == null) return row;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: -pageInset,
          right: -pageInset,
          top: 0,
          bottom: 0,
          child: ColoredBox(key: ValueKey('day-row-band-$number'), color: band),
        ),
        row,
      ],
    );
  }
}

/// A pale band on the trip page: a heading, one quiet line, an optional
/// button on the right. The whole band can open something.
class _PaleBand extends StatelessWidget {
  final String heading;
  final Color headingColor;
  final String line;
  final Widget? button;
  final VoidCallback? onTap;

  const _PaleBand({
    super.key,
    required this.heading,
    required this.headingColor,
    required this.line,
    this.button,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Material(
      color: p.pale,
      borderRadius: BorderRadius.circular(4),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(heading,
                        style: LinesType.heading(headingColor, size: 20)
                            .copyWith(height: 1.1)),
                    const SizedBox(height: 2),
                    Text(line, style: LinesType.body(p.quiet, size: 13)),
                  ],
                ),
              ),
              if (onTap != null && button == null)
                Icon(Icons.arrow_forward_rounded, color: p.ink, size: 24),
              if (button != null) ...[
                const SizedBox(width: 8),
                button!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// "To sort": the trip's places that are on no day yet, with Add a place.
/// With places waiting, the band opens them, and [onSort] (Sort into days)
/// sits on it, beside a small + (flow A: Sort into days appears only when
/// there is something to sort).
class ToSortRow extends StatelessWidget {
  final int count;
  final VoidCallback? onOpen;
  final VoidCallback? onAdd;
  final VoidCallback? onSort;

  const ToSortRow(
      {super.key, required this.count, this.onOpen, this.onAdd, this.onSort});

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final sorting = count > 0 && onSort != null;
    final Widget? button;
    if (sorting) {
      button = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FilledButton.icon(
            key: const ValueKey('to-sort-sort'),
            onPressed: onSort,
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            icon: const Icon(Icons.auto_awesome_rounded, size: 16),
            label: Text('SORT INTO DAYS',
                style: LinesType.button(p.onAction, size: 14)),
          ),
          if (onAdd != null) ...[
            const SizedBox(width: 6),
            LinesSquareButton(
              key: const ValueKey('to-sort-add'),
              icon: Icons.add_rounded,
              tooltip: 'Add a place',
              onTap: onAdd,
              size: 44,
            ),
          ],
        ],
      );
    } else if (onAdd != null) {
      button = OutlinedButton.icon(
        key: const ValueKey('to-sort-add'),
        onPressed: onAdd,
        style: OutlinedButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          side: BorderSide(color: p.ink, width: 2),
        ),
        icon: const Icon(Icons.add_rounded, size: 18),
        label: Text('ADD A PLACE', style: LinesType.button(p.ink, size: 14)),
      );
    } else {
      button = null;
    }
    return _PaleBand(
      key: const ValueKey('to-sort-row'),
      heading: 'TO SORT',
      headingColor: p.ink,
      line: count == 0
          ? 'Nothing waiting'
          : sorting
              ? '$count waiting${onOpen == null ? '' : ' ›'}'
              : '$count waiting to go on a day${onOpen == null ? '' : ' ›'}',
      onTap: count == 0 ? null : onOpen,
      button: button,
    );
  }
}

/// "+ ADD DAY 5 · THU 18 APR" at the end of the trip page's days (flow A,
/// board A4): adding a day is wanted at the end of the list.
class AddDayRow extends StatelessWidget {
  const AddDayRow({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return InkWell(
      key: const ValueKey('add-day-row'),
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: p.rule, width: 1)),
        ),
        child: Row(
          children: [
            CustomPaint(
              painter: _DashedBoxPainter(p.actionText),
              child: SizedBox(
                width: 26,
                height: 26,
                child: Icon(Icons.add_rounded, size: 20, color: p.actionText),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(label.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: LinesType.heading(p.actionText, size: 20)
                      .copyWith(height: 1.1)),
            ),
          ],
        ),
      ),
    );
  }
}

/// A quiet underlined action in capitals (the rare ones at the end of the
/// trip page: Sort all days again, Duplicate, Delete, Leave).
class LinesQuietLink extends StatelessWidget {
  const LinesQuietLink({
    super.key,
    required this.label,
    required this.onPressed,
    this.destructive = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final color = destructive ? p.error : p.ink;
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: color,
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        tapTargetSize: MaterialTapTargetSize.padded,
      ),
      child: Text(
        label.toUpperCase(),
        style: LinesType.button(color, size: 15).copyWith(
          decoration: TextDecoration.underline,
          decorationColor: color,
          decorationThickness: 2,
        ),
      ),
    );
  }
}

/// An ended trip's places nobody got to, with Review.
class NotVisitedRow extends StatelessWidget {
  final int count;
  final bool canEdit;
  final VoidCallback onReview;

  const NotVisitedRow({
    super.key,
    required this.count,
    required this.canEdit,
    required this.onReview,
  });

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return _PaleBand(
      key: const ValueKey('not-visited-row'),
      heading: 'NOT VISITED',
      headingColor: p.error,
      line: '$count place${count == 1 ? '' : 's'} you never got to',
      button: OutlinedButton(
        key: const ValueKey('not-visited-review'),
        onPressed: onReview,
        style: OutlinedButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          side: BorderSide(color: p.ink, width: 2),
        ),
        child: Text(canEdit ? 'REVIEW' : 'VIEW',
            style: LinesType.button(p.ink, size: 14)),
      ),
    );
  }
}

/// The top of a day's own page: its number, "DAY 3 · TUE 16 APR" and what
/// it holds.
class DayPageTitle extends StatelessWidget {
  final int number;
  final Color color;
  final String title;
  final String line;
  final bool isToday;

  /// Colour B: the top of the day's page sits on a pale band in its
  /// colour. [bandInsets] says how far the band reaches past the title to
  /// the page's edges and up to the header (which carries the same tint).
  final Color? tint;
  final EdgeInsets bandInsets;

  const DayPageTitle({
    super.key,
    required this.number,
    required this.color,
    required this.title,
    required this.line,
    this.isToday = false,
    this.tint,
    this.bandInsets = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final row = _row(p);
    final band = tint;
    if (band == null) return row;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: -bandInsets.left,
          right: -bandInsets.right,
          top: -bandInsets.top,
          bottom: -bandInsets.bottom,
          child: ColoredBox(key: const ValueKey('day-page-band'), color: band),
        ),
        row,
      ],
    );
  }

  Widget _row(LinesPalette p) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: DayNumberSquare(number: number, color: color, size: 40),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (isToday)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text('TODAY', style: LinesType.eyebrow(p.quiet)),
                ),
              Text(
                title,
                key: const ValueKey('day-page-title'),
                style: LinesType.title(p.ink, size: 30).copyWith(height: 1.05),
              ),
              const SizedBox(height: 3),
              Text(
                line,
                key: const ValueKey('day-page-line'),
                style: LinesType.body(p.quiet, size: 14),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Before a day is a route (App-06): a dashed note in the day's pale
/// colour saying what Optimize will do.
class NoRouteNote extends StatelessWidget {
  final Color color;

  const NoRouteNote({super.key, required this.color});

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final pale = color.withValues(alpha: 0.5);
    return CustomPaint(
      key: const ValueKey('no-route-note'),
      painter: _DashedBoxPainter(pale),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Row(
          children: [
            Icon(Icons.more_horiz_rounded, color: color, size: 26),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'No route yet. Optimize puts these in the best order and '
                'adds travel times.',
                style: LinesType.body(p.ink, size: 13),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DashedBoxPainter extends CustomPainter {
  final Color color;

  _DashedBoxPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    const dash = 6.0, gap = 4.0;
    void dashed(Offset a, Offset b) {
      final length = (b - a).distance;
      final dir = (b - a) / length;
      for (var d = 0.0; d < length; d += dash + gap) {
        final end = d + dash > length ? length : d + dash;
        canvas.drawLine(a + dir * d, a + dir * end, paint);
      }
    }

    final r = Offset.zero & size;
    dashed(r.topLeft, r.topRight);
    dashed(r.topRight, r.bottomRight);
    dashed(r.bottomRight, r.bottomLeft);
    dashed(r.bottomLeft, r.topLeft);
  }

  @override
  bool shouldRepaint(_DashedBoxPainter old) => old.color != color;
}

/// A square icon button in Lines (the map's layers and my-location, the
/// sheet's previous/next day): a 2 px ink border on the surface; greyed
/// when [onTap] is null.
class LinesSquareButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final double size;

  const LinesSquareButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.size = 48,
  });

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final on = onTap != null;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: p.surface,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: on ? p.ink : p.rule, width: 2),
          borderRadius: BorderRadius.circular(4),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: onTap,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(icon, color: on ? p.ink : p.quiet, size: 24),
          ),
        ),
      ),
    );
  }
}
