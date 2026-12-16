import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../core/haptics.dart';
import '../core/lines.dart';
import '../models/day_plan.dart';
import '../models/location_model.dart';
import '../models/trip.dart';
import '../providers/all_days_route_provider.dart';
import '../providers/day_plan_provider.dart';
import '../providers/map_ui_state_provider.dart';
import '../providers/maps_app_provider.dart';
import '../providers/trip_listener_provider.dart';
import '../providers/trip_provider.dart';
import '../providers/user_trip_provider.dart';
import '../services/analytics_service.dart';
import '../services/traveller_milestones.dart';
import '../utils/external_app_links.dart';
import '../utils/next_stop.dart';
import '../services/celebrations_prefs.dart';
import 'app_toast.dart';

/// The planned leg into a stop, from the day's drawn route.
class PlannedLeg {
  const PlannedLeg({required this.fromId, this.mode, this.time});

  final String? fromId;
  final String? mode;
  final Duration? time;
}

/// Today's stops as the trip shows them, for "I'm here" and the stamp
/// (flow plan, "On the trip").
class DayRun {
  const DayRun({
    required this.tripName,
    required this.dayNumber,
    required this.color,
    required this.stops,
    this.legs = const {},
  });

  final String tripName;
  final int? dayNumber;
  final Color color;

  /// The day's stops in order, done and skipped ones in place.
  final List<LocationModel> stops;

  /// The drawn route's leg into each stop, by the stop's id.
  final Map<String, PlannedLeg> legs;
}

DateTime _dateOnly(DateTime t) => DateTime(t.year, t.month, t.day);

Trip? _tripOf(WidgetRef ref, String? tripId) {
  if (tripId == null) return null;
  final active = ref.read(realtimeActiveTripProvider).valueOrNull;
  if (active != null && active.id == tripId) return active;
  for (final t in ref.read(userTripsProvider).valueOrNull ?? const <Trip>[]) {
    if (t.id == tripId) return t;
  }
  return null;
}

/// Today's run for [stop]'s trip. The order is the map's route when the map
/// shows today's drawn route, else the day's saved order; [dayStops] (a
/// list that already has the day in order) wins over both.
DayRun dayRunFor(
  WidgetRef ref,
  BuildContext context,
  LocationModel stop, {
  List<LocationModel>? dayStops,
  DateTime? now,
}) {
  final at = now ?? DateTime.now();
  final today = _dateOnly(at);
  final trip = _tripOf(ref, stop.tripId);
  final dayNumber =
      trip == null ? null : TravellerMilestones.tripDayNumber(trip, today);
  final s = ref.read(tripProvider);
  final mapOnToday = _dateOnly(ref.read(selectedDateProvider)) == today &&
      s.optimizedRoute.isNotEmpty &&
      !s.isRoutePreview;

  List<LocationModel> stops;
  if (dayStops != null) {
    stops = dayStops;
  } else {
    final onDay = [
      for (final l in s.pinnedLocations)
        if (l.tripId == stop.tripId && l.isActiveOnDate(today)) l,
    ];
    if (mapOnToday) {
      final rank = <String, int>{
        for (var i = 0; i < s.optimizedLocationsForSelectedDate.length; i++)
          s.optimizedLocationsForSelectedDate[i].id: i,
      };
      onDay.sort((a, b) {
        final ra = rank[a.id], rb = rank[b.id];
        if (ra != null && rb != null) return ra.compareTo(rb);
        if (ra != null) return -1;
        if (rb != null) return 1;
        return a.addedAt.compareTo(b.addedAt);
      });
      stops = onDay;
    } else {
      final plans = stop.tripId == null
          ? null
          : ref.read(dayPlansProvider(stop.tripId!)).valueOrNull;
      stops = orderByPlan(onDay,
          id: (l) => l.id,
          addedAt: (l) => l.addedAt,
          plan: plans?[dayPlanKey(today)]);
    }
  }

  final legs = <String, PlannedLeg>{};
  if (mapOnToday) {
    for (final leg in s.legDetails) {
      final to = leg['toId'] as String?;
      if (to == null) continue;
      legs[to] = PlannedLeg(
        fromId: leg['fromId'] as String?,
        mode: leg['mode'] as String?,
        time: leg['duration'] as Duration?,
      );
    }
  }

  final color = ref.read(tripDayColorsProvider)[today] ??
      LinesPalette.of(context).day(((dayNumber ?? 1) - 1).clamp(0, 99));
  return DayRun(
    tripName: trip?.name ?? 'Today',
    dayNumber: dayNumber,
    color: color,
    stops: stops,
    legs: legs,
  );
}

