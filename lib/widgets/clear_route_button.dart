import 'package:flutter/material.dart';

/// "✕ Clear route" — the map's button for taking the drawn route off the
/// map: a day's optimized route, or a point-to-point one from a place's
/// sheet (from your location, or From / To). Lives in the map's button
/// column (2026-11-29, owner call: on the map itself, not in the route
/// summary).
///
/// A labelled pill rather than a bare ✕, so it can't be read as "close":
/// the surface colour keeps it calm next to the cyan map buttons, and only
/// the ✕ carries the error colour.
class ClearRouteButton extends StatelessWidget {
  const ClearRouteButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      button: true,
      label: 'Clear route',
      excludeSemantics: true,
      child: Material(
        color: scheme.surface,
        elevation: 6,
        shadowColor: Colors.black54,
        shape: const StadiumBorder(),
        child: InkWell(
          key: const Key('map-clear-route'),
          customBorder: const StadiumBorder(),
          onTap: onPressed,
          child: SizedBox(
            height: 40,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 16, 0),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.close_rounded, size: 20, color: scheme.error),
                  const SizedBox(width: 6),
                  Text(
                    'Clear route',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
