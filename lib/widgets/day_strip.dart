import 'package:flutter/material.dart';

import '../core/lines.dart';
import 'stop_line.dart';

/// One stop on a [DayStrip].
class DayStripStop {
  final String id;
  final String name;

  /// The visit number (0 = the route's start, a flag); null before Optimize.
  final int? number;
  final bool done;

  /// Travel time from the stop before it on the strip; null when unknown
  /// (before Optimize, or a done stop sits between them).
  final Duration? travelBefore;

  const DayStripStop({
    required this.id,
    required this.name,
    this.number,
    this.done = false,
    this.travelBefore,
  });
}

/// Board App-19: the day as one horizontal line of stops, under the map.
/// The travel time sits over each gap and a short name under each circle.
/// Up to six stops share the width; more scroll sideways.
///
/// With [onAdd] the line ends in a dashed "+" stop labelled Add (board
/// UX-6b): adding to this day sits where the thumb already is.
class DayStrip extends StatelessWidget {
  final List<DayStripStop> stops;
  final Color color;
  final bool routed;
  final ValueChanged<String>? onStopTap;
  final VoidCallback? onAdd;

  const DayStrip({
    super.key,
    required this.stops,
    required this.color,
    required this.routed,
    this.onStopTap,
    this.onAdd,
  });

  static const double height = 66;
  static const double _cell = 66;
  static const double _labelTop = 0;
  static const double _circleTop = 18;
  static const double _nameTop = _circleTop + kStopCircleSize + 6;

  @override
  Widget build(BuildContext context) {
    if (stops.isEmpty) return const SizedBox.shrink();
    final cells = stops.length + (onAdd == null ? 0 : 1);
    return LayoutBuilder(builder: (context, box) {
      final fits = cells <= 6;
      final cell = fits ? box.maxWidth / cells : _cell;
      final strip = SizedBox(
        width: cell * cells,
        height: height,
        child: _strip(context, cell),
      );
      if (fits) return strip;
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: strip,
      );
    });
  }

  Widget _strip(BuildContext context, double cell) {
    final p = LinesPalette.of(context);
    final line = StopLine(color: color, routed: routed);
    double centre(int i) => (i + 0.5) * cell;
    const lineY = _circleTop + kStopCircleSize / 2;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (stops.length > 1)
          Positioned(
            left: centre(0),
            width: centre(stops.length - 1) - centre(0),
            top: lineY - (routed ? 1.5 : 1),
            height: routed ? 3 : 2,
            child: ColoredBox(color: routed ? color : line.pale),
          ),
        for (var i = 1; i < stops.length; i++)
          if (stops[i].travelBefore != null)
            Positioned(
              left: centre(i - 1),
              width: cell,
              top: _labelTop,
              child: Text(
                _minutes(stops[i].travelBefore!),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.clip,
                style: LinesType.body(p.quiet, size: 12),
              ),
            ),
        for (var i = 0; i < stops.length; i++) ...[
          Positioned(
            left: centre(i) - kStopCircleSize / 2,
            top: _circleTop,
            child: GestureDetector(
              key: ValueKey('day-strip-stop-${stops[i].id}'),
              behavior: HitTestBehavior.opaque,
              onTap: onStopTap == null ? null : () => onStopTap!(stops[i].id),
              child: Semantics(
                button: onStopTap != null,
                label: stops[i].name,
                child: StopCircle(
                  line: line,
                  number: stops[i].number,
                  done: stops[i].done,
                ),
              ),
            ),
          ),
          Positioned(
            left: centre(i) - cell / 2 + 2,
            width: cell - 4,
            top: _nameTop,
            child: Text(
              shortStopName(stops[i].name),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: LinesType.body(p.ink, size: 12),
            ),
          ),
        ],
        if (onAdd != null) ..._addStop(context, cell, centre),
      ],
    );
  }

  /// The "+" stop after the last one: a dashed link, a dashed ring, "Add".
  List<Widget> _addStop(
      BuildContext context, double cell, double Function(int) centre) {
    final p = LinesPalette.of(context);
    final i = stops.length;
    const lineY = _circleTop + kStopCircleSize / 2;
    return [
      Positioned(
        left: centre(i - 1) + kStopCircleSize / 2,
        width: cell - kStopCircleSize,
        top: lineY - 1,
        height: 2,
        child: CustomPaint(painter: _DashPainter(p.ink)),
      ),
      Positioned(
        left: centre(i) - cell / 2,
        width: cell,
        top: _circleTop - 10,
        height: height - _circleTop + 10,
        child: Semantics(
          button: true,
          label: 'Add a place to this day',
          child: InkWell(
            key: const ValueKey('day-strip-add'),
            onTap: onAdd,
            borderRadius: BorderRadius.circular(6),
            child: Column(
              children: [
                const SizedBox(height: 10),
                CustomPaint(
                  painter: _DashedRingPainter(p.ink),
                  child: SizedBox.square(
                    dimension: kStopCircleSize,
                    child: Icon(Icons.add_rounded, size: 16, color: p.ink),
                  ),
                ),
                const SizedBox(height: 6),
                Text('Add',
                    style: LinesType.body(p.ink,
                        size: 12, weight: FontWeight.w600)),
              ],
            ),
          ),
        ),
      ),
    ];
  }

  static String _minutes(Duration d) {
    final m = d.inMinutes < 1 ? 1 : d.inMinutes;
    if (m < 60) return '$m min';
    final h = m ~/ 60;
    final rest = m % 60;
    return rest == 0 ? '$h h' : '$h h ${rest.toString().padLeft(2, '0')}';
  }
}

/// A place's name short enough for the strip: "Bukchon Hanok Village"
/// reads "Bukchon"; short names stay whole.
String shortStopName(String name) {
  final head = name.split(RegExp(r'[,(–-]')).first.trim();
  if (head.length <= 11) return head.isEmpty ? name : head;
  final words = head.split(RegExp(r'\s+'));
  if (words.first.length >= 4) return words.first;
  return words.take(2).join(' ');
}

/// A dashed horizontal line across the painter's width.
class _DashPainter extends CustomPainter {
  _DashPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2;
    const dash = 4.0, gap = 4.0;
    final y = size.height / 2;
    for (var x = 4.0; x < size.width - 4; x += dash + gap) {
      canvas.drawLine(Offset(x, y),
          Offset((x + dash).clamp(0, size.width - 4).toDouble(), y), paint);
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => old.color != color;
}

/// A dashed ring filling the painter's square.
class _DashedRingPainter extends CustomPainter {
  _DashedRingPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final rect = Offset.zero & size;
    const n = 12;
    const sweep = 2 * 3.141592653589793 / n;
    for (var k = 0; k < n; k++) {
      canvas.drawArc(rect.deflate(1), k * sweep, sweep * 0.6, false, paint);
    }
  }

  @override
  bool shouldRepaint(_DashedRingPainter old) => old.color != color;
}
