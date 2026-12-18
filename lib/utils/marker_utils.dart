import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../core/lines.dart';
import '../widgets/warning_diamond.dart';
import 'pin_closing_status.dart';
import 'transit_line_style.dart';

import 'line_badge_colors.dart';

class MarkerBitmapResult {
  final BitmapDescriptor bitmap;
  final Offset anchor;

  /// The bitmap's logical size in points, when the drawer reports it.
  /// Ground overlays stretch an image to a box on the ground, so they need
  /// the aspect ratio to keep the drawing undistorted.
  final Size? size;

  MarkerBitmapResult(this.bitmap, this.anchor, {this.size});
}

/// A transit line badge on a route leg chip: the line's number or name in
/// the line's colour (null = the shared transit fallback).
class ChipBadge {
  const ChipBadge(this.text, {this.fill, this.textColor});

  final String text;
  final Color? fill;
  final Color? textColor;

  /// Cache-key fragment: text and colours, so two chips differing only by
  /// a line colour never share a bitmap.
  String get key =>
      '$text/${fill?.toARGB32() ?? ''}/${textColor?.toARGB32() ?? ''}';
}

class MarkerUtils {
  /// Creates a custom bitmap for the user's current location.
  /// It's designed to look like the pulsing blue dot in Google Maps.
  static Future<BitmapDescriptor> getCurrentLocationMarker({
    double size = 30, // The total size of the bitmap (including glow)
    Color backgroundColor = const Color(0xFF4285F4), // Google Blue
  }) async {
    final ui.PictureRecorder pictureRecorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(pictureRecorder);
    final Paint corePaint = Paint()..color = backgroundColor;
    final Paint glowPaint = Paint()
      ..color = backgroundColor.withValues(alpha: 0.3);
    final Paint whiteRingPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.0;

    final double center = size / 2;
    final double glowRadius = size / 2;
    final double coreRadius = size / 5; // The inner blue dot
    final double whiteRingRadius = coreRadius + 2.0;

    // Draw the outer glow
    canvas.drawCircle(Offset(center, center), glowRadius, glowPaint);

    // Draw the white ring around the core
    canvas.drawCircle(Offset(center, center), whiteRingRadius, whiteRingPaint);

    // Draw the inner core
    canvas.drawCircle(Offset(center, center), coreRadius, corePaint);

    final ui.Image img = await pictureRecorder
        .endRecording()
        .toImage(size.toInt(), size.toInt());
    final ByteData? data = await img.toByteData(format: ui.ImageByteFormat.png);

    if (data == null) {
      // Fallback to a default marker if bitmap creation fails
      return BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure);
    }

