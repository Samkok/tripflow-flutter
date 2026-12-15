import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/lines.dart';
import '../core/haptics.dart';
import '../models/day_plan.dart';
import '../models/day_route_summary.dart';
import '../models/optimize_result.dart';
import '../models/stop_hold.dart';
import '../providers/day_plan_provider.dart';
import '../providers/trip_provider.dart';
import '../providers/trip_simulation_provider.dart';
import '../repositories/day_route_summary_store.dart';
import '../services/analytics_service.dart';
import '../services/day_order_actions.dart';
import '../utils/trip_times.dart';
import 'timing_warnings_sheet.dart';

/// The card after Optimize (flow plan, step 3): the new route set against
/// the traveller's own order — travel time, distance, when the day ends —
/// with "Keep this route" and "Keep my order". Shown on the screen where
/// Optimize was pressed, under that day, while the day still has the order
/// Optimize saved; a drag or a buddy's change takes it away.
class OptimizeResultCard extends ConsumerWidget {
  const OptimizeResultCard({
    super.key,
    required this.tripId,
    required this.day,
    required this.screen,
    required this.stays,
    required this.startMinute,
    this.onSeeOnMap,
    this.margin = const EdgeInsets.only(top: 10),
    this.color,
  });

  final EdgeInsetsGeometry margin;

  /// The day's colour (Lines): the card's edge, icon and filled button.
  /// Null falls back to the app's main colour.
  final Color? color;

  final String tripId;
  final DateTime day;

  /// 'map' or 'trip'.
  final String screen;

  /// The stays of the stops still to visit: the same for both routes.
  final Duration stays;

  /// When the day starts, minutes after midnight.
  final int startMinute;

  /// The trip page's "See it on the map".
  final VoidCallback? onSeeOnMap;

  /// The result the card shows for this screen, trip and day; null when
  /// it hides. The day's Optimize button hides while it shows.
  static OptimizeResult? showing(WidgetRef ref,
      {required String tripId, required DateTime day, required String screen}) {
    final result = ref.watch(optimizeResultProvider);
    if (result == null ||
        result.screen != screen ||
        result.tripId != tripId ||
        dayPlanKey(result.day) != dayPlanKey(day)) {
      return null;
    }
    final plan =
        ref.watch(dayPlansProvider(tripId)).valueOrNull?[dayPlanKey(day)];
    if (plan == null ||
        !plan.routed ||
        !_sameOrder(plan.stopOrder, result.savedOrder) ||
        // A stop held or let go since (flow plan, step 4): the result was
        // worked out for other holds.
        holdsKeyOf(plan) != result.holdsKey) {
      return null;
    }
    // The day was drawn again since (a place ticked off, un-ticked or
    // added): the card's numbers no longer describe it.
    final latest = ref
        .watch(dayRouteSummariesProvider(tripId))
        .valueOrNull?[dayPlanKey(day)];
    if (latest == null || latest.key != result.routeKey) return null;
    return result;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final result = showing(ref, tripId: tripId, day: day, screen: screen);
    if (result == null) return const SizedBox.shrink();
    return _CardBody(
      result: result,
      stays: stays,
      startMinute: startMinute,
      onSeeOnMap: onSeeOnMap,
      margin: margin,
      color: color,
    );
  }

  static bool _sameOrder(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

class _CardBody extends ConsumerStatefulWidget {
  const _CardBody({
    required this.result,
    required this.stays,
    required this.startMinute,
    this.onSeeOnMap,
    required this.margin,
    this.color,
  });

  final EdgeInsetsGeometry margin;
  final Color? color;
  final OptimizeResult result;
  final Duration stays;
  final int startMinute;
  final VoidCallback? onSeeOnMap;

  @override
  ConsumerState<_CardBody> createState() => _CardBodyState();
}

class _CardBodyState extends ConsumerState<_CardBody> {
  bool _busy = false;

  /// Brings a new result into view once the map's sheet has risen (the
  /// card sits under the day's stops), centred: the sheet runs on under
  /// the tab bar, so lining it up with the bottom edge hid half of it.
  /// Cancelled with the card.
  Timer? _reveal;

  @override
  void initState() {
    super.initState();
    _revealSoon();
  }

  @override
  void didUpdateWidget(covariant _CardBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.result, widget.result)) _revealSoon();
  }

  @override
  void dispose() {
    _reveal?.cancel();
    super.dispose();
  }

  void _revealSoon() {
    _reveal?.cancel();
    _reveal = Timer(const Duration(milliseconds: 450), () {
      if (!mounted) return;
      Scrollable.ensureVisible(
        context,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
        alignment: 0.5,
      );
    });
  }

  void _close(String choice) {
    final result = widget.result;
    AnalyticsService.instance.optimizeChoice(
        choice: choice,
        screen: result.screen,
        minutesSaved: result.saved.inMinutes);
    ref.read(optimizeResultProvider.notifier).state = null;
  }

  Future<void> _keepYours() async {
    if (_busy) return;
    AppHaptics.light();
    setState(() => _busy = true);
    final result = widget.result;
    try {
      await keepYourOrder(ref.read(dayPlanRepositoryProvider), result);
    } finally {
      // Gone either way: the day no longer has the order the card is about.
      if (ref.read(optimizeResultProvider) == result) {
        ref.read(optimizeResultProvider.notifier).state = null;
      }
    }
  }

