import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/lines.dart';

/// The one mark for an opening-hours problem (boards UX-4b, UX-4d): a
/// square turned on its corner with a dark edge. Red with a white X =
/// closed; yellow with a dark "!" = closing soon or not open yet. No day
/// colour is red or yellow-on-white with a dark edge, so the mark never
/// reads as a day, and a visited stop (a filled pin) never reads as closed.
enum WarningDiamondKind { closed, closing }

/// The diamond's own colours: the same on light and dark maps.
const Color warningDiamondRed = Color(0xFFB01E31);
const Color warningDiamondYellow = Color(0xFFFFD740);
const Color warningDiamondInk = Color(0xFF0F1F33);

/// Paints the diamond centred on [centre]. [side] is the square's side
/// before it is turned (it reaches side × √2 corner to corner).
void paintWarningDiamond(
  Canvas canvas,
  Offset centre,
  double side,
  WarningDiamondKind kind, {
  Color edge = warningDiamondInk,
  double edgeWidth = 2,
}) {
  final closed = kind == WarningDiamondKind.closed;
  canvas.save();
  canvas.translate(centre.dx, centre.dy);
  canvas.rotate(math.pi / 4);
  final rect = Rect.fromCenter(center: Offset.zero, width: side, height: side);
  canvas.drawRect(
      rect, Paint()..color = closed ? warningDiamondRed : warningDiamondYellow);
  canvas.drawRect(
    rect.deflate(edgeWidth / 2),
    Paint()
      ..color = edge
      ..style = PaintingStyle.stroke
      ..strokeWidth = edgeWidth,
  );
  canvas.restore();

  final glyph = Paint()
    ..color = closed ? Colors.white : warningDiamondInk
    ..strokeWidth = math.max(1.1, side * 0.13)
    ..strokeCap = StrokeCap.round;
  final g = side * 0.18;
  if (closed) {
    canvas.drawLine(centre + Offset(-g, -g), centre + Offset(g, g), glyph);
    canvas.drawLine(centre + Offset(g, -g), centre + Offset(-g, g), glyph);
  } else {
    canvas.drawLine(
        centre + Offset(0, -g * 1.25), centre + Offset(0, g * 0.3), glyph);
    canvas.drawCircle(centre + Offset(0, g * 1.15), glyph.strokeWidth * 0.6,
        Paint()..color = glyph.color);
  }
}

/// The diamond as a widget. [size] is the square's side; the widget takes
/// the turned square's full width (size × √2).
class WarningDiamond extends StatelessWidget {
  const WarningDiamond(this.kind, {super.key, this.size = 12});

  final WarningDiamondKind kind;
  final double size;

  @override
  Widget build(BuildContext context) {
    final extent = size * math.sqrt2;
    return ExcludeSemantics(
      child: CustomPaint(
        size: Size.square(extent),
        painter: _DiamondPainter(kind, size, LinesPalette.of(context).ink),
      ),
    );
  }
}

class _DiamondPainter extends CustomPainter {
  _DiamondPainter(this.kind, this.side, this.edge);

  final WarningDiamondKind kind;
  final double side;
  final Color edge;

  @override
  void paint(Canvas canvas, Size size) =>
      paintWarningDiamond(canvas, size.center(Offset.zero), side, kind,
          edge: edge, edgeWidth: side >= 12 ? 2 : 1.5);

  @override
  bool shouldRepaint(_DiamondPainter old) =>
      old.kind != kind || old.side != side || old.edge != edge;
}