/// "I'm here" (flow plan, "On the trip"): marks [stop] done, and when the
/// stop is on today a stamp lands with the next stop under it. The same
/// thing as Done on today's stops and the arrival prompt's answer.
Future<void> markHere(
  BuildContext context,
  WidgetRef ref,
  LocationModel stop, {
  required String source,
  List<LocationModel>? dayStops,
  bool closeSheetFirst = false,
}) async {
  final now = DateTime.now();
  final onToday = stop.isActiveOnDate(_dateOnly(now));
  final nav = Navigator.of(context, rootNavigator: true);
  final run =
      onToday ? dayRunFor(ref, context, stop, dayStops: dayStops) : null;
  // Read before the sheet closes: its ref goes with it.
  final trip = ref.read(tripProvider.notifier);
  if (closeSheetFirst) Navigator.of(context).pop();
  await trip.markLocationsAsDone({stop.id}, source: source);
  if (run == null || !nav.mounted) return;
  // Celebrations off (the You tab): a toast says the same in one line.
  if (!await CelebrationsPrefs.isOn()) {
    if (!nav.mounted) return;
    final counted = [
      for (final l in run.stops)
        if (!l.isSkipped) l,
      if (!run.stops.any((l) => l.id == stop.id)) stop,
    ];
    final done = counted.where((l) => l.isDone || l.id == stop.id).length;
    AppToast.success(
        nav.context, '${stop.name} done · $done of ${counted.length} today');
    return;
  }
  await showStamp(nav, run: run, stamped: stop, at: now, source: source);
}

/// Shows the stamp on [nav]. The stop counts as done whatever the list
/// said a moment ago.
Future<void> showStamp(
  NavigatorState nav, {
  required DayRun run,
  required LocationModel stamped,
  required DateTime at,
  required String source,
}) {
  final stops = [
    for (final l in run.stops)
      l.id == stamped.id ? l.copyWith(isDone: true) : l,
  ];
  if (!stops.any((l) => l.id == stamped.id)) {
    stops.add(stamped.copyWith(isDone: true));
  }
  final counted = stops.where((l) => !l.isSkipped).toList();
  final done = counted.where((l) => l.isDone).length;
  final nextId = nextStopIdOn(stops,
      day: _dateOnly(at),
      now: at,
      id: (l) => l.id,
      done: (l) => l.isDone,
      skipped: (l) => l.isSkipped);
  LocationModel? next;
  for (final l in stops) {
    if (l.id == nextId) next = l;
  }
  AnalyticsService.instance
      .stampShown(done: done, total: counted.length, source: source);
  return nav.push(PageRouteBuilder<void>(
    opaque: true,
    fullscreenDialog: true,
    transitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (_, __, ___) => StampPage(
      run: run,
      stamped: stamped,
      at: at,
      done: done,
      total: counted.length,
      dots: [for (final l in counted) l.isDone],
      next: next,
    ),
    transitionsBuilder: (_, a, __, child) =>
        FadeTransition(opacity: a, child: child),
  ));
}

/// The stamp: "Stamped · 3 of 5 today. Two more to go.", the stamp itself
/// (trip, day, place, date and time), the day's dots, then the next stop
/// with its walk and hours and one button to go there.
class StampPage extends ConsumerStatefulWidget {
  const StampPage({
    super.key,
    required this.run,
    required this.stamped,
    required this.at,
    required this.done,
    required this.total,
    required this.dots,
    this.next,
  });

  final DayRun run;
  final LocationModel stamped;
  final DateTime at;
  final int done;
  final int total;
  final List<bool> dots;
  final LocationModel? next;

  @override
  ConsumerState<StampPage> createState() => _StampPageState();
}

