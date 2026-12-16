import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/lines.dart';
import '../core/haptics.dart';
import '../models/day_plan.dart';
import '../models/day_route_summary.dart';
import '../models/optimize_result.dart';
import '../models/stop_hold.dart';
import '../providers/all_days_route_provider.dart'
    show activeTripDayAxisProvider;
import '../providers/day_plan_provider.dart';
import '../providers/trip_provider.dart';
import '../providers/trip_simulation_provider.dart';
import '../repositories/day_route_summary_store.dart';
import '../services/analytics_service.dart';
import '../services/day_order_actions.dart';
import '../services/timing_fixes.dart';
import '../utils/optimize_result_text.dart';
import '../utils/trip_times.dart';
import 'app_toast.dart';
import 'timing_warnings_sheet.dart';
import 'trip_page_parts.dart' show DayNumberSquare;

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
    this.onShare,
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

  /// "SHARE THIS DAY" (the map's card, flow A): the route as a picture,
  /// right where the new route is shown. Null hides it (the trip page).
  final VoidCallback? onShare;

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
      onShare: onShare,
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
    this.onShare,
    required this.margin,
    this.color,
  });

  final EdgeInsetsGeometry margin;
  final Color? color;
  final OptimizeResult result;
  final Duration stays;
  final int startMinute;
  final VoidCallback? onSeeOnMap;
  final VoidCallback? onShare;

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

  /// "Keep this route": the card goes, and a toast offers Undo for a
  /// few seconds (the day's order before Optimize comes back).
  void _keepRoute() {
    AppHaptics.medium();
    final r = widget.result;
    final repo = ref.read(dayPlanRepositoryProvider);
    AppToast.success(
      context,
      'Route kept',
      duration: const Duration(seconds: 6),
      actionLabel: 'Undo',
      onAction: () {
        AppHaptics.light();
        undoDayOrder(repo, tripId: r.tripId, day: r.day, source: 'result_card');
      },
    );
    _close('route');
  }

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final dayColor = widget.color ?? p.day(0);
    final onDay = p.onDay(dayColor);
    final r = widget.result;
    final compare = r.hasComparison;
    final yoursFirst = r.yoursIsQuicker;

    // The day's number, and the next day's for the move fix.
    final axis = ref.watch(activeTripDayAxisProvider);
    final index = axis.indexWhere((d) =>
        d.year == r.day.year && d.month == r.day.month && d.day == r.day.day);
    final dayNumber = index >= 0 ? index + 1 : null;
    final nextDayNumber =
        index >= 0 && index + 1 < axis.length ? index + 2 : null;

    // The new order as a numbered line, numbered as the map numbers it.
    final plan =
        ref.watch(dayPlansProvider(r.tripId)).valueOrNull?[dayPlanKey(r.day)];
    final holds = holdsOf(plan);
    final byId = {
      for (final l in ref.watch(tripProvider.select((s) => s.pinnedLocations)))
        l.id: l,
    };
    final stops = [
      for (final id in r.savedOrder)
        if (byId[id] case final l? when !l.isDone && !l.isSkipped) l,
    ];
    final numbers = routeNumbers([for (final l in stops) l.id], plan?.startRef);

    final saved = r.saved >= const Duration(minutes: 1) ? r.saved : null;
    // No badge to say it: the card's sentence ("Your order is quicker").
    final sentence = saved == null ? r.headline : null;

    Widget fullButton(String label,
            {required bool filled, required Key key, VoidCallback? onTap}) =>
        SizedBox(
          width: double.infinity,
          height: 52,
          child: filled
              ? FilledButton(
                  key: key,
                  onPressed: onTap,
                  style: FilledButton.styleFrom(
                    backgroundColor: dayColor,
                    foregroundColor: onDay,
                    disabledBackgroundColor: dayColor.withValues(alpha: 0.45),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(4)),
                  ),
                  child: Text(label, style: LinesType.button(onDay, size: 17)),
                )
              : OutlinedButton(
                  key: key,
                  onPressed: onTap,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: p.ink,
                    side: BorderSide(color: p.ink, width: 2),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(4)),
                  ),
                  child: Text(label, style: LinesType.button(p.ink, size: 17)),
                ),
        );

    return Container(
      key: const Key('optimize-result-card'),
      margin: widget.margin,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: p.ink, width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (dayNumber != null) ...[
                DayNumberSquare(number: dayNumber, color: dayColor, size: 28),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Text(
                  r.sameOrder ? 'YOUR ORDER' : 'NEW ROUTE',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: LinesType.heading(p.ink, size: 24),
                ),
              ),
              if (saved != null)
                Container(
                  key: const Key('optimize-result-saved'),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: dayColor,
                    borderRadius: BorderRadius.circular(3),
                  ),
                  child: Text(savedBadge(saved),
                      style: LinesType.button(onDay, size: 13)),
                ),
            ],
          ),
          if (sentence != null) ...[
            const SizedBox(height: 4),
            Text(sentence, style: LinesType.body(p.quiet)),
          ],
          const SizedBox(height: 14),
          if (compare) ...[
            _TravelBar(
              label: 'YOUR ORDER',
              travel: r.yourTravel!,
              of: _longer(r.yourTravel!, r.travel),
              color: p.rule,
              strong: false,
              detail:
                  '${formatRouteDistance(r.yourDistanceMeters!)} · ends ${_ends(r.yourTravel!)}',
            ),
            const SizedBox(height: 12),
          ],
          _TravelBar(
            label: r.sameOrder ? 'YOUR ORDER' : 'NEW ROUTE',
            travel: r.travel,
            of: compare ? _longer(r.yourTravel!, r.travel) : r.travel,
            color: dayColor,
            strong: true,
            detail:
                '${formatRouteDistance(r.distanceMeters)} · ends ${_ends(r.travel)}',
          ),
          if (stops.isNotEmpty) ...[
            const SizedBox(height: 16),
            _StopLine(
              color: dayColor,
              stops: [
                for (final l in stops)
                  (
                    name: l.name,
                    number: numbers[l.id],
                    held: holds[l.id] != null
                  ),
              ],
            ),
          ],
          _TimingCard(nextDayNumber: nextDayNumber),
          const SizedBox(height: 16),
          if (r.sameOrder)
            fullButton('DONE',
                key: const Key('optimize-result-keep-route'),
                filled: true,
                onTap: () => _close('route'))
          else ...[
            fullButton('KEEP THIS ROUTE',
                key: const Key('optimize-result-keep-route'),
                filled: !yoursFirst,
                onTap: _busy ? null : _keepRoute),
            const SizedBox(height: 10),
            fullButton('KEEP MY ORDER',
                key: const Key('optimize-result-keep-yours'),
                filled: yoursFirst,
                onTap: _busy ? null : _keepYours),
          ],
          if (widget.onShare != null) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.center,
              child: TextButton.icon(
                key: const Key('optimize-result-share'),
                onPressed: widget.onShare,
                style: TextButton.styleFrom(foregroundColor: p.ink),
                icon: const Icon(Icons.ios_share_rounded, size: 18),
                label: Text('SHARE THIS DAY',
                    style: LinesType.button(p.ink, size: 15)),
              ),
            ),
          ],
          if (widget.onSeeOnMap != null) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.center,
              child: TextButton.icon(
                onPressed: widget.onSeeOnMap,
                style: TextButton.styleFrom(foregroundColor: p.ink),
                icon: const Icon(Icons.map_outlined, size: 18),
                label: Text('SEE IT ON THE MAP',
                    style: LinesType.button(p.ink, size: 15)),
              ),
            ),
          ],
          if (!r.sameOrder)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Saved for everyone on this trip. You can undo it.',
                textAlign: TextAlign.center,
                style: LinesType.body(p.quiet, size: 12),
              ),
            ),
        ],
      ),
    );
  }

  static Duration _longer(Duration a, Duration b) => a > b ? a : b;
}

