import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/lines.dart';
import '../providers/all_days_route_provider.dart';
import '../providers/map_ui_state_provider.dart';
import '../providers/trip_day_labeler_provider.dart';
import '../providers/trip_provider.dart';
import 'auto_plan_sheet.dart';
import 'day_plan_panel.dart';
import 'trip_page_parts.dart' show DayNumberSquare;
import '../services/analytics_service.dart';

/// The planning verb has two scopes.
enum PlanScope { day, trip }

/// THE planning sheet: "This day" (where today's route starts and ends,
/// then Optimize) and "Whole trip" (Auto-plan: cities, order, days). One
/// door from the plan sheet's Plan button and the trip page; the engines
/// behind each segment are untouched.
/// Optimize for the map's day ([PlanScope.day]) or Sort into days for the
/// whole trip ([PlanScope.trip]): two separate sheets since the flow plan's
/// step 3, each named after what it does. [screen] ('map' or 'trip') is
/// where the card after Optimize shows.
Future<void> showPlanSheet(BuildContext context,
    {PlanScope initial = PlanScope.day, String screen = 'map'}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => PlanSheet(initial: initial, screen: screen),
  );
}

class PlanSheet extends ConsumerStatefulWidget {
  const PlanSheet(
      {super.key, this.initial = PlanScope.day, this.screen = 'map'});

  final PlanScope initial;
  final String screen;

  @override
  ConsumerState<PlanSheet> createState() => _PlanSheetState();
}

class _PlanSheetState extends ConsumerState<PlanSheet> {
  late final PlanScope _scope = widget.initial;
  bool _tripBusy = false;

  @override
  void initState() {
    super.initState();
    AnalyticsService.instance.enter('plan');
  }

  @override
  void dispose() {
    AnalyticsService.instance.leave('plan');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = LinesPalette.of(context);
    final decoration = BoxDecoration(
      color: p.surface,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
    );
    if (_scope == PlanScope.day) {
      // Optimize is as tall as what it asks (board App-07): no gap above
      // its button, and no taller than the screen allows.
      return ConstrainedBox(
        constraints:
            BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.92),
        child: Container(
          decoration: decoration,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ..._header(theme, p),
              Flexible(child: _dayBody(null)),
            ],
          ),
        ),
      );
    }
    return DraggableScrollableSheet(
      initialChildSize: 0.78,
      minChildSize: 0.45,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scrollController) => Container(
        decoration: decoration,
        child: Column(
          children: [
            ..._header(theme, p),
            Expanded(
              child: AutoPlanPanel(
                scrollController: scrollController,
                onBusyChanged: (busy) {
                  if (mounted) setState(() => _tripBusy = busy);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Handle, title and what is in flight. No close button, as on the
  /// boards: a swipe down or a tap above closes the sheet.
  List<Widget> _header(ThemeData theme, LinesPalette p) => [
        const SizedBox(height: 10),
        Container(
          width: 40,
          height: 4,
          decoration: BoxDecoration(
            color: p.rule,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: Row(
            children: [
              ..._titleLead(p),
              Expanded(
                child: Text(
                  _title(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: LinesType.heading(p.ink, size: 26),
                ),
              ),
            ],
          ),
        ),
        _statusStrip(theme),
      ];

  /// The day's place in the trip, from 1; 0 when it is off the plan.
  int _dayNumber() {
    final day = ref.watch(selectedDateProvider);
    final axis = ref.watch(activeTripDayAxisProvider);
    return axis.indexWhere((d) =>
            d.year == day.year && d.month == day.month && d.day == day.day) +
        1;
  }

  /// "OPTIMIZE DAY 3" (board App-07); a day off the plan goes by its date.
  String _title() {
    if (_scope == PlanScope.trip) return 'SORT INTO DAYS';
    if (ref.watch(allDaysModeProvider)) return 'OPTIMIZE';
    final n = _dayNumber();
    if (n > 0) return 'OPTIMIZE DAY $n';
    final label = ref
        .watch(activeTripDayLabelerProvider)(ref.watch(selectedDateProvider));
    return 'OPTIMIZE ${label.toUpperCase()}';
  }

  /// The day's number square before the title, in the day's colour.
  List<Widget> _titleLead(LinesPalette p) {
    if (_scope == PlanScope.trip) {
      return [
        Icon(Icons.auto_awesome_rounded, color: p.ink, size: 22),
        const SizedBox(width: 10),
      ];
    }
    final n = _dayNumber();
    if (n <= 0 || ref.watch(allDaysModeProvider)) return const [];
    final day = ref.watch(selectedDateProvider);
    final color = ref.watch(
            tripDayColorsProvider)[DateTime(day.year, day.month, day.day)] ??
        p.day(0);
    return [
      DayNumberSquare(number: n, color: color, size: 30),
      const SizedBox(width: 10),
    ];
  }

  /// What is in flight, in one place for both scopes.
  Widget _statusStrip(ThemeData theme) {
    final p = LinesPalette.of(context);
    final optimizing = ref.watch(isGeneratingRouteProvider);
    final String? label = optimizing
        ? "Optimizing today's route…"
        : _tripBusy
            ? 'Applying the plan…'
            : null;
    if (label == null) return const SizedBox(height: 4);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 2, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LinearProgressIndicator(
              minHeight: 2, color: p.action, backgroundColor: p.rule),
          const SizedBox(height: 6),
          Text(label, style: LinesType.body(p.quiet, size: 13)),
        ],
      ),
    );
  }

  Widget _dayBody(ScrollController? scrollController) {
    final theme = Theme.of(context);
    if (ref.watch(allDaysModeProvider)) {
      return _message(theme, Icons.calendar_view_day_rounded,
          'Pick a day on the map first — a route is planned one day at a time.');
    }
    final count =
        ref.watch(locationsForSelectedDateProvider.select((l) => l.length));
    if (count == 0) {
      return _message(theme, Icons.add_location_alt_outlined,
          'Add places to this day first.');
    }
    final isReoptimizing =
        ref.watch(tripProvider.select((s) => s.optimizedRoute.isNotEmpty));
    return DayPlanPanel(
      key: ValueKey(isReoptimizing),
      scrollController: scrollController,
      isReoptimizing: isReoptimizing,
      screen: widget.screen,
    );
  }

  Widget _message(ThemeData theme, IconData icon, String text) {
    final p = LinesPalette.of(context);
    // As tall as the message: the sheet sizes itself to it.
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 24, 32, 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: p.quiet),
            const SizedBox(height: 12),
            Text(text,
                textAlign: TextAlign.center,
                style: LinesType.body(p.quiet, size: 15)),
          ],
        ),
      ),
    );
  }
}
