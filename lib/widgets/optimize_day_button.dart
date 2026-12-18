import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/lines.dart';
import '../providers/map_ui_state_provider.dart';
import '../providers/trip_provider.dart';
import '../utils/trip_dates.dart';
import 'optimize_wait_panel.dart';

/// "OPTIMIZE DAY 3" under a day's stops, on the trip page and the map
/// sheet alike (flow plan, step 3). A day that is not a route yet gets the
/// full-width button. A routed day gets a quiet "RE-OPTIMIZE" chip
/// instead: grey while the route still covers every place, tinted with a
/// count once places joined the day since ("RE-OPTIMIZE · 1 NEW PLACE");
/// they wait at the end of the route until then. With one place the day
/// asks for a second.
class OptimizeDayButton extends ConsumerWidget {
  const OptimizeDayButton({
    super.key,
    required this.day,
    required this.dayLabel,
    required this.stopCount,
    required this.routed,
    required this.onPressed,
    this.onClear,
    this.joinedSince = 0,
    this.margin = const EdgeInsets.only(top: 12),
    this.color,
  });

  final DateTime day;

  /// "Day 3" or "Apr 16", as the screen names the day.
  final String dayLabel;

  /// Places Optimize would put in order (not done, not skipped).
  final int stopCount;
  final bool routed;

  /// Places on a routed day that its route does not cover yet (added or
  /// moved in since it was optimized or reordered); see [joinedSinceRouted].
  final int joinedSince;
  final VoidCallback onPressed;

  /// The map sheet's "CLEAR ROUTE" beside RE-OPTIMIZE (flow A): takes the
  /// day's route off the map and keeps the order. Null hides it.
  final VoidCallback? onClear;
  final EdgeInsets margin;

  /// The day's colour (Lines): the button is filled with it, and the chip
  /// takes it once places joined the day. Null = the app's main colour.
  final Color? color;

  /// Fewer places than this and there is nothing to put in order.
  static const int minStops = 2;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final p = LinesPalette.of(context);
    final primary = theme.colorScheme.primary;
    final fill = color ?? primary;
    final onFill = color == null ? theme.colorScheme.onPrimary : p.onDay(fill);
    if (stopCount <= 0) return const SizedBox.shrink();
    if (stopCount < minStops) {
      final more = minStops - stopCount;
      return Padding(
        padding: margin,
        child: Row(
          key: const Key('optimize-day-needs-more'),
          children: [
            Icon(Icons.add_location_alt_outlined, size: 18, color: p.quiet),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Add $more more ${more == 1 ? 'place' : 'places'} to optimize',
                style: LinesType.body(p.quiet, size: 14),
              ),
            ),
          ],
        ),
      );
    }
    final generating = ref.watch(isGeneratingRouteProvider);
    // Only the day being optimized says so; the others wait.
    final mine =
        generating && dayKey(ref.watch(selectedDateProvider)) == dayKey(day);
    final onTap = generating ? null : onPressed;
    // A wait longer than a blink shows the real steps (board UX-7b).
    Widget waiting(Widget button) => OptimizeWaitPanel(
          day: day,
          dayLabel: dayLabel,
          color: fill,
          margin: margin,
          fallback: button,
        );
    if (routed) {
      return waiting(_reoptimizeChip(theme, p,
          mine: mine, onTap: onTap, onClear: generating ? null : onClear));
    }
    final label = (mine ? 'Optimizing…' : 'Optimize $dayLabel').toUpperCase();
    final icon = mine
        ? SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2.2, color: onFill),
          )
        : const Icon(Icons.route_rounded, size: 20);
    return waiting(Padding(
      padding: margin,
      child: SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          key: const Key('optimize-day-button'),
          onPressed: onTap,
          icon: icon,
          label: Text(label, style: LinesType.button(onFill, size: 17)),
          style: FilledButton.styleFrom(
            backgroundColor: fill,
            foregroundColor: onFill,
            disabledBackgroundColor: fill.withValues(alpha: 0.55),
            disabledForegroundColor: onFill,
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          ),
        ),
      ),
    ));
  }

  /// Lines: a small square-cornered chip. Quiet (a thin rule, ink text)
  /// while the route covers every place; filled with the day's colour and
  /// a count once places joined the day.
  Widget _reoptimizeChip(ThemeData theme, LinesPalette p,
      {required bool mine,
      required VoidCallback? onTap,
      required VoidCallback? onClear}) {
    final changed = joinedSince > 0;
    final accent = color ?? theme.colorScheme.primary;
    final fg = changed
        ? (color == null ? theme.colorScheme.onPrimary : p.onDay(accent))
        : p.ink;
    // Capitals like every Lines button.
    final label = (mine
            ? 'Optimizing…'
            : changed
                ? 'Re-optimize · $joinedSince new '
                    '${joinedSince == 1 ? 'place' : 'places'}'
                : 'Re-optimize')
        .toUpperCase();
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(4),
      side: changed ? BorderSide.none : BorderSide(color: p.rule, width: 1.5),
    );
    final chip = Material(
      key: const Key('reoptimize-chip'),
      color: changed ? accent : Colors.transparent,
      shape: shape,
      child: InkWell(
        customBorder: shape,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              mine
                  ? SizedBox(
                      width: 14,
                      height: 14,
                      child:
                          CircularProgressIndicator(strokeWidth: 2, color: fg),
                    )
                  : Icon(Icons.route_rounded, size: 16, color: fg),
              const SizedBox(width: 6),
              Text(label, style: LinesType.button(fg, size: 15)),
            ],
          ),
        ),
      ),
    );
    return Padding(
      padding: margin,
      child: Row(
        children: [
          chip,
          if (onClear != null) ...[
            const SizedBox(width: 8),
            TextButton.icon(
              key: const Key('clear-day-route'),
              onPressed: onClear,
              style: TextButton.styleFrom(
                foregroundColor: p.ink,
                minimumSize: const Size(44, 40),
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              icon: Icon(Icons.close_rounded, size: 16, color: p.error),
              label:
                  Text('CLEAR ROUTE', style: LinesType.button(p.ink, size: 15)),
            ),
          ],
        ],
      ),
    );
  }
}
