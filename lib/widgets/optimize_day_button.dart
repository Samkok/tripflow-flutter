import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/map_ui_state_provider.dart';
import '../providers/trip_provider.dart';
import '../utils/trip_dates.dart';

/// "Optimize Day 3" under a day's stops, on the trip page and the map
/// sheet alike (flow plan, step 3). Filled while the day is not a route
/// yet, outlined once it is: pressing it again still works, and the card
/// after it then says whether the order changed. With one place the day
/// asks for a second instead.
class OptimizeDayButton extends ConsumerWidget {
  const OptimizeDayButton({
    super.key,
    required this.day,
    required this.dayLabel,
    required this.stopCount,
    required this.routed,
    required this.onPressed,
    this.margin = const EdgeInsets.only(top: 12),
  });

  final DateTime day;

  /// "Day 3" or "Apr 16", as the screen names the day.
  final String dayLabel;

  /// Places Optimize would put in order (not done, not skipped).
  final int stopCount;
  final bool routed;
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
    final label = mine ? 'Optimizing…' : 'Optimize $dayLabel';
    final icon = mine
        ? SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2.2,
              color: routed ? primary : Colors.black,
            ),
          )
        : const Icon(Icons.route_rounded, size: 20);
    final shape =
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
    const padding = EdgeInsets.symmetric(vertical: 14);
    final onTap = generating ? null : onPressed;
    final text = Text(label,
        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15));
    return Padding(
      padding: margin,
      child: SizedBox(
        width: double.infinity,
        child: routed
            ? OutlinedButton.icon(
                key: const Key('optimize-day-button'),
                onPressed: onTap,
                icon: icon,
                label: text,
                style: OutlinedButton.styleFrom(
                  foregroundColor: primary,
                  side: BorderSide(color: primary.withValues(alpha: 0.6)),
                  padding: padding,
                  shape: shape,
                ),
              )
            : FilledButton.icon(
                key: const Key('optimize-day-button'),
                onPressed: onTap,
                icon: icon,
                label: text,
                style: FilledButton.styleFrom(
                  backgroundColor: primary,
                  foregroundColor: Colors.black,
                  padding: padding,
                  shape: shape,
                ),
              ),
      ),
    );
  }
}
