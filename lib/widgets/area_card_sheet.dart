import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/haptics.dart';
import '../core/lines.dart';
import '../core/theme.dart';
import '../models/trip.dart';
import '../providers/trip_collaborator_provider.dart';
import '../utils/zone_utils.dart';

/// What the area card asks its host to do once it has closed.
enum AreaCardAction { findMore, putOnOneDay }

/// An area on the map was tapped (flow plan 4.3, "Areas and Nearby"): how
/// many places, how long a walk across, the places, and two ways on —
/// "Find more places here" (Nearby inside the circle) and, when some of its
/// places are still to sort, "Put these on one day". The card only closes
/// with the choice; the host runs it on its own context, which outlives
/// this sheet.
Future<AreaCardAction?> showAreaCardSheet(
  BuildContext context, {
  required MapArea area,
  required Trip? trip,
}) {
  AppHaptics.tick();
  return showModalBottomSheet<AreaCardAction>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppTheme.sheetBarrierColor(context),
    builder: (_) => AreaCardSheet(area: area, trip: trip),
  );
}

/// "3 places · about 12 min walk across".
String areaSummaryLine(MapArea area) {
  final n = area.places.length;
  return '$n places · about ${area.walkMinutesAcross} min walk across';
}

class AreaCardSheet extends ConsumerWidget {
  const AreaCardSheet({super.key, required this.area, required this.trip});

  final MapArea area;
  final Trip? trip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = LinesPalette.of(context);
    final trip = this.trip;
    final viewOnly = trip != null &&
        ref.watch(hasWriteAccessProvider(trip.id)).valueOrNull == false;
    final toSort = area.places.where((l) => l.scheduledDate == null).length;
    final shown = area.places.take(6).toList();
    final more = area.places.length - shown.length;

    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppTheme.sheetBorderColor(context)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: p.rule,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Text('AREA', style: LinesType.eyebrow(p.quiet)),
            const SizedBox(height: 4),
            Text(
              'Around ${area.middlePlace.name}',
              key: const ValueKey('area-card-title'),
              style: LinesType.heading(p.ink),
            ),
            const SizedBox(height: 4),
            Text(
              areaSummaryLine(area),
              key: const ValueKey('area-card-summary'),
              style: LinesType.body(p.quiet),
            ),
            const SizedBox(height: 12),
            for (final place in shown)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Icon(Icons.place_outlined, size: 16, color: p.quiet),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        place.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: LinesType.body(p.ink),
                      ),
                    ),
                    if (place.scheduledDate == null)
                      Text('To sort', style: LinesType.body(p.quiet, size: 12)),
                  ],
                ),
              ),
            if (more > 0)
              Text('and $more more', style: LinesType.body(p.quiet)),
            const SizedBox(height: 12),
            if (viewOnly)
              Text(
                'You can only view this trip, so you can\'t add or move '
                'places in it.',
                style: LinesType.body(p.quiet),
              )
            else ...[
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  key: const ValueKey('area-card-find-more'),
                  onPressed: () =>
                      Navigator.of(context).pop(AreaCardAction.findMore),
                  icon: const Icon(Icons.travel_explore, size: 18),
                  label: const Text('Find more places here'),
                ),
              ),
              if (toSort > 0) ...[
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const ValueKey('area-card-one-day'),
                    onPressed: () =>
                        Navigator.of(context).pop(AreaCardAction.putOnOneDay),
                    icon: const Icon(Icons.event_outlined, size: 18),
                    label: Text(toSort == area.places.length
                        ? 'Put these on one day'
                        : 'Put the $toSort to sort on one day'),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
