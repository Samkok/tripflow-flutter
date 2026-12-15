import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/map_ui_state_provider.dart';
import '../providers/trip_provider.dart';
import '../utils/trip_dates.dart';

/// "Optimize Day 3" under a day's stops, on the trip page and the map
/// sheet alike (flow plan, step 3). A day that is not a route yet gets the
/// full-width button. A routed day gets a quiet "Re-optimize" chip
/// instead: grey while the route still covers every place, tinted with a
/// count once places joined the day since ("Re-optimize · 1 new place");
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
    this.joinedSince = 0,
    this.margin = const EdgeInsets.only(top: 12),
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
  final EdgeInsets margin;

  /// Fewer places than this and there is nothing to put in order.
  static const int minStops = 2;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    if (stopCount <= 0) return const SizedBox.shrink();
    if (stopCount < minStops) {
      final more = minStops - stopCount;
      return Padding(
        padding: margin,
        child: Row(
          key: const Key('optimize-day-needs-more'),
          children: [
            Icon(Icons.add_location_alt_rounded, size: 18, color: primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Add $more more ${more == 1 ? 'place' : 'places'} to optimize',
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: primary, fontWeight: FontWeight.w600),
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
    if (routed) return _reoptimizeChip(theme, mine: mine, onTap: onTap);
    final label = mine ? 'Optimizing…' : 'Optimize $dayLabel';
    final icon = mine
        ? const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
                strokeWidth: 2.2, color: Colors.black),
          )
        : const Icon(Icons.route_rounded, size: 20);
    return Padding(
      padding: margin,
      child: SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          key: const Key('optimize-day-button'),
          onPressed: onTap,
          icon: icon,
          label: Text(label,
              style:
                  const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          style: FilledButton.styleFrom(
            backgroundColor: primary,
            foregroundColor: Theme.of(context).colorScheme.onPrimary,
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
      ),
    );
  }

  Widget _reoptimizeChip(ThemeData theme,
      {required bool mine, required VoidCallback? onTap}) {
    final changed = joinedSince > 0;
    final color = changed
        ? theme.colorScheme.primary
        : theme.colorScheme.onSurfaceVariant;
    final label = mine
        ? 'Optimizing…'
        : changed
            ? 'Re-optimize · $joinedSince new '
                '${joinedSince == 1 ? 'place' : 'places'}'
            : 'Re-optimize';
    final shape = StadiumBorder(
      side: BorderSide(
        color: changed
            ? color.withValues(alpha: 0.5)
            : theme.colorScheme.onSurface.withValues(alpha: 0.16),
      ),
    );
    return Padding(
      padding: margin,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Material(
          key: const Key('reoptimize-chip'),
          color: changed ? color.withValues(alpha: 0.12) : Colors.transparent,
          shape: shape,
          child: InkWell(
            customBorder: shape,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  mine
                      ? SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: color),
                        )
                      : Icon(Icons.route_rounded, size: 16, color: color),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: theme.textTheme.labelLarge
                        ?.copyWith(color: color, fontWeight: FontWeight.w600),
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