/// One route's travel time as a bar (board App-08): its name and when the
/// day ends above, the bar as long as its share of the longer route, the
/// time at its end.
class _TravelBar extends StatelessWidget {
  const _TravelBar({
    required this.label,
    required this.travel,
    required this.of,
    required this.color,
    required this.strong,
    required this.detail,
  });

  final String label;
  final Duration travel;

  /// The longer of the two routes: a full bar.
  final Duration of;
  final Color color;
  final bool strong;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final share = of.inSeconds <= 0
        ? 1.0
        : (travel.inSeconds / of.inSeconds).clamp(0.06, 1.0).toDouble();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(label,
                style: LinesType.button(strong ? p.ink : p.quiet, size: 15)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(detail,
                  textAlign: TextAlign.end,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: LinesType.body(p.quiet, size: 13)),
            ),
          ],
        ),
        const SizedBox(height: 6),
        LayoutBuilder(
          builder: (context, c) => Row(
            children: [
              Container(
                width: (c.maxWidth - 84) * share,
                height: 16,
                color: color,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(resultDuration(travel),
                    maxLines: 1, style: LinesType.heading(p.ink, size: 20)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The new order as a line of numbered circles in the day's colour, names
/// under them (board App-08). A held stop is filled in; the day's start,
/// when it is one of the stops, carries the start flag as on the map.
/// Scrolls sideways when the stops do not fit.
class _StopLine extends StatelessWidget {
  const _StopLine({required this.stops, required this.color});

  final List<({String name, int? number, bool held})> stops;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return LayoutBuilder(builder: (context, c) {
      final n = stops.length;
      final fits = c.maxWidth / n >= 60;
      final slot = fits ? c.maxWidth / n : 68.0;
      final line = SizedBox(
        key: const Key('optimize-result-stops'),
        width: slot * n,
        child: Stack(
          children: [
            if (n > 1)
              Positioned(
                left: slot / 2,
                right: slot / 2,
                top: 15,
                child: Container(height: 2, color: color),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final s in stops)
                  SizedBox(
                    width: slot,
                    child: Column(
                      children: [
                        Container(
                          width: 32,
                          height: 32,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: s.held ? p.action : p.surface,
                            shape: BoxShape.circle,
                            border: Border.all(
                                color: s.held ? p.action : color, width: 2.5),
                          ),
                          child: s.number == 0
                              ? Icon(Icons.flag_rounded,
                                  size: 16, color: s.held ? p.onAction : p.ink)
                              : Text(
                                  s.number == null ? '' : '${s.number}',
                                  style: LinesType.button(
                                      s.held ? p.onAction : p.ink,
                                      size: 15),
                                ),
                        ),
                        const SizedBox(height: 4),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: Text(
                            s.name,
                            textAlign: TextAlign.center,
                            // Two lines break between words only: a
                            // one-word name is cut, not split mid-word.
                            maxLines: s.name.contains(' ') ? 2 : 1,
                            overflow: TextOverflow.ellipsis,
                            style: LinesType.body(p.ink, size: 11),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      );
      return fits
          ? line
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal, child: line);
    });
  }
}

/// The new route's first timing problem with its fixes (board App-08):
/// the place and what is wrong, what the day's start leads to, and the
/// same fixes as the timing sheet: start the day earlier (or later), or
/// move the stop to the next day. More problems open the timing sheet.
class _TimingCard extends ConsumerStatefulWidget {
  const _TimingCard({required this.nextDayNumber});

  /// The day after the card's, for "MOVE TO DAY n"; null past the trip.
  final int? nextDayNumber;

  @override
  ConsumerState<_TimingCard> createState() => _TimingCardState();
}

class _TimingCardState extends ConsumerState<_TimingCard> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() fix, String failed) async {
    if (_busy) return;
    AppHaptics.medium();
    setState(() => _busy = true);
    try {
      await fix();
    } catch (e) {
      if (mounted) AppToast.error(context, failed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sim = ref.watch(tripSimulationProvider);
    final acked = ref.watch(acknowledgedTimingWarningsProvider);
    if (sim == null || sim.stops.isEmpty) return const SizedBox.shrink();
    final firstId = sim.stops.first.locationId;
    final problems = sim.stops
        .where((s) => s.warnings.isNotEmpty && !acked.contains(s.locationId))
        .toList();
    if (problems.isEmpty) return const SizedBox.shrink();
    // A problem with a fix first; a short mid-day wait is only a fact.
    final stop = problems.firstWhere(
        (s) => !isInfoOnlyTiming(s, isFirstStop: s.locationId == firstId),
        orElse: () => problems.first);
    final place = ref
        .watch(tripProvider)
        .pinnedLocations
        .where((l) => l.id == stop.locationId)
        .firstOrNull;
    if (place == null) return const SizedBox.shrink();
    final isFirst = stop.locationId == firstId;
    final infoOnly = isInfoOnlyTiming(stop, isFirstStop: isFirst);
    final start = ref.watch(effectiveTripStartTimeProvider);
    // "4:00 PM" never splits across lines.
    String clock(DateTime t) =>
        formatMinuteOfDay(context, t.hour * 60 + t.minute)
            .replaceAll(' ', '\u00A0');
    final text = timingProblemText(
        name: place.name, stop: stop, start: clock(start), clock: clock);
    final fixAt = infoOnly
        ? null
        : startThatFixes(stop, currentStart: start, isFirstStop: isFirst);
    final more = problems.length - 1;
    final p = LinesPalette.of(context);

    final shape =
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(4));
    return Container(
      key: const Key('optimize-result-timing'),
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: p.error, width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(Icons.schedule_rounded, size: 18, color: p.error),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(text.title,
                        style: LinesType.body(p.error,
                            size: 15, weight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(text.line, style: LinesType.body(p.quiet, size: 13)),
                  ],
                ),
              ),
            ],
          ),
          if (!infoOnly) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                if (fixAt != null) ...[
                  Expanded(
                    child: SizedBox(
                      height: 44,
                      child: FilledButton(
                        key: const Key('optimize-result-start-fix'),
                        onPressed: _busy
                            ? null
                            : () => _run(
                                () => restartDayAt(
                                    ref, TimeOfDay.fromDateTime(fixAt)),
                                'Could not change the start time'),
                        style: FilledButton.styleFrom(
                          backgroundColor: p.action,
                          foregroundColor: p.onAction,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          shape: shape,
                        ),
                        child: FittedBox(
                          child: Text(startShiftLabel(start, fixAt),
                              style: LinesType.button(p.onAction, size: 14)),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: SizedBox(
                    height: 44,
                    child: OutlinedButton(
                      key: const Key('optimize-result-move-fix'),
                      onPressed: _busy
                          ? null
                          : () => _run(
                              () => moveToNextDayAndOptimize(ref, place),
                              'Could not move ${place.name}'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: p.ink,
                        side: BorderSide(color: p.ink, width: 2),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        shape: shape,
                      ),
                      child: FittedBox(
                        child: Text(moveLabel(widget.nextDayNumber),
                            style: LinesType.button(p.ink, size: 14)),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (more > 0)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => TimingWarningsSheet.show(context),
                style: TextButton.styleFrom(
                  foregroundColor: p.ink,
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                ),
                child: Text(
                    '$more MORE ${more == 1 ? 'PROBLEM' : 'PROBLEMS'} · REVIEW',
                    style: LinesType.button(p.ink, size: 13)),
              ),
            ),
        ],
      ),
    );
  }
}
