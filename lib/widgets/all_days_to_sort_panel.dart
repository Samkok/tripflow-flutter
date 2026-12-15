import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/lines.dart';
import '../providers/all_days_route_provider.dart';
import '../providers/trip_provider.dart';
import '../utils/to_sort_summary.dart';
import 'app_toast.dart';
import 'plan_sheet.dart';

/// The map sheet's head on All days while places wait for a day (board
/// App-21): "3 PLACES TO SORT", where they are, and the two ways to give
/// them one: PUT ON DAY n (the first empty day, in its colour) and SORT
/// INTO DAYS. The sheet shows it only to someone who can edit the trip.
class AllDaysToSortPanel extends ConsumerWidget {
  const AllDaysToSortPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toSort = ref.watch(unscheduledPlacesProvider);
    if (toSort.isEmpty) return const SizedBox.shrink();
    final p = LinesPalette.of(context);
    final empty =
        ref.watch(tripDayLegendProvider).where((e) => e.stops == 0).firstOrNull;
    final n = toSort.length;
    final summary = toSortSummary(
      names: [for (final l in toSort) l.name],
      toSort: [for (final l in toSort) l.coordinates],
      onDays: [
        for (final stops in ref.watch(allDayStopsProvider).values)
          for (final l in stops) l.coordinates,
      ],
    );
    final busy = ref.watch(isGeneratingRouteProvider);
    final shape =
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(4));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '$n ${n == 1 ? 'PLACE' : 'PLACES'} TO SORT',
                key: const ValueKey('sheet-to-sort-title'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: LinesType.heading(p.ink, size: 22),
              ),
            ),
            if (empty != null) ...[
              const SizedBox(width: 10),
              Container(
                key: const ValueKey('sheet-empty-day-badge'),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  border: Border.all(color: p.ink, width: 2),
                  borderRadius: BorderRadius.circular(3),
                ),
                child: Text('DAY ${empty.number} IS EMPTY',
                    style: LinesType.button(p.ink, size: 13)),
              ),
            ],
          ],
        ),
        const SizedBox(height: 6),
        Text(
          summary,
          key: const ValueKey('sheet-to-sort-summary'),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: LinesType.body(p.quiet, size: 14),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            if (empty != null) ...[
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: FilledButton(
                    key: const ValueKey('sheet-put-on-empty-day'),
                    onPressed: busy ? null : () => _putOn(context, ref, empty),
                    style: FilledButton.styleFrom(
                      backgroundColor: empty.color,
                      foregroundColor: p.onDay(empty.color),
                      shape: shape,
                    ),
                    child: Text('PUT ON DAY ${empty.number}',
                        style: LinesType.button(p.onDay(empty.color))),
                  ),
                ),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: SizedBox(
                height: 48,
                child: OutlinedButton(
                  key: const ValueKey('sheet-sort-into-days'),
                  onPressed: busy
                      ? null
                      : () => showPlanSheet(context, initial: PlanScope.trip),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: p.ink,
                    side: BorderSide(color: p.ink, width: 2),
                    shape: shape,
                  ),
                  child: Text(busy ? 'SORTING…' : 'SORT INTO DAYS',
                      style: LinesType.button(p.ink)),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _putOn(
      BuildContext context, WidgetRef ref, DayLegendEntry day) async {
    HapticFeedback.selectionClick();
    final moved =
        await ref.read(tripProvider.notifier).putUnscheduledOn(day.day);
    if (!context.mounted || moved == 0) return;
    AppToast.success(context,
        '$moved ${moved == 1 ? 'place' : 'places'} put on Day ${day.number}.');
  }
}
