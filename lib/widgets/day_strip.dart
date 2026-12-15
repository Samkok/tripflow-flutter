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
class DayStrip extends StatelessWidget {
  final List<DayStripStop> stops;
  final Color color;
  final bool routed;
  final ValueChanged<String>? onStopTap;

  const DayStrip({
    super.key,
    required this.stops,
    required this.color,
    required this.routed,
    this.onStopTap,
  });

  static const double height = 66;
  static const double _cell = 66;
  static const double _labelTop = 0;
  static const double _circleTop = 18;
  static const double _nameTop = _circleTop + kStopCircleSize + 6;

  @override
  Widget build(BuildContext context) {
    if (stops.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(builder: (context, box) {
      final fits = stops.length <= 6;
      final cell = fits ? box.maxWidth / stops.length : _cell;
      final strip = SizedBox(
        width: cell * stops.length,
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
      ],
    );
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
