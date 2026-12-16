import 'package:flutter/material.dart';

import '../core/lines.dart';

/// "✕ Clear route" — the map's button for taking the drawn route off the
/// map: a day's optimized route, or a point-to-point one from a place's
/// sheet (from your location, or From / To). Lives in the map's button
/// column (2026-11-29, owner call: on the map itself, not in the route
/// summary).
///
/// A labelled button rather than a bare ✕, so it can't be read as "close"
/// (Lines board "B · the route box on the map"): white with a navy edge,
/// and only the ✕ carries the error colour.
class ClearRouteButton extends StatelessWidget {
  const ClearRouteButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(4),
      side: BorderSide(color: p.ink, width: 2),
    );
    return Semantics(
      button: true,
      label: 'Clear route',
      excludeSemantics: true,
      child: Material(
        color: p.surface,
        shape: shape,
        child: InkWell(
          key: const Key('map-clear-route'),
          customBorder: shape,
          onTap: onPressed,
          child: SizedBox(
            height: 44,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 12, 0),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.close_rounded, size: 20, color: p.error),
                  const SizedBox(width: 6),
                  Text('CLEAR ROUTE', style: LinesType.button(p.ink, size: 16)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
