import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/lines.dart';
import '../utils/trip_progress.dart';

/// The four states on a trip (Lines mockup "App-01-Trips"): PLACES, DAYS,
/// ORDER and READY as stations on one line. A finished state is a black
/// dial with a tick; ORDER in progress is a ring split into one arc per
/// day, coloured once that day is in order, with "2/4" inside.
class TripStatesRow extends StatelessWidget {
  final TripProgress progress;
  final double dial;

  const TripStatesRow({super.key, required this.progress, this.dial = 40});

  @override
  Widget build(BuildContext context) {
    final lines = LinesPalette.of(context);
    final p = progress;
    final placesSub = p.places == 0 ? 'None yet' : '${p.places} added';
    final daysSub = !p.placesDone
        ? 'Not yet'
        : p.toSort == 0
            ? 'All sorted'
            : '${p.toSort} to sort';
    final states = [
      _State('PLACES', placesSub, p.placesDone ? _Kind.done : _Kind.empty),
      _State('DAYS', daysSub, p.daysDone ? _Kind.done : _Kind.empty),
      _State(
        'ORDER',
        p.orderLabel,
        p.orderDone
            ? _Kind.done
            : p.daysInOrder.isEmpty
                ? _Kind.empty
                : _Kind.partial,
      ),
      _State('READY', p.ready ? 'Ready' : 'Not yet',
          p.ready ? _Kind.done : _Kind.empty),
    ];
    return Semantics(
      label: [
        for (final s in states)
          '${s.title.toLowerCase()}: ${s.sub}${s.kind == _Kind.done ? ', done' : ''}'
      ].join('; '),
      excludeSemantics: true,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            right: 0,
            top: dial / 2 - 1.5,
            child: LayoutBuilder(builder: (context, c) {
              final cell = c.maxWidth / states.length;
              return Padding(
                padding: EdgeInsets.symmetric(horizontal: cell / 2),
                child: Container(height: 3, color: lines.actionLine),
              );
            }),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < states.length; i++)
                Expanded(
                  child: Column(
                    children: [
                      SizedBox(
                        width: dial,
                        height: dial,
                        child: i == 2 && states[i].kind == _Kind.partial
                            ? _OrderDial(progress: p, size: dial)
                            : _Dial(kind: states[i].kind, size: dial),
                      ),
                      const SizedBox(height: 4),
                      Text(states[i].title,
                          key: ValueKey('state-${states[i].title}'),
                          style: LinesType.eyebrow(lines.ink, size: 12)),
                      Text(
                        states[i].sub,
                        key: ValueKey('state-sub-${states[i].title}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: LinesType.body(lines.quiet, size: 11),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

enum _Kind { done, partial, empty }

class _State {
  final String title;
  final String sub;
  final _Kind kind;
  const _State(this.title, this.sub, this.kind);
}

class _Dial extends StatelessWidget {
  final _Kind kind;
  final double size;
  const _Dial({required this.kind, required this.size});

  @override
  Widget build(BuildContext context) {
    final lines = LinesPalette.of(context);
    final done = kind == _Kind.done;
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: done ? lines.action : lines.surface,
        border: Border.all(
          color: done ? lines.action : lines.paleStrong,
          width: 2,
        ),
      ),
      child: done
          ? Icon(Icons.check_rounded, size: size * 0.5, color: lines.onAction)
          : null,
    );
  }
}

class _OrderDial extends StatelessWidget {
  final TripProgress progress;
  final double size;
  const _OrderDial({required this.progress, required this.size});

  @override
  Widget build(BuildContext context) {
    final lines = LinesPalette.of(context);
    final days = progress.days;
    return CustomPaint(
      painter: _RingPainter(
        colors: [
          for (var i = 0; i < days.length; i++)
            progress.daysInOrder.contains(days[i])
                ? lines.day((progress.dayNumbers[days[i]] ?? i + 1) - 1)
                : lines.paleStrong,
        ],
        fill: lines.surface,
      ),
      child: Center(
        child: Text(
          '${progress.daysInOrder.length}/${days.length}',
          style: LinesType.eyebrow(lines.ink, size: 13),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final List<Color> colors;
  final Color fill;
  _RingPainter({required this.colors, required this.fill});

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    canvas.drawCircle(c, r, Paint()..color = fill);
    const stroke = 4.0;
    final rect = Rect.fromCircle(center: c, radius: r - stroke / 2);
    final n = colors.length;
    if (n == 0) return;
    const gap = 0.12; // radians between arcs
    final sweep = 2 * math.pi / n;
    for (var i = 0; i < n; i++) {
      canvas.drawArc(
        rect,
        -math.pi / 2 + i * sweep + (n > 1 ? gap / 2 : 0),
        sweep - (n > 1 ? gap : 0),
        false,
        Paint()
          ..color = colors[i]
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke,
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.colors.toString() != colors.toString() || old.fill != fill;
}