  String _ends(Duration travel) => formatMinuteOfDay(
        context,
        dayEndMinute(
            travel: travel,
            stays: widget.stays,
            startMinute: widget.startMinute),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = LinesPalette.of(context);
    final primary = widget.color ?? theme.colorScheme.primary;
    final onPrimary =
        widget.color != null ? p.onDay(primary) : theme.colorScheme.onPrimary;
    final muted = theme.colorScheme.onSurfaceVariant;
    final r = widget.result;
    final compare = r.hasComparison;
    final yoursFirst = r.yoursIsQuicker;

    Widget cell(String text, {bool strong = false, Color? color}) => Expanded(
          child: Text(
            text,
            textAlign: TextAlign.end,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: strong ? FontWeight.w800 : FontWeight.w500,
              color: color,
            ),
          ),
        );
    Widget row(String label, String yours, String now) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            children: [
              SizedBox(
                width: 72,
                child: Text(label,
                    style: theme.textTheme.bodySmall?.copyWith(color: muted)),
              ),
              if (compare) cell(yours, color: muted),
              cell(now, strong: true),
            ],
          ),
        );

    // The quicker of the two is the filled button.
    Widget button(String label, {required bool filled, VoidCallback? onTap}) =>
        filled
            ? FilledButton(
                onPressed: onTap,
                style: FilledButton.styleFrom(
                  backgroundColor: primary,
                  foregroundColor: onPrimary,
                ),
                child: Text(label),
              )
            : OutlinedButton(onPressed: onTap, child: Text(label));
    final keepRoute = r.sameOrder
        ? button('Done', filled: true, onTap: () => _close('route'))
        : button('Keep this route',
            filled: !yoursFirst,
            onTap: _busy
                ? null
                : () {
                    AppHaptics.medium();
                    _close('route');
                  });
    final keepYours = r.sameOrder
        ? null
        : button('Keep my order',
            filled: yoursFirst, onTap: _busy ? null : _keepYours);

    return Container(
      key: const Key('optimize-result-card'),
      margin: widget.margin,
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 12),
      decoration: BoxDecoration(
        color: primary.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: primary.withValues(alpha: 0.55), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.route_rounded, size: 18, color: primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  r.headline.toUpperCase(),
                  style: LinesType.heading(p.ink, size: 18),
                ),
              ),
              IconButton(
                tooltip: 'Close',
                visualDensity: VisualDensity.compact,
                onPressed: () => _close('closed'),
                icon: const Icon(Icons.close_rounded, size: 18),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Column(
              children: [
                if (compare)
                  Row(
                    children: [
                      const SizedBox(width: 72),
                      cell('Your order', color: muted),
                      cell('New route', color: p.ink, strong: true),
                    ],
                  ),
                row('Travel', formatTravelTime(r.yourTravel ?? Duration.zero),
                    formatTravelTime(r.travel)),
                row('Distance', formatRouteDistance(r.yourDistanceMeters ?? 0),
                    formatRouteDistance(r.distanceMeters)),
                row('Day ends', _ends(r.yourTravel ?? Duration.zero),
                    _ends(r.travel)),
              ],
            ),
          ),
          _TimingLine(),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Row(
              children: [
                if (keepYours != null) ...[
                  Expanded(child: keepYours),
                  const SizedBox(width: 10),
                ],
                Expanded(child: keepRoute),
              ],
            ),
          ),
          if (widget.onSeeOnMap != null)
            Align(
              alignment: Alignment.center,
              child: TextButton.icon(
                onPressed: widget.onSeeOnMap,
                icon: const Icon(Icons.map_outlined, size: 18),
                label: const Text('See it on the map'),
              ),
            ),
        ],
      ),
    );
  }
}

/// Timing problems on the new route, with the way to fix them (the same
/// fixes as the map's timing sheet: start earlier, move to the next day).
class _TimingLine extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sim = ref.watch(tripSimulationProvider);
    final acked = ref.watch(acknowledgedTimingWarningsProvider);
    if (sim == null) return const SizedBox.shrink();
    final problems = sim.stops
        .where((s) => s.warnings.isNotEmpty && !acked.contains(s.locationId))
        .toList();
    if (problems.isEmpty) return const SizedBox.shrink();
    final first = problems.first;
    final name = ref
            .watch(tripProvider)
            .pinnedLocations
            .where((l) => l.id == first.locationId)
            .firstOrNull
            ?.name ??
        'A stop';
    final more = problems.length - 1;
    const amber = Color(0xFFF5A623);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8, right: 8),
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
        decoration: BoxDecoration(
          color: amber.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: amber.withValues(alpha: 0.5)),
        ),
        child: Row(
          children: [
            const Icon(Icons.warning_amber_rounded, size: 16, color: amber),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '$name: ${first.warnings.first.message}'
                '${more > 0 ? ' · $more more' : ''}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: amber, fontWeight: FontWeight.w700),
              ),
            ),
            TextButton(
              onPressed: () => TimingWarningsSheet.show(context),
              child: const Text('Fix'),
            ),
          ],
        ),
      ),
    );
  }
}
