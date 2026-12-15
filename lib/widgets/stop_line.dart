import 'package:flutter/material.dart';

import '../core/lines.dart';

/// Width of the column the day's line runs down, on the left of every stop
/// row and travel row (Lines mockups: "a day is drawn as a vertical line of
/// stops"). Rows that share the column line up into one line.
const double kStopLineColumn = 34;

/// Where a stop sits on its day's line.
@immutable
class StopLine {
  /// The day's colour.
  final Color color;

  /// The day is a route: the line is solid and the stops carry numbers.
  /// Before Optimize it is dashed and pale, the circles empty.
  final bool routed;

  /// No line above the circle (the day's first row).
  final bool first;

  /// No line below the circle (the day's last row).
  final bool last;

  const StopLine({
    required this.color,
    required this.routed,
    this.first = false,
    this.last = false,
  });

  /// The pale version of [color] used before the day is a route.
  Color get pale => color.withValues(alpha: 0.42);

  Color get lineColor => routed ? color : pale;
}

/// Top of the circle inside a stop row, so the circle sits on the name.
const double kStopCircleTop = 12;
const double kStopCircleSize = 24;

/// Draws a row's piece of the line: above the circle (unless [StopLine.first])
/// and below it (unless [StopLine.last]). With [circle] false the line runs
/// the full height (a travel row between two stops).
class StopLinePainter extends CustomPainter {
  final StopLine line;
  final bool circle;

  const StopLinePainter(this.line, {this.circle = true});

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / 2;
    final paint = Paint()
      ..color = line.lineColor
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.butt;
    void segment(double from, double to) {
      if (to <= from) return;
      if (line.routed) {
        canvas.drawLine(Offset(x, from), Offset(x, to), paint);
        return;
      }
      const dash = 6.0, gap = 5.0;
      for (var y = from; y < to; y += dash + gap) {
        canvas.drawLine(
            Offset(x, y), Offset(x, (y + dash).clamp(from, to)), paint);
      }
    }

    if (!circle) {
      segment(0, size.height);
      return;
    }
    if (!line.first) segment(0, kStopCircleTop);
    if (!line.last) segment(kStopCircleTop + kStopCircleSize, size.height);
  }

  @override
  bool shouldRepaint(StopLinePainter old) =>
      old.line != line || old.circle != circle;
}

/// The circle on the line for one stop. Routed: a ring in the day's colour
/// with the stop's number (a flag for the start). Before Optimize: an empty
/// pale ring. Done: filled with a tick. Skipped: a grey ring with a dash.
class StopCircle extends StatelessWidget {
  final StopLine line;

  /// The visit number; 0 is the route's start (a flag); null = no number.
  final int? number;
  final bool done;
  final bool skipped;

  const StopCircle({
    super.key,
    required this.line,
    this.number,
    this.done = false,
    this.skipped = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final Color ring;
    final Color fill;
    Widget? child;
    if (done) {
      ring = line.color;
      fill = line.color;
      child = Icon(Icons.check_rounded, size: 15, color: p.onDay(line.color));
    } else if (skipped) {
      ring = p.quiet;
      fill = p.surface;
      child = Icon(Icons.remove_rounded, size: 14, color: p.quiet);
    } else if (line.routed && number == 0) {
      ring = line.color;
      fill = p.surface;
      child = Icon(Icons.flag_rounded, size: 13, color: line.color);
    } else if (line.routed && number != null) {
      ring = line.color;
      fill = p.surface;
      child = Text(
        '$number',
        style: LinesType.button(p.ink, size: 13).copyWith(height: 1),
      );
    } else {
      ring = line.pale;
      fill = p.surface;
    }
    return Container(
      width: kStopCircleSize,
      height: kStopCircleSize,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: fill,
        shape: BoxShape.circle,
        border: Border.all(color: ring, width: line.routed || done ? 3 : 2.5),
      ),
      child: child,
    );
  }
}