    return BitmapDescriptor.bytes(data.buffer.asUint8List());
  }

  /// The current-location dot with Google-Maps-style heading beam: the same
  /// dot as [getCurrentLocationMarker] (identical pixel geometry, so swapping
  /// variants never changes the dot's size) plus a translucent wedge pointing
  /// "up" in bitmap space. The wedge is aimed by the Marker's `rotation`
  /// property (platform-side, cheap) — this bitmap itself is static and
  /// rendered exactly once.
  static Future<BitmapDescriptor> getCurrentLocationHeadingMarker({
    double dotSize = 30, // matches getCurrentLocationMarker's size
    Color backgroundColor = const Color(0xFF4285F4),
  }) async {
    final ui.PictureRecorder pictureRecorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(pictureRecorder);

    const double canvasSize = 76;
    const double center = canvasSize / 2;
    const double beamRadius = center - 2;
    const Offset c = Offset(center, center);

    // Beam: a 52° wedge from the dot center, fading radially outward.
    const double halfAngleRad = 26 * 3.1415926535 / 180;
    const double upRad = -3.1415926535 / 2; // pointing up (north in bitmap)
    final Paint beamPaint = Paint()
      ..shader = ui.Gradient.radial(
        c,
        beamRadius,
        [
          backgroundColor.withValues(alpha: 0.42),
          backgroundColor.withValues(alpha: 0.0),
        ],
        [0.18, 1.0],
      );
    final Path beamPath = Path()
      ..moveTo(c.dx, c.dy)
      ..arcTo(
        Rect.fromCircle(center: c, radius: beamRadius),
        upRad - halfAngleRad,
        2 * halfAngleRad,
        false,
      )
      ..close();
    canvas.drawPath(beamPath, beamPaint);

    // Dot layers — same paints/radii as getCurrentLocationMarker.
    final Paint corePaint = Paint()..color = backgroundColor;
    final Paint glowPaint = Paint()
      ..color = backgroundColor.withValues(alpha: 0.3);
    final Paint whiteRingPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.0;
    final double glowRadius = dotSize / 2;
    final double coreRadius = dotSize / 5;
    final double whiteRingRadius = coreRadius + 2.0;
    canvas.drawCircle(c, glowRadius, glowPaint);
    canvas.drawCircle(c, whiteRingRadius, whiteRingPaint);
    canvas.drawCircle(c, coreRadius, corePaint);

    final ui.Image img = await pictureRecorder
        .endRecording()
        .toImage(canvasSize.toInt(), canvasSize.toInt());
    final ByteData? data = await img.toByteData(format: ui.ImageByteFormat.png);

    if (data == null) {
      return BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure);
    }
    return BitmapDescriptor.bytes(data.buffer.asUint8List());
  }

  /// Creates a custom bitmap for a destination marker (e.g., a flag).
  static Future<BitmapDescriptor> getDestinationMarkerBitmap({
    Color color = Colors.red,
    double size = 20.0,
  }) async {
    final ui.PictureRecorder pictureRecorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(pictureRecorder);
    final Paint paint = Paint()..color = color;

    final Path path = Path();
    // Simple flag shape
    path.moveTo(size * 0.1, size * 0.9); // Bottom of pole
    path.lineTo(size * 0.1, size * 0.1); // Top of pole
    path.lineTo(size * 0.7, size * 0.1); // Top-right of flag
    path.lineTo(size * 0.5, size * 0.3); // Mid-point of flag
    path.lineTo(size * 0.7, size * 0.5); // Bottom-right of flag
    path.lineTo(size * 0.1, size * 0.5); // Bottom-left of flag (back to pole)
    path.close();

    canvas.drawPath(path, paint);

    final ui.Image img = await pictureRecorder
        .endRecording()
        .toImage(size.toInt(), size.toInt());
    final ByteData? data = await img.toByteData(format: ui.ImageByteFormat.png);

    if (data == null) {
      // Fallback to a default marker if bitmap creation fails
      return BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueRed);
    }

    return BitmapDescriptor.bytes(data.buffer.asUint8List());
  }

  /// Creates a custom bitmap with a number and a name.
  /// Returns a [MarkerBitmapResult] containing the bitmap and the correct anchor
  /// to align the circle center with the map coordinate.
  /// Amber used for "might be closed" pins and their warning line — the
  /// same amber the Unscheduled bucket and the planner warnings use.
  static const Color warningAmber = Color(0xFFFFB300);

  /// Stop-pin geometry (logical px), board App-19: a ring centred on the
  /// place. Class-level so the map's fit window can reserve room for the
  /// BITMAP around a fitted coordinate: the ring reaches [pinAboveAnchorPx]
  /// above the point and its name hangs [pinBelowAnchorPx] under it.
  static const double defaultPinHeadDiameter = 26;
  static const double pinBorderWidth = 3;
  static const double pinShadowPad = 3; // the white halo around the ring
  static const double pinLabelGap = 3; // ring → first label line

  /// Bitmap top → anchor (the ring's centre).
  static double get pinAboveAnchorPx =>
      pinShadowPad + defaultPinHeadDiameter / 2;

  /// Anchor → bitmap bottom for a two-line name (12 px font ≈ 15 px lines),
  /// without the optional hold line.
  static double get pinBelowAnchorPx =>
      defaultPinHeadDiameter / 2 + pinLabelGap + 30 + pinShadowPad;

  /// A stop on the map as drawn on board App-19: a ring in [backgroundColor]
  /// (the day's colour) centred on the place, the stop number inside, the
  /// name under it and the hours status as a small chip on its right
  /// ("CLOSES IN 25 MIN"). The anchor is the ring's centre.
  ///
  /// An hours problem (boards UX-4b, UX-4d) leaves the ring as it is and
  /// adds a dark-edged diamond on its top right, red for closed and yellow
  /// for closing, with the same diamond in front of the chip's text. Only
  /// a visited stop is a filled ring, so the two never look alike.
  static Future<MarkerBitmapResult> getCustomMarkerBitmap({
    required int number,
    required String name,
    Color backgroundColor = Colors.red,
    // Kept for callers; the ring's number takes the ring colour.
    Color textColor = Colors.white,
    required bool isDarkMode,
    bool isStart = false,
    double size = defaultPinHeadDiameter,
    bool isSkipped = false,
    bool isDone = false,
    // Optional caution in the chip (e.g. "Might be closed this day").
    String? warningLine,
    // Opening-hours status (see pin_closing_status.dart): [statusLine] goes
    // in the chip and [statusColor] picks the diamond (red = closed,
    // yellow = closing). Null = no status. [nameColor] is no longer used.
    Color? nameColor,
    String? statusLine,
    Color? statusColor,
    // A stop held in place (flow plan, step 4): "First stop", "Last stop"
    // or "At 7:30 PM", with a pin, on its own line under the name.
    String? holdLine,
    // false = no visit order yet (day not optimized): a small dot sits in
    // the ring instead of a number.
    bool showNumber = true,
    // false = the ring keeps [backgroundColor] whatever the stop's status
    // (All days: a done stop stays its day's colour).
    bool statusColors = true,
  }) async {
    final ui.PictureRecorder pictureRecorder = ui.PictureRecorder();
    // Drawn at the device pixel ratio so the text stays crisp; the canvas
    // is scaled, so the measurements below are logical pixels.
    final double dpr = (WidgetsBinding
                .instance.platformDispatcher.implicitView?.devicePixelRatio ??
            3.0)
        .clamp(1.0, 4.0);

    final palette = isDarkMode ? LinesPalette.dark : LinesPalette.light;
    final Color ink = palette.ink;
    final Color surface = palette.surface;
    final Color dayColor = backgroundColor;
    final bool skipped = isSkipped && statusColors;

    // The chip: the hours status first, else the caution.
    final bool hasStatus = statusLine != null && statusLine.trim().isNotEmpty;
    final String? chipText = hasStatus
        ? statusLine
        : (warningLine != null && warningLine.trim().isNotEmpty
            ? warningLine
            : null);
    final bool closed = hasStatus &&
        statusColor?.toARGB32() == PinClosingStatus.closedRed.toARGB32();
    // The chip is ink in both cases; closed reads white (the surface on a
    // dark map), closing reads yellow.
    final Color chipFill = ink;
    final Color chipInk = closed ? surface : palette.closingFill;
    // The diamond on the ring and in the chip: a status on a stop still to
    // visit.
    final WarningDiamondKind? badge = hasStatus && !isDone && !skipped
        ? (closed ? WarningDiamondKind.closed : WarningDiamondKind.closing)
        : null;

    // Ring fill and what sits in it.
    Color ringFill = surface;
    Color ringColor = skipped ? palette.quiet : dayColor;
    Color glyphColor = ringColor;
    if (isDone) {
      ringFill = dayColor;
      glyphColor = palette.onDay(dayColor);
    }

    final TextPainter content = TextPainter(textDirection: TextDirection.ltr);
    IconData? glyph;
    if (isStart) {
      glyph = Icons.flag_rounded;
    } else if (isDone) {
      glyph = Icons.check_rounded;
    } else if (skipped || isSkipped) {
      glyph = Icons.remove_rounded;
    }
    if (glyph != null) {
      content.text = TextSpan(
        text: String.fromCharCode(glyph.codePoint),
        style: TextStyle(
          fontSize: size * 0.58,
          fontFamily: glyph.fontFamily,
          package: glyph.fontPackage,
          color: glyphColor,
        ),
      );
    } else if (showNumber) {
      content.text = TextSpan(
        text: number.toString(),
        style: TextStyle(
          fontFamily: LinesType.display,
          fontSize: size * 0.6,
          height: 1.0,
          fontWeight: FontWeight.w700,
          color: glyphColor,
        ),
      );
    } else {
      content.text = const TextSpan(text: '');
    }
    content.layout();

    final List<Shadow> halo = [
      Shadow(color: surface.withValues(alpha: 0.95), blurRadius: 3),
      Shadow(color: surface.withValues(alpha: 0.8), blurRadius: 6),
    ];
    final displayName =
        name.length > 50 ? '${name.substring(0, 50).trimRight()}…' : name;
    final TextPainter namePainter = TextPainter(
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
        maxLines: 2,
        ellipsis: '…')
      ..text = TextSpan(
        text: displayName,
        style: TextStyle(
          fontFamily: LinesType.text,
          fontSize: 12,
          height: 1.2,
          fontWeight: FontWeight.w600,
          color: skipped ? palette.quiet : ink,
          shadows: halo,
        ),
      )
      ..layout(maxWidth: 150);

    TextPainter? holdPainter;
    if (holdLine != null && holdLine.trim().isNotEmpty) {
      holdPainter = TextPainter(
          textDirection: TextDirection.ltr,
          textAlign: TextAlign.center,
          maxLines: 1)
        ..text = TextSpan(children: [
          TextSpan(
            text: String.fromCharCode(Icons.push_pin_rounded.codePoint),
            style: TextStyle(
              fontSize: 11,
              fontFamily: Icons.push_pin_rounded.fontFamily,
              color: ink,
              shadows: halo,
            ),
          ),
          TextSpan(
            text: ' $holdLine',
            style: TextStyle(
              fontFamily: LinesType.text,
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: ink,
              shadows: halo,
            ),
          ),
        ])
        ..layout(maxWidth: 150);
    }

    TextPainter? chipPainter;
    const double chipPadX = 5, chipPadY = 2.5, chipGap = 4;
    // The chip's own small diamond: its side, and the room it takes.
    const double leadSide = 7.5, leadGap = 4;
    final double leadW = badge == null ? 0 : leadSide * math.sqrt2 + leadGap;
    if (chipText != null) {
      chipPainter = TextPainter(
          textDirection: TextDirection.ltr, maxLines: 2, ellipsis: '…')
        ..text = TextSpan(
          text: chipText.toUpperCase(),
          style: TextStyle(
            fontFamily: LinesType.display,
            fontSize: 11.5,
            height: 1.15,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.3,
            color: chipInk,
          ),
        )
        ..layout(maxWidth: 140);
    }

    // --- Geometry: the ring's centre is the anchor ---
    final double r = size / 2;
    const double pad = pinShadowPad;
    // The ring's diamond: centred on its top-right edge.
    final double badgeSide = size * 0.46;
    final double badgeHalf = badgeSide * math.sqrt2 / 2;
    final double badgeOff = r * 0.74;
    final double badgeTop =
        badge == null ? 0 : math.max(0, badgeOff + badgeHalf + 1 - (r + pad));
    const double labelGap = pinLabelGap;
    const double holdGap = 1;
    final double chipW =
        chipPainter == null ? 0 : chipPainter.width + chipPadX * 2 + leadW;
    final double chipH =
        chipPainter == null ? 0 : chipPainter.height + chipPadY * 2;
    final double labelHalf =
        math.max(namePainter.width / 2, (holdPainter?.width ?? 0) / 2);
    final double leftExtent = math.max(r + pad, labelHalf);
    final double rightExtent = math.max(
        math.max(math.max(r + pad, labelHalf),
            badge == null ? 0 : badgeOff + badgeHalf + 1),
        chipPainter == null ? 0 : r + chipGap + chipW + 1);
    final double totalWidth = leftExtent + rightExtent;
    final double cx = leftExtent;
    final double cy = pad + r + badgeTop;
    final double labelTop = cy + r + labelGap;
    final double holdHeight =
        holdPainter == null ? 0 : holdPainter.height + holdGap;
    final double totalHeight = math.max(
        labelTop + namePainter.height + holdHeight + pad, cy + chipH / 2 + 1);

    final Canvas canvas = Canvas(pictureRecorder);
    canvas.scale(dpr);
    final Offset c = Offset(cx, cy);

    // A white halo so the ring reads on any tile, then the fill and ring.
    canvas.drawCircle(c, r + 1.5, Paint()..color = surface);
    canvas.drawCircle(c, r - pinBorderWidth / 2, Paint()..color = ringFill);
    canvas.drawCircle(
      c,
      r - pinBorderWidth / 2,
      Paint()
        ..color = ringColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = pinBorderWidth,
    );
    // No visit order yet: a small dot in the ring instead of a number.
    if (!showNumber && glyph == null) {
      canvas.drawCircle(c, r * 0.24, Paint()..color = glyphColor);
    }
    content.paint(
        canvas, Offset(cx - content.width / 2, cy - content.height / 2));

    if (chipPainter != null) {
      final rect =
          Rect.fromLTWH(cx + r + chipGap, cy - chipH / 2, chipW, chipH);
      canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(2)),
          Paint()..color = chipFill);
      if (badge != null) {
        paintWarningDiamond(
          canvas,
          Offset(rect.left + chipPadX + leadSide * math.sqrt2 / 2,
              rect.top + chipPadY + math.min(chipPainter.height, 14) / 2),
          leadSide,
          badge,
          edge: surface,
          edgeWidth: 1,
        );
      }
      chipPainter.paint(
          canvas, Offset(rect.left + chipPadX + leadW, rect.top + chipPadY));
    }

    // The ring's diamond, over the ring's top-right edge.
    if (badge != null) {
      paintWarningDiamond(
        canvas,
        Offset(cx + badgeOff, cy - badgeOff),
        badgeSide,
        badge,
        edgeWidth: 1.6,
      );
    }

    namePainter.paint(canvas, Offset(cx - namePainter.width / 2, labelTop));
    if (holdPainter != null) {
      holdPainter.paint(
        canvas,
        Offset(cx - holdPainter.width / 2,
            labelTop + namePainter.height + holdGap),
      );
    }

    final ui.Image img = await pictureRecorder
        .endRecording()
        .toImage((totalWidth * dpr).round(), (totalHeight * dpr).round());
    final ByteData? data = await img.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) {
      return MarkerBitmapResult(
          BitmapDescriptor.defaultMarker, const Offset(0.5, 1.0));
    }
    return MarkerBitmapResult(
      BitmapDescriptor.bytes(data.buffer.asUint8List(), imagePixelRatio: dpr),
      Offset(cx / totalWidth, cy / totalHeight),
    );
  }

  /// A place on the All days map (board App-21): a small dot in its day's
  /// [color] with a white rim, a tick when done. [hollow] = a place still
  /// to sort (no day): a white ring with an ink rim. Anchored on its centre.
  static Future<MarkerBitmapResult> getDayDotMarker({
    required Color color,
    required bool isDarkMode,
    bool done = false,
    bool hollow = false,
  }) async {
    final double dpr = (WidgetsBinding
                .instance.platformDispatcher.implicitView?.devicePixelRatio ??
            3.0)
        .clamp(1.0, 4.0);
    final palette = isDarkMode ? LinesPalette.dark : LinesPalette.light;
    final double d = hollow ? 18 : 16;
    const double rim = 2.5, pad = 1;
    final double size = d + pad * 2;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(dpr);
    final c = Offset(size / 2, size / 2);
    if (hollow) {
      canvas.drawCircle(c, d / 2, Paint()..color = palette.surface);
      canvas.drawCircle(
          c,
          d / 2 - rim / 2,
          Paint()
            ..color = palette.ink
            ..style = PaintingStyle.stroke
            ..strokeWidth = rim + 0.5);
    } else {
      canvas.drawCircle(c, d / 2, Paint()..color = Colors.white);
      canvas.drawCircle(c, d / 2 - rim, Paint()..color = color);
      if (done) {
        final tp = TextPainter(textDirection: TextDirection.ltr)
          ..text = TextSpan(
            text: String.fromCharCode(Icons.check_rounded.codePoint),
            style: TextStyle(
              fontSize: 10,
              fontFamily: Icons.check_rounded.fontFamily,
              package: Icons.check_rounded.fontPackage,
              color: palette.onDay(color),
            ),
          )
          ..layout();
        tp.paint(canvas, c - Offset(tp.width / 2, tp.height / 2));
      }
    }
    final img = await recorder
        .endRecording()
        .toImage((size * dpr).round(), (size * dpr).round());
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) {
      return MarkerBitmapResult(
          BitmapDescriptor.defaultMarker, const Offset(0.5, 1.0));
    }
    return MarkerBitmapResult(
      BitmapDescriptor.bytes(data.buffer.asUint8List(), imagePixelRatio: dpr),
      const Offset(0.5, 0.5),
    );
  }

  /// Creates a combined distance label + Open Maps button as one bitmap.
  /// Draws: [ distance chip ] on top, [ OPEN MAPS button ] below, with a gap.
  /// Anchor is set to bottom-center so the whole stack sits above the midpoint.
  /// Single compact leg chip drawn ON the route line:
  ///   [car icon]  4.4 km · 12 min  (>)
  ///
  /// Replaces the old stacked distance-chip + OPEN MAPS button pair, which
  /// buried the very polyline the user tapped. Tapping this opens the leg
  /// sheet (see showRouteLegSheet) where the actions live.
  ///
  /// Rendered at device pixel ratio and handed to the map with a matching
  /// imagePixelRatio, so the text stays crisp instead of being upscaled.
  /// Mode → chip glyph. Transit gets a vehicle-specific glyph so a Venice
  /// vaporetto reads as a boat, not a bus.
  static IconData legModeIcon(String mode, {String? vehicleType}) {
    switch (mode) {
      case 'walk':
        return Icons.directions_walk_rounded;
      case 'bicycle':
        return Icons.directions_bike_rounded;
      case 'two_wheeler':
        return Icons.two_wheeler_rounded;
      case 'direct':
        return Icons.multiple_stop_rounded;
      case 'transit':
        switch (vehicleType) {
          case 'FERRY':
            return Icons.directions_boat_rounded;
          case 'HEAVY_RAIL':
          case 'COMMUTER_TRAIN':
          case 'LONG_DISTANCE_TRAIN':
          case 'HIGH_SPEED_TRAIN':
            return Icons.train_rounded;
          case 'SUBWAY':
          case 'METRO_RAIL':
            return Icons.subway_rounded;
          case 'TRAM':
          case 'LIGHT_RAIL':
            return Icons.tram_rounded;
          default:
            return Icons.directions_bus_rounded;
        }
      default:
        return Icons.directions_car_rounded;
    }
  }

  /// Google-style leg endpoint "collar": a small white dot with a soft dark
  /// ring, placed where legs begin/end and where transit journeys change
  /// vehicle (board/alight junctions). Static bitmap, rendered once.
  static Future<MarkerBitmapResult> getLegEndpointDotMarker() async {
    final double dpr = (WidgetsBinding
                .instance.platformDispatcher.implicitView?.devicePixelRatio ??
            3.0)
        .clamp(1.0, 4.0);
    final ui.PictureRecorder pictureRecorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(pictureRecorder);
    canvas.scale(dpr);

    const double d = 14;
    const Offset c = Offset(d / 2, d / 2);
    canvas.drawCircle(
        c, 6.4, Paint()..color = const Color(0xCC33404F)); // soft ring
    canvas.drawCircle(c, 4.6, Paint()..color = Colors.white);

    final ui.Image img = await pictureRecorder
        .endRecording()
        .toImage((d * dpr).round(), (d * dpr).round());
    final ByteData? data = await img.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) {
      return MarkerBitmapResult(
          BitmapDescriptor.defaultMarker, const Offset(0.5, 0.5));
    }
    return MarkerBitmapResult(
      BitmapDescriptor.bytes(data.buffer.asUint8List(), imagePixelRatio: dpr),
      const Offset(0.5, 0.5),
    );
  }

  /// A bare name label for a transit stop (board / alight point), in the
  /// same type as the pin names so the map reads as one. Transparent room
  /// at the top clears the junction dot it hangs under; the anchor is the
  /// top centre, so the marker is placed AT the dot.
  static Future<MarkerBitmapResult> getStopLabelMarker(
    String text, {
    required bool isDarkMode,
  }) async {
    final double dpr = (WidgetsBinding
                .instance.platformDispatcher.implicitView?.devicePixelRatio ??
            3.0)
        .clamp(1.0, 4.0);
    final display =
        text.length > 40 ? '${text.substring(0, 40).trimRight()}…' : text;
    final painter = TextPainter(
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
      maxLines: 2,
      ellipsis: '...',
      text: TextSpan(
        text: display,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: isDarkMode ? Colors.white : Colors.black87,
          shadows: [
            Shadow(
                color: isDarkMode
                    ? Colors.black.withValues(alpha: 0.9)
                    : Colors.white.withValues(alpha: 0.95),
                blurRadius: 3,
                offset: const Offset(0, 0)),
            Shadow(
                color: isDarkMode
                    ? Colors.black.withValues(alpha: 0.7)
                    : Colors.white.withValues(alpha: 0.8),
                blurRadius: 6,
                offset: const Offset(0, 1)),
          ],
        ),
      ),
    )..layout(maxWidth: 150);
    const double topRoom = 9.0; // dot radius 6.4 + a little air
    const double sidePad = 6.0; // room for the halo
    final double width = painter.width + sidePad * 2;
    final double height = topRoom + painter.height + 4;

    final ui.PictureRecorder pictureRecorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(pictureRecorder);
    canvas.scale(dpr);
    painter.paint(canvas, const Offset(sidePad, topRoom));
    final ui.Image img = await pictureRecorder
        .endRecording()
        .toImage((width * dpr).round(), (height * dpr).round());
    final ByteData? data = await img.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) {
      return MarkerBitmapResult(
          BitmapDescriptor.defaultMarker, const Offset(0.5, 0.0));
    }
    return MarkerBitmapResult(
      BitmapDescriptor.bytes(data.buffer.asUint8List(), imagePixelRatio: dpr),
      const Offset(0.5, 0.0),
    );
  }

  /// A station gate's symbol: a small upright badge with the gate's label
  /// ("A", "C1"), Google-style — white in light mode, ink in dark. Sits
  /// centred on the gate's mouth, over [getStationGateArrowMarker].
  static Future<MarkerBitmapResult> getStationGateBadgeMarker(
    String label, {
    required bool isDarkMode,
  }) async {
    final double dpr = (WidgetsBinding
                .instance.platformDispatcher.implicitView?.devicePixelRatio ??
            3.0)
        .clamp(1.0, 4.0);
    final text = label.length > 4 ? label.substring(0, 4) : label;
    final painter = TextPainter(
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
      maxLines: 1,
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w800,
          height: 1.0,
          color: isDarkMode ? Colors.white : const Color(0xFF1F2A37),
        ),
      ),
    )..layout();
    const double h = 22;
    const double pad = 4; // room for the halo
    final double w = math.max(h, painter.width + 12);
    final double cw = w + pad * 2;
    const double ch = h + pad * 2;

    final ui.PictureRecorder pictureRecorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(pictureRecorder);
    canvas.scale(dpr);
    final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(pad, pad, w, h), const Radius.circular(6));
    canvas.drawRRect(
        rect.shift(const Offset(0, 1)),
        Paint()
          ..color = Colors.black.withValues(alpha: 0.35)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2));
    canvas.drawRRect(rect,
        Paint()..color = isDarkMode ? const Color(0xFF1F2A37) : Colors.white);
    canvas.drawRRect(
        rect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = isDarkMode ? Colors.white : const Color(0xFF1F2A37));
    painter.paint(canvas,
        Offset(pad + (w - painter.width) / 2, pad + (h - painter.height) / 2));

    final ui.Image img = await pictureRecorder
        .endRecording()
        .toImage((cw * dpr).round(), (ch * dpr).round());
    final ByteData? data = await img.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) {
      return MarkerBitmapResult(
          BitmapDescriptor.defaultMarker, const Offset(0.5, 0.5));
    }
    return MarkerBitmapResult(
      // Ground overlays take the image as is and stretch it to their box
      // on the ground: no pixel-ratio scaling.
      BitmapDescriptor.bytes(data.buffer.asUint8List(),
          bitmapScaling: MapBitmapScaling.none),
      const Offset(0.5, 0.5),
      size: Size(cw, ch),
    );
  }

  /// The gate's direction: an arrow pointing UP, drawn entirely OUTSIDE
  /// the badge's footprint — it begins past the badge's corners and runs
  /// out from there, with clear air between the two. Placed with anchor
  /// (0.5, 0.5), flat, and `rotation` = the gate's outward heading, it
  /// swings around the badge to point the way out of the station — and
  /// keeps pointing there when the map is rotated, because the platform
  /// rotates it with the map. Drawn from the centre it overlapped the
  /// badge and only its tip showed, a notch nobody could read.
  static Future<MarkerBitmapResult> getStationGateArrowMarker() async {
    final double dpr = (WidgetsBinding
                .instance.platformDispatcher.implicitView?.devicePixelRatio ??
            3.0)
        .clamp(1.0, 4.0);
    const double d = 76;
    const Offset c = Offset(d / 2, d / 2);
    // Radii from the centre: the badge is 22 pt square, so its corners
    // reach ~15.6 pt; the arrow starts beyond that, with a gap.
    const double tail = 19;
    const double tip = 35;
    const double head = 7;
    final ui.PictureRecorder pictureRecorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(pictureRecorder);
    canvas.scale(dpr);
    final path = Path()
      ..moveTo(c.dx, c.dy - tail)
      ..lineTo(c.dx, c.dy - tip)
      ..moveTo(c.dx - head, c.dy - tip + head)
      ..lineTo(c.dx, c.dy - tip)
      ..lineTo(c.dx + head, c.dy - tip + head);
    canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 7
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = const Color(0xFF1F2A37).withValues(alpha: 0.92));
    canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.5
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = Colors.white);

    final ui.Image img = await pictureRecorder
        .endRecording()
        .toImage((d * dpr).round(), (d * dpr).round());
    final ByteData? data = await img.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) {
      return MarkerBitmapResult(
          BitmapDescriptor.defaultMarker, const Offset(0.5, 0.5));
    }
    return MarkerBitmapResult(
      // Ground overlays take the image as is and stretch it to their box
      // on the ground: no pixel-ratio scaling.
      BitmapDescriptor.bytes(data.buffer.asUint8List(),
          bitmapScaling: MapBitmapScaling.none),
      const Offset(0.5, 0.5),
      size: const Size(d, d),
    );
  }

  /// The box on a tapped leg (Lines board "B · the route box on the map"):
  /// a white card edged in the day's colour, the mode glyph in that colour,
  /// "12 MIN" in capitals with the distance beside it, "From → To" under
  /// them, and a small point at the bottom touching the line. Navy in dark
  /// mode.
  static Future<MarkerBitmapResult> getRouteLegChipMarker({
    required String distanceLabel,
    String? durationLabel,
    String mode = 'drive',
    String? vehicleType,
    // Transit line badges — one per ride of the leg (a run chip carries
    // its one ride). Each in the line's own colour, trimmed to fit; at
    // most [maxChipBadges] are drawn.
    List<ChipBadge> badges = const [],
    // Endpoint names — when provided, a second smaller line "A → B" renders
    // under the stats row so the chip says WHERE the leg goes, not just how
    // far. Long names are trimmed per side so both ends always survive.
    String? fromName,
    String? toName,
    // The day's colour: the edge, the point and the glyph.
    Color? accent,
    bool isDarkMode = false,
  }) async {
    double dpr = (WidgetsBinding
                .instance.platformDispatcher.implicitView?.devicePixelRatio ??
            3.0)
        .clamp(1.0, 4.0);

    const double hPad = 10.0;
    const double vPad = 7.0;
    const double gap = 6.0;
    const double chevronWidth = 16.0;
    const double pointHeight = 8.0;
    const double pointHalf = 7.0;
    const double border = 2.0;
    const double shadowExtra = 3.0;
    final Color fill =
        isDarkMode ? const Color(0xFF0D1622) : const Color(0xFFFFFFFF);
    final Color ink =
        isDarkMode ? const Color(0xFFE6EDF6) : const Color(0xFF0F1F33);
    final Color quiet =
        isDarkMode ? const Color(0xFF9AA9BD) : const Color(0xFF526075);
    final Color edge = accent ??
        (isDarkMode ? const Color(0xFF4C9BFF) : const Color(0xFF1A6FDC));

    final IconData modeIcon = legModeIcon(mode, vehicleType: vehicleType);
    final iconPainter = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(modeIcon.codePoint),
        style: TextStyle(
            fontSize: 17, fontFamily: modeIcon.fontFamily, color: edge),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    // Transit line badges — the "[2]" in Google's itinerary rows, drawn in
    // each line's official colour right after the vehicle glyph (the shared
    // transit blue when the feed publishes none, the same fallback the map
    // line and the sheet use — a red badge over a green line read as two
    // different rides).
    // A badge is a short line code ("2", "N3", "Island Line"); a feed with
    // no `nameShort` hands over the full route name ("Kennedy Town - Happy
    // Valley"), which pushed the chip past 600 pt. Google Maps drops marker
    // icons wider than its texture atlas without a word (both platforms),
    // so each badge is trimmed here and the whole chip is capped below —
    // see [maxChipPx].
    final shownBadges = badges
        .where((b) => b.text.trim().isNotEmpty)
        .take(maxChipBadges)
        .toList();
    final double badgeTextMax =
        shownBadges.length <= 1 ? maxBadgeTextWidth : maxBadgeTextWidthEach;
    final badgePainters = <({TextPainter painter, Color fill})>[];
    for (final b in shownBadges) {
      final fill = b.fill ?? defaultTransitLineColor;
      badgePainters.add((
        fill: fill,
        painter: TextPainter(
          text: TextSpan(
            text: b.text.trim(),
            style: TextStyle(
                color: lineBadgeTextColor(fill, preferred: b.textColor),
                fontSize: 12,
                fontWeight: FontWeight.w800),
          ),
          maxLines: 1,
          ellipsis: '…',
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: badgeTextMax),
      ));
    }
    const double badgeHPad = 6.0;
    const double badgeGap = 4.0;
    double badgeWidthOf(TextPainter p) => p.width + badgeHPad * 2;
    final double badgesWidth = badgePainters.isEmpty
        ? 0
        : badgePainters.fold<double>(0, (w, b) => w + badgeWidthOf(b.painter)) +
            badgeGap * (badgePainters.length - 1);

    // "12 MIN  4.4 km": the time in capitals first, the distance quieter
    // beside it. The distance alone (in capitals) when the route service
    // gave no time for this leg.
    final hasDuration = durationLabel != null && durationLabel.isNotEmpty;
    final textPainter = TextPainter(
      text: TextSpan(
        children: [
          TextSpan(
            text: (hasDuration ? durationLabel : distanceLabel).toUpperCase(),
            style: TextStyle(
              color: ink,
              fontFamily: LinesType.display,
              fontSize: 17,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.3,
            ),
          ),
          if (hasDuration)
            TextSpan(
              text: '  $distanceLabel',
              style: TextStyle(
                color: quiet,
                fontFamily: LinesType.text,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
        ],
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    const IconData chevronIcon = Icons.chevron_right_rounded;
    final chevronPainter = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(chevronIcon.codePoint),
        style: TextStyle(
            fontSize: 18, fontFamily: chevronIcon.fontFamily, color: quiet),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    // "From → To" endpoint line — quieter than the stats row (smaller, and
    // grey) so it reads as context, not competition. Each name is trimmed
    // on its own so a long "from" can never push the "to" out of the chip.
    String trimName(String s) => s.length > 18 ? '${s.substring(0, 17)}…' : s;
    final bool hasRouteLine = (fromName != null && fromName.isNotEmpty) ||
        (toName != null && toName.isNotEmpty);
    final TextPainter? routePainter = !hasRouteLine
        ? null
        : (TextPainter(
            text: TextSpan(
              text: '${trimName(fromName ?? '')} → ${trimName(toName ?? '')}',
              style: TextStyle(
                color: quiet,
                fontFamily: LinesType.text,
                fontSize: 11,
                fontWeight: FontWeight.w500,
              ),
            ),
            maxLines: 1,
            ellipsis: '…',
            textDirection: TextDirection.ltr,
          )..layout(maxWidth: 230));
    const double routeLineGap = 2.0;

    final double contentHeight = [
      iconPainter.height,
      textPainter.height,
    ].reduce((a, b) => a > b ? a : b);
    final double chipHeight = vPad +
        contentHeight +
        (routePainter == null ? 0 : routeLineGap + routePainter.height) +
        vPad;
    final double mainRowWidth = hPad +
        iconPainter.width +
        gap +
        (badgePainters.isEmpty ? 0 : badgesWidth + gap) +
        textPainter.width +
        gap +
        chevronWidth +
        hPad -
        4;
    final double chipWidth = routePainter == null
        ? mainRowWidth
        : (routePainter.width + hPad * 2 > mainRowWidth
            ? routePainter.width + hPad * 2
            : mainRowWidth);
    final double totalHeight = chipHeight + pointHeight + shadowExtra;
    // A chip wider than the atlas allows (long endpoint names at 4×) is
    // rendered at a lower pixel ratio instead of vanishing: the SDK scales
    // the bitmap by [imagePixelRatio], so it keeps its logical size and
    // only loses a little crispness.
    if (chipWidth * dpr > maxChipPx) {
      dpr = maxChipPx / chipWidth;
    }

    final ui.PictureRecorder pictureRecorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(pictureRecorder);
    canvas.scale(dpr);

    // The card and its point as one outline, so the edge runs round both.
    const inset = border / 2;
    final double midX = chipWidth / 2;
    final outline = Path()
      ..addRRect(RRect.fromRectAndRadius(
        Rect.fromLTWH(inset, inset, chipWidth - border, chipHeight - border),
        const Radius.circular(4),
      ));
    final point = Path()
      ..moveTo(midX - pointHalf, chipHeight - border)
      ..lineTo(midX, chipHeight + pointHeight - inset)
      ..lineTo(midX + pointHalf, chipHeight - border)
      ..close();
    final shape = Path.combine(PathOperation.union, outline, point);

    canvas.drawShadow(shape.shift(const Offset(0, 1)),
        Colors.black.withValues(alpha: 0.35), 3.0, true);
    canvas.drawPath(shape, Paint()..color = fill);
    canvas.drawPath(
      shape,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = border
        ..strokeJoin = StrokeJoin.round
        ..color = edge,
    );

    // Main row is vertically centred in its own band (the top row) so the
    // endpoint line below never shifts it; horizontally centred in case the
    // endpoint line came out wider than the stats row.
    final double rowMid = vPad + contentHeight / 2;
    double x = hPad + (chipWidth - mainRowWidth) / 2;
    iconPainter.paint(canvas, Offset(x, rowMid - iconPainter.height / 2));
    x += iconPainter.width + gap;
    for (var i = 0; i < badgePainters.length; i++) {
      final b = badgePainters[i];
      final w = badgeWidthOf(b.painter);
      final badgeHeight = b.painter.height + 4;
      final badgeRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, rowMid - badgeHeight / 2, w, badgeHeight),
        const Radius.circular(3),
      );
      canvas.drawRRect(badgeRect, Paint()..color = b.fill);
      b.painter
          .paint(canvas, Offset(x + badgeHPad, rowMid - b.painter.height / 2));
      x += w + (i == badgePainters.length - 1 ? gap : badgeGap);
    }
    textPainter.paint(canvas, Offset(x, rowMid - textPainter.height / 2));
    x += textPainter.width + gap - 4;

    // A chevron: the box opens the leg sheet.
    chevronPainter.paint(
      canvas,
      Offset(x, rowMid - chevronPainter.height / 2),
    );

    // Endpoint line, centred under the stats row.
    routePainter?.paint(
      canvas,
      Offset(
        (chipWidth - routePainter.width) / 2,
        vPad + contentHeight + routeLineGap,
      ),
    );

    final ui.Image img = await pictureRecorder
        .endRecording()
        .toImage((chipWidth * dpr).round(), (totalHeight * dpr).round());
    final ByteData? data = await img.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) {
      return MarkerBitmapResult(
          BitmapDescriptor.defaultMarker, const Offset(0.5, 0.5));
    }

    // Anchored at the tip of the point, so the box stands just above the
    // tapped line and points at it.
    return MarkerBitmapResult(
      BitmapDescriptor.bytes(data.buffer.asUint8List(), imagePixelRatio: dpr),
      Offset(0.5, (chipHeight + pointHeight - inset) / totalHeight),
    );
  }

  /// Widest a chip's bitmap may be, in device pixels. Google Maps packs
  /// marker icons into a texture atlas and silently skips any icon that
  /// does not fit it — the marker exists, takes taps, and draws nothing.
  /// 1024 is the smallest atlas edge seen in the field; staying under it
  /// keeps every chip visible on every device.
  static const int maxChipPx = 1000;

  /// Room the transit line badge may take in the chip, in logical pixels:
  /// enough for "Island Line" / "Kennedy Town…", never a full route name.
  static const double maxBadgeTextWidth = 104.0;

  /// Room per badge when a leg chip carries several rides' badges.
  static const double maxBadgeTextWidthEach = 64.0;

  /// Badges drawn on one chip at most — a three-ride journey reads; more
  /// is the sheet's job.
  static const int maxChipBadges = 3;

  /// The callout over the focused place's pin — the pin last opened. Same
  /// family as the route leg chip (navy card, cyan hairline, white name,
  /// quieter second line) instead of the platform's white info window,
  /// which sat on the dark map like a sticky note. Anchored at the bottom
  /// centre with transparent room beneath for the pin's head, so it floats
  /// just above the pin.
  static Future<MarkerBitmapResult> getPlaceCalloutMarker({
    required String name,
    String? subtitle,
  }) async {
    double dpr = (WidgetsBinding
                .instance.platformDispatcher.implicitView?.devicePixelRatio ??
            3.0)
        .clamp(1.0, 4.0);

    const double hPad = 12.0;
    const double vPad = 8.0;
    const double lineGap = 2.0;
    const double shadowExtra = 5.0;
    const double maxTextWidth = 230.0;
    const Color cyan = Color(0xFF00D4FF);
    final double pinRoom = pinAboveAnchorPx + 4.0;

    final namePainter = TextPainter(
      text: TextSpan(
        text: name.trim().isEmpty ? 'Place' : name.trim(),
        style: const TextStyle(
            color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
      ),
      maxLines: 1,
      ellipsis: '…',
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: maxTextWidth);
    final sub = subtitle?.trim() ?? '';
    final TextPainter? subPainter = sub.isEmpty
        ? null
        : (TextPainter(
            text: TextSpan(
              text: sub,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.78),
                fontSize: 10.5,
                fontWeight: FontWeight.w500,
                letterSpacing: 0.1,
              ),
            ),
            maxLines: 1,
            ellipsis: '…',
            textDirection: TextDirection.ltr,
          )..layout(maxWidth: maxTextWidth));

    final double textWidth = subPainter == null
        ? namePainter.width
        : (subPainter.width > namePainter.width
            ? subPainter.width
            : namePainter.width);
    final double cardWidth = textWidth + hPad * 2;
    final double cardHeight = vPad +
        namePainter.height +
        (subPainter == null ? 0 : lineGap + subPainter.height) +
        vPad;
    final double totalHeight = cardHeight + shadowExtra + pinRoom;
    if (cardWidth * dpr > maxChipPx) {
      dpr = maxChipPx / cardWidth;
    }

    final ui.PictureRecorder pictureRecorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(pictureRecorder);
    canvas.scale(dpr);

    final cardRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 0, cardWidth, cardHeight),
      const Radius.circular(12),
    );
    canvas.drawShadow(
      Path()
        ..addRRect(RRect.fromRectAndRadius(
          Rect.fromLTWH(0, 2, cardWidth, cardHeight),
          const Radius.circular(12),
        )),
      Colors.black.withValues(alpha: 0.45),
      4.0,
      true,
    );
    canvas.drawRRect(cardRect, Paint()..color = const Color(0xF01B2A3F));
    canvas.drawRRect(
      cardRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = cyan.withValues(alpha: 0.45),
    );
    namePainter.paint(
        canvas, Offset((cardWidth - namePainter.width) / 2, vPad));
    subPainter?.paint(
        canvas,
        Offset((cardWidth - subPainter.width) / 2,
            vPad + namePainter.height + lineGap));

    final ui.Image img = await pictureRecorder
        .endRecording()
        .toImage((cardWidth * dpr).round(), (totalHeight * dpr).round());
    final ByteData? data = await img.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) {
      return MarkerBitmapResult(
          BitmapDescriptor.defaultMarker, const Offset(0.5, 1.0));
    }
    return MarkerBitmapResult(
      BitmapDescriptor.bytes(data.buffer.asUint8List(), imagePixelRatio: dpr),
      const Offset(0.5, 1.0),
    );
  }

  /// A small white dot for an intermediate stop of a ride, placed along
  /// the ride geometry (see `transitStopDotPositions`). Quieter than the
  /// board / alight collars so the two ends still read as the ends.
  static Future<MarkerBitmapResult> getTransitStopDotMarker() async {
    final double dpr = (WidgetsBinding
                .instance.platformDispatcher.implicitView?.devicePixelRatio ??
            3.0)
        .clamp(1.0, 4.0);
    final ui.PictureRecorder pictureRecorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(pictureRecorder);
    canvas.scale(dpr);

    const double d = 10;
    const Offset c = Offset(d / 2, d / 2);
    canvas.drawCircle(c, 4.2, Paint()..color = const Color(0xCC33404F));
    canvas.drawCircle(c, 2.8, Paint()..color = Colors.white);

    final ui.Image img = await pictureRecorder
        .endRecording()
        .toImage((d * dpr).round(), (d * dpr).round());
    final ByteData? data = await img.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) {
      return MarkerBitmapResult(
          BitmapDescriptor.defaultMarker, const Offset(0.5, 0.5));
    }
    return MarkerBitmapResult(
      BitmapDescriptor.bytes(data.buffer.asUint8List(), imagePixelRatio: dpr),
      const Offset(0.5, 0.5),
    );
  }

  static Future<MarkerBitmapResult> getDistanceAndMapsMarker(
      String distanceLabel) async {
    final ui.PictureRecorder pictureRecorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(pictureRecorder);

    const double hPad = 10.0;
    const double vPad = 5.0;
    const double btnHeight = 28.0;
    const double btnHPad = 8.0;
    const double gap = 6.0;
    const double shadowExtra = 4.0;

    // --- Distance label painters ---
    final distText = TextPainter(
      text: TextSpan(
        text: distanceLabel,
        style: const TextStyle(
            color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final double chipHeight = vPad * 2 + distText.height;

    // --- Open Maps button painters ---
    const IconData mapsIcon = Icons.directions;
    final mapsIconPainter = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(mapsIcon.codePoint),
        style: TextStyle(
            fontSize: 14, fontFamily: mapsIcon.fontFamily, color: Colors.white),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final mapsTextPainter = TextPainter(
      text: const TextSpan(
        text: 'OPEN MAPS',
        style: TextStyle(
            color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final double btnContentWidth =
        mapsIconPainter.width + 4 + mapsTextPainter.width;
    final double btnWidth = btnHPad * 2 + btnContentWidth;

    // Canvas width = widest of the two elements
    final double chipWidth = hPad * 2 + distText.width;
    final double totalWidth = chipWidth > btnWidth ? chipWidth : btnWidth;
    final double totalHeight = chipHeight + gap + btnHeight + shadowExtra;

    // --- Draw distance chip ---
    canvas.drawShadow(
      Path()
        ..addRRect(RRect.fromRectAndRadius(
            Rect.fromLTWH(
                (totalWidth - chipWidth) / 2, 2, chipWidth, chipHeight),
            const Radius.circular(12))),
      Colors.black.withValues(alpha: 0.35),
      3.0,
      true,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          Rect.fromLTWH((totalWidth - chipWidth) / 2, 0, chipWidth, chipHeight),
          const Radius.circular(12)),
      Paint()..color = const Color(0xDD1A1A2E),
    );
    distText.paint(
      canvas,
      Offset((totalWidth - distText.width) / 2, vPad),
    );

    // --- Draw Open Maps button ---
    final double btnTop = chipHeight + gap;
    final double btnLeft = (totalWidth - btnWidth) / 2;
    canvas.drawShadow(
      Path()
        ..addRRect(RRect.fromRectAndRadius(
            Rect.fromLTWH(btnLeft, btnTop + 2, btnWidth, btnHeight),
            const Radius.circular(14))),
      Colors.black.withValues(alpha: 0.3),
      4.0,
      true,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          Rect.fromLTWH(btnLeft, btnTop, btnWidth, btnHeight),
          const Radius.circular(14)),
      Paint()..color = const Color(0xFF4285F4),
    );
    final double contentStartX = btnLeft + (btnWidth - btnContentWidth) / 2;
    mapsIconPainter.paint(
        canvas,
        Offset(
            contentStartX, btnTop + (btnHeight - mapsIconPainter.height) / 2));
    mapsTextPainter.paint(
        canvas,
        Offset(contentStartX + mapsIconPainter.width + 4,
            btnTop + (btnHeight - mapsTextPainter.height) / 2));

    // --- Convert ---
    final ui.Image img = await pictureRecorder
        .endRecording()
        .toImage(totalWidth.toInt(), totalHeight.toInt());
    final ByteData? data = await img.toByteData(format: ui.ImageByteFormat.png);

    if (data == null) {
      return MarkerBitmapResult(
          BitmapDescriptor.defaultMarker, const Offset(0.5, 1.0));
    }

    // Anchor at bottom-center so the entire stack renders above the map position
    return MarkerBitmapResult(
      BitmapDescriptor.bytes(data.buffer.asUint8List()),
      const Offset(0.5, 1.0),
    );
  }

  /// Creates the 'OPEN GRAB' button marker
  static Future<MarkerBitmapResult> getGrabButtonMarker() async {
    final ui.PictureRecorder pictureRecorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(pictureRecorder);

    const double padding = 8.0;
    const double height = 28.0;

    const IconData grabIcon = Icons.local_taxi;
    final iconPainter = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(grabIcon.codePoint),
        style: TextStyle(
            fontSize: 14, fontFamily: grabIcon.fontFamily, color: Colors.white),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final textPainter = TextPainter(
      text: const TextSpan(
        text: 'OPEN GRAB',
        style: TextStyle(
            color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final double contentWidth = iconPainter.width + 4 + textPainter.width;
    final double totalWidth = padding * 2 + contentWidth;

    canvas.drawShadow(
      Path()
        ..addRRect(RRect.fromRectAndRadius(
            Rect.fromLTWH(0, 2, totalWidth, height),
            const Radius.circular(14))),
      Colors.black.withValues(alpha: 0.3),
      4.0,
      true,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          Rect.fromLTWH(0, 0, totalWidth, height), const Radius.circular(14)),
      Paint()..color = const Color(0xFF00B14F),
    );

    final double startX = (totalWidth - contentWidth) / 2;
    iconPainter.paint(
        canvas, Offset(startX, (height - iconPainter.height) / 2));
    textPainter.paint(
        canvas,
        Offset(
            startX + iconPainter.width + 4, (height - textPainter.height) / 2));

    final ui.Image img = await pictureRecorder
        .endRecording()
        .toImage(totalWidth.toInt(), (height + 4).toInt());
    final ByteData? data = await img.toByteData(format: ui.ImageByteFormat.png);

    if (data == null) {
      return MarkerBitmapResult(
          BitmapDescriptor.defaultMarker, const Offset(0.5, 0.5));
    }

    // Anchor at top-center so it renders below the map position
    return MarkerBitmapResult(BitmapDescriptor.bytes(data.buffer.asUint8List()),
        const Offset(0.5, 0.0));
  }

  /// Creates a custom bitmap for leg start/end markers.
  static Future<BitmapDescriptor> getLegMarkerBitmap({
    required Color color,
    required IconData icon,
    double size = 40,
  }) async {
    final ui.PictureRecorder pictureRecorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(pictureRecorder);
    final double radius = size / 2;

    // Draw circle background
    final Paint paint = Paint()..color = color;
    canvas.drawCircle(Offset(radius, radius), radius, paint);

    // Draw icon
    TextPainter iconPainter = TextPainter(textDirection: TextDirection.ltr);
    iconPainter.text = TextSpan(
      text: String.fromCharCode(icon.codePoint),
      style: TextStyle(
        fontSize: radius,
        fontFamily: icon.fontFamily,
        color: Colors.white,
      ),
    );
    iconPainter.layout();
    iconPainter.paint(
      canvas,
      Offset(radius - iconPainter.width / 2, radius - iconPainter.height / 2),
    );

    final ui.Image img = await pictureRecorder
        .endRecording()
        .toImage(size.toInt(), size.toInt());
    final ByteData? data = await img.toByteData(format: ui.ImageByteFormat.png);

    if (data == null) {
      return BitmapDescriptor.defaultMarker;
    }

    return BitmapDescriptor.bytes(data.buffer.asUint8List());
  }

  /// Creates a custom bitmap for displaying route info (duration and distance).
  static Future<BitmapDescriptor> getRouteInfoMarker({
    required String duration,
    required String distance,
    bool isHighlighted = false,
    Color backgroundColor = const Color(0xFF1A1A2E),
    Color primaryColor = Colors.blue,
    Color accentColor = Colors.red,
  }) async {
    final ui.PictureRecorder pictureRecorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(pictureRecorder);

    final TextPainter durationPainter = TextPainter(
      text: TextSpan(
        children: [
          TextSpan(
              text: '⏱ ', style: TextStyle(color: primaryColor, fontSize: 12)),
          TextSpan(
              text: duration,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.bold)),
        ],
      ),
      textDirection: TextDirection.ltr,
    );
    durationPainter.layout();

    final TextPainter distancePainter = TextPainter(
      text: TextSpan(
        children: [
          TextSpan(
              text: '📏 ', style: TextStyle(color: accentColor, fontSize: 12)),
          TextSpan(
              text: distance,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.bold)),
        ],
      ),
      textDirection: TextDirection.ltr,
    );
    distancePainter.layout();

    const double padding = 12.0;
    const double separatorWidth = 2.0;
    const double separatorPadding = 16.0;
    final double totalWidth = durationPainter.width +
        distancePainter.width +
        (padding * 2) +
        separatorWidth +
        (separatorPadding * 2);
    final double totalHeight = durationPainter.height + (padding * 2);

    final RRect backgroundRRect = RRect.fromLTRBR(
      0,
      0,
      totalWidth,
      totalHeight,
      const Radius.circular(24),
    );

    // Draw background
    final Paint backgroundPaint = Paint()
      ..color = backgroundColor.withValues(alpha: 0.8);
    canvas.drawRRect(backgroundRRect, backgroundPaint);

    // Draw border
    final Paint borderPaint = Paint()
      ..color =
          isHighlighted ? primaryColor : primaryColor.withValues(alpha: 0.5)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    canvas.drawRRect(backgroundRRect, borderPaint);

    // Draw duration
    durationPainter.paint(canvas, const Offset(padding, padding));

    // Draw separator
    final double separatorX =
        padding + durationPainter.width + separatorPadding;
    final Paint separatorPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.3)
      ..strokeWidth = separatorWidth;
    canvas.drawLine(Offset(separatorX, padding / 2),
        Offset(separatorX, totalHeight - padding / 2), separatorPaint);

    // Draw distance
    distancePainter.paint(
        canvas, Offset(separatorX + separatorPadding, padding));

    final ui.Image img = await pictureRecorder
        .endRecording()
        .toImage(totalWidth.toInt(), totalHeight.toInt());
    final ByteData? data = await img.toByteData(format: ui.ImageByteFormat.png);

    if (data == null) {
      return BitmapDescriptor.defaultMarker;
    }

    return BitmapDescriptor.bytes(data.buffer.asUint8List());
  }
}

/// This is a placeholder for the existing marker generation logic.
/// In a real scenario, other marker generation functions like
/// `createNumberedMarkerBitmap` would also be in this file.
/// For this request, we are only adding the current location marker logic.

/*
Example of another function that would live here:

static Future<BitmapDescriptor> createNumberedMarkerBitmap({
  required int number,
  required Color backgroundColor,
  required Color textColor,
  double size = 100,
}) async {
  final ui.PictureRecorder pictureRecorder = ui.PictureRecorder();
  final Canvas canvas = Canvas(pictureRecorder);
  final Paint paint = Paint()..color = backgroundColor;
  final double radius = size / 2;

  canvas.drawCircle(
    Offset(radius, radius),
    radius,
    paint,
  );

  TextPainter painter = TextPainter(textDirection: TextDirection.ltr);
  painter.text = TextSpan(
    text: number.toString(),
    style: TextStyle(
      fontSize: radius,
      fontWeight: FontWeight.bold,
      color: textColor,
    ),
  );

  painter.layout();
  painter.paint(
    canvas,
    Offset(
      radius - painter.width / 2,
      radius - painter.height / 2,
    ),
  );

  final img = await pictureRecorder.endRecording().toImage(
        size.toInt(),
        size.toInt(),
      );
  final data = await img.toByteData(format: ui.ImageByteFormat.png);

  if (data == null) {
    return BitmapDescriptor.defaultMarker;
  }

  return BitmapDescriptor.bytes(data.buffer.asUint8List());
}
*/