class _StampPageState extends ConsumerState<StampPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _land = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
  );

  @override
  void initState() {
    super.initState();
    Future<void>.delayed(const Duration(milliseconds: 140), () {
      if (!mounted) return;
      if (MediaQuery.of(context).disableAnimations) {
        _land.value = 1;
      } else {
        _land.forward();
      }
      AppHaptics.success();
    });
  }

  @override
  void dispose() {
    _land.dispose();
    super.dispose();
  }

  /// "13 min walk" from the drawn route when its leg starts here, else an
  /// estimate from here; then the hours.
  String? _nextLine(LocationModel next) {
    final leg = widget.run.legs[next.id];
    final String walk;
    if (leg != null && leg.fromId == widget.stamped.id && leg.time != null) {
      walk = legTimeText(leg.mode, leg.time!);
    } else {
      walk =
          'about ${aboutWalkMinutes(widget.stamped.coordinates, next.coordinates)} min walk';
    }
    final hours = openUntilOn(next.googleOpeningHours, widget.at);
    return hours == null ? walk : '$walk · $hours';
  }

  void _go(LocationModel next) {
    AppHaptics.light();
    final app = ref.read(mapsAppProvider);
    final leg = widget.run.legs[next.id];
    AnalyticsService.instance
        .directionsOpened(source: 'stamp', app: app.name, from: 'me');
    Navigator.of(context).pop();
    openDirections(
      app: app,
      destination: next,
      mode: leg?.fromId == widget.stamped.id ? leg?.mode : null,
      navigate: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final c = widget.run.color;
    final next = widget.next;
    final dayLabel = widget.run.dayNumber == null
        ? widget.run.tripName
        : '${widget.run.tripName} · Day ${widget.run.dayNumber}';
    final when =
        '${DateFormat('d MMM').format(widget.at)} · ${TimeOfDay.fromDateTime(widget.at).format(context)}';
    return Scaffold(
      backgroundColor: p.surface,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerRight,
                child: IconButton(
                  key: const ValueKey('stamp-close'),
                  tooltip: 'Close',
                  icon: Icon(Icons.close, color: p.ink),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('Stamped',
                          textAlign: TextAlign.center,
                          style: LinesType.title(p.ink, size: 44)),
                      const SizedBox(height: 4),
                      Text(
                        stampCountLine(widget.done, widget.total),
                        key: const ValueKey('stamp-count'),
                        textAlign: TextAlign.center,
                        style: LinesType.body(p.ink,
                            size: 16, weight: FontWeight.w600),
                      ),
                      const SizedBox(height: 24),
                      Center(
                        child: AnimatedBuilder(
                          animation: _land,
                          builder: (_, child) {
                            final t = Curves.easeOutBack.transform(_land.value);
                            return Opacity(
                              opacity: _land.value.clamp(0, 1),
                              child: Transform.scale(
                                  scale: 1.5 - 0.5 * t, child: child),
                            );
                          },
                          child: _Stamp(
                            color: c,
                            top: dayLabel.toUpperCase(),
                            place: widget.stamped.name,
                            bottom: when.toUpperCase(),
                          ),
                        ),
                      ),
                      if (widget.dots.length > 1 &&
                          widget.dots.length <= 12) ...[
                        const SizedBox(height: 24),
                        _Dots(dots: widget.dots, color: c),
                      ],
                      const SizedBox(height: 24),
                      Divider(color: p.actionLine, thickness: 2, height: 2),
                      const SizedBox(height: 16),
                      if (next == null)
                        Text(
                          'Every stop for today is done.',
                          style: LinesType.body(p.quiet, size: 15),
                        )
                      else ...[
                        Text('NEXT STOP', style: LinesType.eyebrow(p.quiet)),
                        const SizedBox(height: 4),
                        Text(
                          next.name,
                          key: const ValueKey('stamp-next'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: LinesType.heading(p.ink, size: 26),
                        ),
                        if (_nextLine(next) case final line?) ...[
                          const SizedBox(height: 2),
                          Text(line,
                              key: const ValueKey('stamp-next-line'),
                              style: LinesType.body(p.quiet, size: 14)),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
              if (next != null)
                FilledButton.icon(
                  key: const ValueKey('stamp-go'),
                  onPressed: () => _go(next),
                  style: FilledButton.styleFrom(
                    backgroundColor: c,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(4)),
                  ),
                  icon: const Icon(Icons.navigation_outlined, size: 20),
                  label: Text(
                    'Go to ${next.name}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: LinesType.button(Colors.white),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The stamp itself: two rings in the day's colour, the words set at a
/// slight angle as a rubber stamp lands.
class _Stamp extends StatelessWidget {
  const _Stamp({
    required this.color,
    required this.top,
    required this.place,
    required this.bottom,
  });

  final Color color;
  final String top;
  final String place;
  final String bottom;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Container(
      key: const ValueKey('stamp'),
      width: 236,
      height: 236,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: p.surface,
        border: Border.all(color: color, width: 9),
      ),
      padding: const EdgeInsets.all(9),
      child: Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: color, width: 2),
        ),
        padding: const EdgeInsets.all(18),
        child: Transform.rotate(
          angle: -0.14,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(top,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: LinesType.eyebrow(color, size: 12)
                      .copyWith(letterSpacing: 2)),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 220),
                  child: Text(
                    place.toUpperCase(),
                    key: const ValueKey('stamp-place'),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    style:
                        LinesType.title(color, size: 30).copyWith(height: 1.0),
                  ),
                ),
              ),
              Container(
                margin: const EdgeInsets.symmetric(vertical: 6),
                height: 4,
                width: 120,
                color: color,
              ),
              Text(bottom,
                  maxLines: 1,
                  style: LinesType.eyebrow(color, size: 14)
                      .copyWith(letterSpacing: 1.5)),
            ],
          ),
        ),
      ),
    );
  }
}

/// One dot per stop of the day, ticked when done, joined by the day's line.
class _Dots extends StatelessWidget {
  const _Dots({required this.dots, required this.color});

  final List<bool> dots;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Row(
      key: const ValueKey('stamp-dots'),
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < dots.length; i++) ...[
          if (i > 0) Container(width: 18, height: 3, color: color),
          Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: dots[i] ? color : p.surface,
              border: Border.all(color: color, width: 3),
            ),
            child: dots[i]
                ? const Icon(Icons.check, size: 15, color: Colors.white)
                : null,
          ),
        ],
      ],
    );
  }
}
