import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'directions_sheet.dart' show MapsHandOffButtons;

import '../core/lines.dart';
import '../core/theme.dart';
import '../models/location_model.dart';
import '../providers/all_days_route_provider.dart'
    show activeTripDayAxisProvider;
import '../providers/map_ui_state_provider.dart';
import '../providers/trip_collaborator_provider.dart'
    show hasActiveTripWriteAccessProvider;
import '../providers/optimized_map_overlay_provider.dart'
    show RouteLegSheetRequest, formatLegDuration, routeLegSheetRequestFor;
import '../providers/trip_provider.dart';
import '../services/analytics_service.dart';
import '../services/multi_modal_router.dart';
import '../utils/external_app_links.dart';
import '../utils/line_badge_colors.dart';
import '../utils/marker_utils.dart';
import '../models/transit_fare.dart';
import '../utils/routing_place_id.dart';
import '../utils/transit_line_style.dart';
import '../utils/station_gates.dart';
import '../utils/leg_card_text.dart';
import '../utils/trip_dates.dart' show dayKey;
import 'app_toast.dart';
import 'trip_page_parts.dart' show LinesSquareButton;

/// Bottom sheet for one leg of an optimized route — now multi-modal.
///
/// Opened by tapping the leg chip on the map or a timeline rail in the plan
/// sheet. Shows the leg's mode and facts; for transit legs, the ride
/// itinerary (line badge in its official color, board/alight stops,
/// scheduled times, stop count); and a mode switcher that re-routes JUST
/// this leg and remembers the choice for future optimizes.
///
/// Resizable like the trip-plan sheet (drag up to the same 85% ceiling for
/// long transit itineraries, down to the floor to dismiss) but deliberately
/// SOLID, not glass: it sits over a busy map, and a see-through pane made
/// the leg details hard to read — glass was tried and reverted (Aug 2026).
///
/// NOTE: a ride-provider section belongs here (Grab / Uber / Bolt …), gated
/// on the leg's country. It is deliberately absent until the country →
/// provider table in `docs/ride-providers.md` is approved — showing a
/// provider that doesn't operate locally is the bug that started this work.
Future<void> showRouteLegSheet(
  BuildContext context, {
  required LocationModel origin,
  required LocationModel destination,
  required String distanceLabel,
  String? durationLabel,
  int legIndex = -1,
  String mode = 'drive',
  List<Map<String, dynamic>>? transit,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    barrierColor: AppTheme.sheetBarrierColor(context),
    // Dragged to the floor = dismiss. Flutter's own bottom sheet does
    // this (it pops once the DraggableScrollableSheet reaches its minimum,
    // and only while the sheet's route is current). The hand-rolled
    // listener that used to sit here kept its "already popped" flag in
    // the builder closure, which the bottom sheet re-runs on rebuild, so
    // a drag held at the floor could pop TWICE — the second pop took the
    // screen underneath with it.
    builder: (sheetContext) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.55,
      minChildSize: 0.3,
      maxChildSize: 0.85, // same ceiling as the trip-plan sheet
      builder: (c, scrollController) => _RouteLegSheet(
        origin: origin,
        destination: destination,
        distanceLabel: distanceLabel,
        durationLabel: durationLabel,
        legIndex: legIndex,
        mode: mode,
        transit: transit,
        scrollController: scrollController,
      ),
    ),
  );
}

String _modeLabel(String mode) => switch (mode) {
      'walk' => 'on foot',
      'transit' => 'by transit',
      'bicycle' => 'by bike',
      'two_wheeler' => 'by motorcycle',
      'direct' => 'no route found — straight-line estimate',
      _ => 'by car',
    };

class _RouteLegSheet extends ConsumerStatefulWidget {
  const _RouteLegSheet({
    required this.origin,
    required this.destination,
    required this.distanceLabel,
    this.durationLabel,
    required this.legIndex,
    required this.mode,
    this.transit,
    required this.scrollController,
  });

  final LocationModel origin;
  final LocationModel destination;
  final String distanceLabel;
  final String? durationLabel;
  final int legIndex;
  final String mode;
  final List<Map<String, dynamic>>? transit;

  /// From the enclosing [DraggableScrollableSheet] — wiring it to the body
  /// scroll view is what lets a drag anywhere resize/dismiss the sheet.
  final ScrollController scrollController;

  @override
  ConsumerState<_RouteLegSheet> createState() => _RouteLegSheetState();
}

class _RouteLegSheetState extends ConsumerState<_RouteLegSheet> {
  /// The leg on show. Starts as the one the sheet was opened for and moves
  /// with the previous/next stepper, so every leg of the day is reachable
  /// from here — on the map, legs that share a road cannot all be tapped.
  int _legIndex = -1;

  /// The live route's description of the leg on show. Null for previews
  /// (no leg identity) and once the route is gone.
  RouteLegSheetRequest? get _liveRequest {
    if (_legIndex < 0) return null;
    final s = ref.read(tripProvider);
    return routeLegSheetRequestFor(
      legDetails: s.legDetails,
      legPolylines: s.legPolylines,
      ordered: s.optimizedLocationsForSelectedDate,
      startLocationId: s.startLocationId,
      legIndex: _legIndex,
    );
  }

  Map<String, dynamic>? get _liveLeg {
    final legs = ref.read(tripProvider).legDetails;
    return (_legIndex >= 0 && _legIndex < legs.length) ? legs[_legIndex] : null;
  }

  // The leg on show, live when the route still has it, else as opened.
  LocationModel get _origin => _liveRequest?.origin ?? widget.origin;
  LocationModel get _destination =>
      _liveRequest?.destination ?? widget.destination;
  String get _mode => (_liveLeg?['mode'] as String?) ?? widget.mode;
  List<Map<String, dynamic>>? get _transit =>
      (_liveLeg?['transit'] as List?)?.cast<Map<String, dynamic>>() ??
      widget.transit;

  String _nameOf(LocationModel l) => l.name.isEmpty ? 'Your location' : l.name;

  /// Mode being fetched by the switcher; null when idle.
  String? _switching;

  /// Per-mode availability for THIS leg, probed on open. Probes go through
  /// the router's leg cache, so they double as pre-warming: by the time the
  /// user picks a mode, the route is usually already fetched — and modes
  /// with no route render as disabled chips instead of failing on tap.
  /// null = probe still running (chips stay optimistically enabled).
  Map<String, bool>? _available;

  /// What the probe found per mode (null = no route): the cards' times.
  Map<String, LegRoute?>? _probed;

  static const _switchableModes = [
    ('walk', Icons.directions_walk_rounded, 'Walk'),
    ('transit', Icons.directions_transit_rounded, 'Transit'),
    ('drive', Icons.directions_car_rounded, 'Drive'),
    ('bicycle', Icons.directions_bike_rounded, 'Bike'),
    ('two_wheeler', Icons.two_wheeler_rounded, 'Moto'),
  ];

  /// Ranked route options for THIS leg in its current mode. null = still
  /// loading; empty = nothing routed (quiet empty line). Google's default
  /// route leads the list — that's the recommended one.
  List<LegRoute>? _alternatives;
  int? _appliedAltIndex;

  /// The refresh button's round trip: Google asked again for this leg as
  /// of now, the new default applied to the map.
  bool _refreshing = false;
  int? _applyingAltIndex;

  @override
  void initState() {
    super.initState();
    _legIndex = widget.legIndex;
    _probeAvailability();
    _loadAlternatives();
  }

  /// Show another leg of the day's route in this same sheet. The map
  /// follows: highlight, chip and camera all key off the tapped id.
  void _goToLeg(int index) {
    final legs = ref.read(tripProvider).legDetails;
    if (index < 0 || index >= legs.length || index == _legIndex) return;
    setState(() {
      _legIndex = index;
      _alternatives = null;
      _available = null;
      _probed = null;
      _appliedAltIndex = null;
      _applyingAltIndex = null;
      _switching = null;
    });
    ref.read(mapUIStateProvider.notifier).setTappedPolyline('leg_$index');
    ref.read(mapZoomToLegRequestProvider.notifier).state =
        MapZoomToLegRequest(index);
    _probeAvailability();
    _loadAlternatives();
  }

  Future<void> _loadAlternatives() async {
    final forLeg = _legIndex;
    if (_legIndex < 0 || _mode == 'direct') {
      setState(() => _alternatives = const []);
      return;
    }
    // Anchor to the leg's planned board time when it has one, so options
    // rank against the itinerary's clock, not "now".
    DateTime? departure;
    final plannedBoard = _transit?.isNotEmpty == true
        ? DateTime.tryParse((_transit!.first['departureTime'] as String?) ?? '')
        : null;
    departure = plannedBoard ?? DateTime.now().add(const Duration(minutes: 10));
    final options = await MultiModalRouter.fetchLegAlternatives(
      from: _origin.coordinates,
      to: _destination.coordinates,
      fromPlaceId: routingPlaceId(_origin),
      toPlaceId: routingPlaceId(_destination),
      mode: _mode,
      departureTime: departure,
    ).catchError((Object _) => const <LegRoute>[]);
    if (!mounted || forLeg != _legIndex) return; // stepped on meanwhile
    // Mark the option matching the currently applied leg; the recommended
    // top row is only "selected" when it actually is the applied route.
    int? applied;
    final legsNow = ref.read(tripProvider).legDetails;
    Duration? currentDuration;
    double? currentDistance;
    if (_legIndex >= 0 && _legIndex < legsNow.length) {
      currentDuration = legsNow[_legIndex]['duration'] as Duration?;
      currentDistance = (legsNow[_legIndex]['distance'] as num?)?.toDouble();
    }
    for (var i = 0; i < options.length; i++) {
      if (options[i].duration == currentDuration &&
          options[i].distance == currentDistance) {
        applied = i;
        break;
      }
    }
    setState(() {
      _alternatives = options;
      _appliedAltIndex = applied ?? (options.isEmpty ? null : 0);
    });
  }

  /// Ask Google again for this leg, as of right now, and put its new
  /// default route on the map and in this sheet. Transit suggestions move
  /// with the clock — the next departure, a line that stopped running —
  /// and the itinerary was planned at an earlier moment.
  Future<void> _refreshRoute() async {
    if (_legIndex < 0 ||
        _mode == 'direct' ||
        _refreshing ||
        _applyingAltIndex != null ||
        _switching != null) {
      return;
    }
    final forLeg = _legIndex;
    final before = _liveLeg;
    setState(() {
      _refreshing = true;
      _alternatives = null;
    });
    final options = await MultiModalRouter.fetchLegAlternatives(
      from: _origin.coordinates,
      to: _destination.coordinates,
      fromPlaceId: routingPlaceId(_origin),
      toPlaceId: routingPlaceId(_destination),
      mode: _mode,
      departureTime: DateTime.now(),
      refresh: true,
    ).catchError((Object _) => const <LegRoute>[]);
    if (!mounted || forLeg != _legIndex) return;
    if (options.isEmpty) {
      setState(() {
        _refreshing = false;
        _alternatives = const [];
        _appliedAltIndex = null;
      });
      AppToast.warning(context, 'No route found right now');
      return;
    }
    final ok = await ref
        .read(tripProvider.notifier)
        .applyLegRoute(_legIndex, options[0]);
    if (!mounted || forLeg != _legIndex) return;
    setState(() {
      _refreshing = false;
      _alternatives = options;
      _appliedAltIndex = ok ? 0 : null;
    });
    if (!ok) {
      AppToast.error(context, 'Could not update the route');
      return;
    }
    final same = before != null &&
        before['duration'] == options[0].duration &&
        before['distance'] == options[0].distance;
    if (same) {
      AppToast.info(context, 'Route is up to date');
    } else {
      AppToast.success(context, 'Route refreshed');
    }
  }

  Future<void> _applyAlternative(int index) async {
    final options = _alternatives;
    if (options == null || index >= options.length) return;
    if (_applyingAltIndex != null || index == _appliedAltIndex) return;
    setState(() => _applyingAltIndex = index);
    final ok = await ref
        .read(tripProvider.notifier)
        .applyLegRoute(_legIndex, options[index]);
    if (!mounted) return;
    setState(() {
      _applyingAltIndex = null;
      if (ok) _appliedAltIndex = index;
    });
    if (ok) {
      AnalyticsService.instance.legRouteChanged();
      // Sheet stays open on purpose: picking a route is a comparison flow,
      // and the map updates live behind the sheet.
      AppToast.success(context, 'Route updated');
    } else {
      AppToast.warning(context, 'Couldn\'t apply that route');
    }
  }

  Future<void> _probeAvailability() async {
    if (_legIndex < 0) return;
    final forLeg = _legIndex;
    final current = _mode;
    final entries = await Future.wait([
      for (final (m, _, _) in _switchableModes)
        m == current
            ? Future.value(MapEntry<String, LegRoute?>(m, null))
            : MultiModalRouter.routeSingleLeg(
                from: _origin.coordinates,
                to: _destination.coordinates,
                fromPlaceId: routingPlaceId(_origin),
                toPlaceId: routingPlaceId(_destination),
                mode: m,
                departureTime: DateTime.now().add(const Duration(minutes: 10)),
              )
                .then((r) => MapEntry<String, LegRoute?>(m, r))
                .catchError((Object _) => MapEntry<String, LegRoute?>(m, null)),
    ]);
    if (!mounted || forLeg != _legIndex) return; // stepped on meanwhile
    setState(() {
      _available = {
        for (final e in entries) e.key: e.key == current || e.value != null
      };
      _probed = {for (final e in entries) e.key: e.value};
    });
  }

  Future<void> _switchMode(String mode, String currentMode) async {
    if (_switching != null || mode == currentMode) return;
    setState(() => _switching = mode);
    final ok =
        await ref.read(tripProvider.notifier).overrideLegMode(_legIndex, mode);
    if (!mounted) return;
    setState(() => _switching = null);
    if (ok) {
      AnalyticsService.instance.legModeChanged(mode);
      if (ModalRoute.of(context)?.isCurrent ?? true) {
        Navigator.of(context).pop();
      }
      AppToast.success(context, 'Leg updated — this choice is remembered');
    } else {
      AppToast.warning(
          context,
          'No ${_modeLabel(mode).replaceFirst('by ', '')} '
          'route found for this leg');
    }
  }

  String? _localTime(String? rfc3339) {
    if (rfc3339 == null) return null;
    final parsed = DateTime.tryParse(rfc3339)?.toLocal();
    if (parsed == null) return null;
    return MaterialLocalizations.of(context)
        .formatTimeOfDay(TimeOfDay.fromDateTime(parsed));
  }

  @override
  Widget build(BuildContext context) {
    // LIVE leg facts. Route options and mode switches re-route this leg
    // while the sheet stays open (comparison flow), so the header, the
    // itinerary and every gate below read the provider's CURRENT leg —
    // the open-time snapshot went stale the moment "apply" succeeded.
    // The snapshot remains the fallback for preview opens (legIndex < 0)
    // and the brief window before legDetails exist. Watching legDetails
    // re-runs this build only when the route actually changes — one
    // cheap rebuild, no reload, no polling.
    final legsLive = ref.watch(tripProvider.select((s) => s.legDetails));
    // The endpoints come from the live route too (the sheet steps between
    // legs); these re-run the build only when the stops themselves change.
    ref.watch(tripProvider.select((s) => s.optimizedLocationsForSelectedDate));
    ref.watch(tripProvider.select((s) => s.startLocationId));
    final legCount = legsLive.length;
    final live = (_legIndex >= 0 && _legIndex < legsLive.length)
        ? legsLive[_legIndex]
        : null;
    final mode = (live?['mode'] as String?) ?? _mode;
    final transit =
        (live?['transit'] as List?)?.cast<Map<String, dynamic>>() ?? _transit;
    final liveMeters = (live?['distance'] as num?)?.toDouble();
    final distanceLabel = liveMeters == null
        ? widget.distanceLabel
        : liveMeters >= 1000
            ? '${(liveMeters / 1000).toStringAsFixed(1)} km'
            : '${liveMeters.round()} m';
    final liveDuration = live?['duration'] as Duration?;
    final durationLabel = live == null
        ? widget.durationLabel
        : (liveDuration == null ? null : formatLegDuration(liveDuration));
    // The journey's price when Google publishes one for this itinerary.
    final fare = TransitFare.fromJson(_liveLeg?['fare']);
    final subtitle = ((durationLabel == null || durationLabel.isEmpty)
            ? '$distanceLabel · ${_modeLabel(mode)}'
            : '$distanceLabel · $durationLabel ${_modeLabel(mode)}') +
        (fare == null ? '' : ' · ${fare.label}');

    final p = LinesPalette.of(context);
    final real = _legIndex >= 0;
    final s = ref.read(tripProvider);
    final axis = ref.watch(activeTripDayAxisProvider);
    final shownDay = dayKey(ref.watch(selectedDateProvider));
    final dayIdx = axis.indexWhere((d) => d.isAtSameMomentAs(shownDay));
    final eyebrow = legStopsEyebrow(
      ordered: s.optimizedLocationsForSelectedDate,
      startLocationId: s.startLocationId,
      fromId: _origin.id,
      toId: _destination.id,
      dayNumber: real && dayIdx >= 0 ? dayIdx + 1 : null,
    );
    final canEdit =
        ref.watch(hasActiveTripWriteAccessProvider).valueOrNull ?? false;

    // The applied route's "via …", once the options have loaded.
    final alts = _alternatives;
    final applied = _appliedAltIndex;
    final appliedVia = alts != null && applied != null && applied < alts.length
        ? alts[applied].description
        : null;

    // One card per way to travel (board App-10): the leg's own way first
    // with a tick, then the others the probe found a route for (walk,
    // transit and drive wait as "Checking…" while it runs).
    Widget? card(String m) {
      final isCurrent = m == mode;
      if (!isCurrent) {
        final avail = _available;
        if (avail == null
            ? !const {'walk', 'transit', 'drive'}.contains(m)
            : avail[m] != true) {
          return null;
        }
      }
      final r = isCurrent ? null : _probed?[m];
      final rides = isCurrent ? transit : r?.transit;
      final dur = isCurrent ? liveDuration : r?.duration;
      final durText = dur != null
          ? capsDuration(dur)
          : isCurrent
              ? widget.durationLabel?.toUpperCase()
              : null;
      var title = legModeTitle(m, rides);
      if (durText != null && durText.isNotEmpty) {
        title = '$title · ${m == 'direct' ? 'ABOUT ' : ''}$durText';
      }
      String line;
      if (m == 'direct') {
        line = 'No route found: a straight-line estimate';
      } else if (isCurrent) {
        line = rides != null && rides.isNotEmpty
            ? legTransitLine(rides,
                leaves: _localTime(rides.first['departureTime'] as String?))
            : legDistanceLine(liveMeters ?? 0, appliedVia);
        if (liveMeters == null && (rides == null || rides.isEmpty)) {
          line = widget.distanceLabel;
        }
        if (fare != null) line = '$line · ${fare.label}';
      } else if (r == null) {
        line = 'Checking…';
      } else if (rides != null && rides.isNotEmpty) {
        // The probe asked for now, not for the plan's time: no "leaves".
        line = legTransitLine(rides);
      } else {
        line = legDistanceLine(r.distance, r.description);
      }
      return _modeCard(
        p,
        key: ValueKey('leg-mode-$m'),
        icon: m == 'direct'
            ? Icons.straighten_rounded
            : MarkerUtils.legModeIcon(m,
                vehicleType: rides?.isNotEmpty == true
                    ? rides!.first['vehicleType'] as String?
                    : null),
        title: title,
        line: line,
        selected: isCurrent,
        loading: _switching == m,
        onTap:
            isCurrent || _switching != null ? null : () => _switchMode(m, mode),
      );
    }

    final order = [
      mode,
      for (final (m, _, _) in _switchableModes)
        if (m != mode) m,
    ];

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      // Solid, NOT glass (owner call, twice now): this sheet sits over a
      // busy map and a see-through pane made the leg details hard to read.
      child: ColoredBox(
        color: p.surface,
        child: SafeArea(
          top: false,
          // ONE scroll view, wired to the DraggableScrollableSheet's
          // controller: at scroll-top a drag anywhere on the sheet resizes
          // or dismisses it.
          child: SingleChildScrollView(
            controller: widget.scrollController,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: p.rule,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  // "STOP 1 TO STOP 2 · DAY 1", the day's other legs and a
                  // fresh look at this one.
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          eyebrow,
                          key: const ValueKey('leg-eyebrow'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: LinesType.eyebrow(p.quiet),
                        ),
                      ),
                      if (real && legCount > 1) ...[
                        LinesSquareButton(
                          key: const ValueKey('leg-prev'),
                          icon: Icons.chevron_left_rounded,
                          tooltip: 'Previous leg',
                          size: 36,
                          onTap: _legIndex > 0
                              ? () => _goToLeg(_legIndex - 1)
                              : null,
                        ),
                        const SizedBox(width: 6),
                        LinesSquareButton(
                          key: const ValueKey('leg-next'),
                          icon: Icons.chevron_right_rounded,
                          tooltip: 'Next leg',
                          size: 36,
                          onTap: _legIndex < legCount - 1
                              ? () => _goToLeg(_legIndex + 1)
                              : null,
                        ),
                      ],
                      // Ask again as of now: the suggestion was fetched
                      // when the day was planned, and transit changes with
                      // the clock. Real legs only.
                      if (real && mode != 'direct') ...[
                        const SizedBox(width: 6),
                        LinesSquareButton(
                          key: const ValueKey('leg-refresh'),
                          icon: Icons.refresh_rounded,
                          tooltip: 'Refresh route',
                          size: 36,
                          onTap: _refreshing ? null : _refreshRoute,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '${_nameOf(_origin)} to ${_nameOf(_destination)}'
                        .toUpperCase(),
                    key: const ValueKey('leg-title'),
                    style: LinesType.heading(p.ink, size: 24),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  // A preview has no cards: its facts go under the title.
                  if (!real) ...[
                    const SizedBox(height: 4),
                    Text(subtitle, style: LinesType.body(p.quiet)),
                  ],

                  // ── The ways to travel (real legs of a route) ─────────
                  if (real) ...[
                    const SizedBox(height: 16),
                    for (final m in order)
                      if (card(m) case final w?) w,
                    const SizedBox(height: 2),
                    Text(
                      canEdit
                          ? 'Your choice is saved for everyone on this trip, '
                              "and the day's times follow it."
                          : 'You can view this trip but not change it, so '
                              "this choice isn't saved.",
                      key: const ValueKey('leg-choice-note'),
                      style: LinesType.body(p.quiet, size: 13),
                    ),
                  ],

                  // ── The way there, every segment, walks included ──────
                  if (transit != null && transit.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    Text('STEP BY STEP', style: LinesType.eyebrow(p.quiet)),
                    const SizedBox(height: 4),
                    ..._buildJourneySegments(transit),
                  ],

                  // ── Other routes the same way: the departure board ────
                  // Google's ranking IS the structure: the default route
                  // leads with a RECOMMENDED chip; alternates follow.
                  // Tapping applies live — the sheet stays open so
                  // options can be compared on the map.
                  if (real && mode != 'direct' && (alts?.length ?? 0) > 1) ...[
                    const SizedBox(height: 20),
                    Text('OTHER ROUTES', style: LinesType.eyebrow(p.quiet)),
                    const SizedBox(height: 8),
                    for (var i = 0; i < alts!.length; i++)
                      _optionRow(i, alts[i]),
                  ],

                  const SizedBox(height: 20),
                  // Frame this leg on the map (real legs only — previews
                  // have no leg identity to zoom to).
                  if (real) ...[
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: OutlinedButton.icon(
                        key: const ValueKey('leg-show-on-map'),
                        onPressed: () {
                          Navigator.of(context).pop();
                          ref.read(mapZoomToLegRequestProvider.notifier).state =
                              MapZoomToLegRequest(_legIndex);
                        },
                        icon: const Icon(Icons.center_focus_strong_rounded,
                            size: 18),
                        label: Text('SHOW ON THE MAP',
                            style: LinesType.button(p.ink)),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: p.ink,
                          side: BorderSide(color: p.ink, width: 2),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(4)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  // Hand the leg to a maps app (flow plan, "Directions and
                  // legs"): Google Maps, and Apple Maps on iOS; the pick is
                  // remembered for "Go". A leg from where the phone is
                  // leaves the start to the maps app, which knows it live.
                  MapsHandOffButtons(
                    onPick: (app) {
                      Navigator.of(context).pop();
                      final fromMe = _origin.id == 'current_location';
                      AnalyticsService.instance.directionsOpened(
                          source: 'leg_sheet',
                          app: app.name,
                          from: fromMe ? 'me' : 'stop');
                      openDirections(
                        app: app,
                        origin: fromMe ? null : _origin,
                        destination: _destination,
                        mode: mode,
                      );
                    },
                  ),

                  // ── Compliance footnotes ──────────────────────────────
                  // Beta-mode warning is a Google Maps Platform display
                  // REQUIREMENT for walk / two-wheeler results; the
                  // attribution line covers the derived route facts shown
                  // in this sheet.
                  if (mode == 'walk' || mode == 'two_wheeler') ...[
                    const SizedBox(height: 12),
                    Text(
                      mode == 'walk'
                          ? 'Walking routes are in beta and might sometimes be '
                              'missing clear sidewalks or pedestrian paths.'
                          : 'Two-wheeled routes are in beta and might sometimes '
                              'be missing suitable paths.',
                      style: LinesType.body(p.quiet, size: 12),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Center(
                    child: Text.rich(
                      TextSpan(
                        style: LinesType.body(p.quiet, size: 12),
                        children: [
                          const TextSpan(text: 'Travel times from '),
                          TextSpan(
                            text: 'Google Maps',
                            style: LinesType.body(p.ink,
                                size: 12, weight: FontWeight.w600),
                          ),
                        ],
                      ),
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

  /// One way to travel (board App-10): its icon, "BUS 206 · 15 MIN" and
  /// the line under it; the leg's own way framed in ink with a tick.
  Widget _modeCard(
    LinesPalette p, {
    required Key key,
    required IconData icon,
    required String title,
    required String line,
    required bool selected,
    required bool loading,
    required VoidCallback? onTap,
  }) {
    return Padding(
      key: key,
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        selected: selected,
        child: Material(
          color: p.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(4),
            side: BorderSide(
                color: selected ? p.actionLine : p.rule,
                width: selected ? 2 : 1.5),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(4),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Row(
                children: [
                  Icon(icon, size: 24, color: p.ink),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: LinesType.button(p.ink, size: 18)),
                        const SizedBox(height: 2),
                        Text(line,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: LinesType.body(p.quiet, size: 13)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (loading)
                    const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else if (selected)
                    _tick(p),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The chosen one: a tick in an ink circle.
  Widget _tick(LinesPalette p) => Container(
        width: 24,
        height: 24,
        decoration: BoxDecoration(color: p.action, shape: BoxShape.circle),
        child: Icon(Icons.check_rounded, size: 16, color: p.onAction),
      );

  /// The transit journey as a vertical stack — EVERY segment in travel
  /// order, arrows between: walk to the station, each ride (full card),
  /// transfer walks between stations, walk from the last stop. Built from
  /// the leg's step runs when available (route state), falling back to the
  /// ride cards alone for legs routed before step data existed.
  List<Widget> _buildJourneySegments(List<Map<String, dynamic>> rides) {
    List<Map>? runs;
    if (_legIndex >= 0) {
      final legs = ref.read(tripProvider).legDetails;
      if (_legIndex < legs.length) {
        runs = (legs[_legIndex]['transitSteps'] as List?)?.cast<Map>();
      }
    }

    Widget arrow() => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Icon(Icons.arrow_downward_rounded,
              size: 16, color: LinesPalette.of(context).quiet),
        );

    final rideCount = runs?.where((r) => r['mode'] == 'TRANSIT').length ?? -1;
    if (runs == null || runs.isEmpty || rideCount != rides.length) {
      // Fallback: rides only, still vertically stacked with arrows. No run
      // identities here (legacy legs routed before step data existed), so
      // these rows can't select themselves on the map.
      final out = <Widget>[];
      for (var i = 0; i < rides.length; i++) {
        if (i > 0) out.add(arrow());
        out.add(_transitSegment(rides[i]));
      }
      return out;
    }

    final out = <Widget>[];
    var rideIdx = 0;
    for (var j = 0; j < runs.length; j++) {
      final run = runs[j];
      final isRide = run['mode'] == 'TRANSIT';
      final secs = ((run['durationSeconds'] as num?) ?? 0).toInt();
      final gateLabel = run['gateLabel'] as String?;
      if (!isRide && gateLabel == null && secs < 20) {
        continue; // curb-length shuffles
      }
      if (out.isNotEmpty) out.add(arrow());
      if (isRide) {
        out.add(_tappableRun(j, _transitSegment(rides[rideIdx])));
        rideIdx++;
      } else if (gateLabel != null) {
        out.add(_tappableRun(
            j,
            _gateSegment(secs,
                title:
                    '${run['gate'] == 'entrance' ? 'Entrance' : 'Exit'} $gateLabel',
                isEntrance: run['gate'] == 'entrance')));
      } else {
        // Where this walk is TAKING you: the next ride's board stop, or the
        // leg's destination after the last ride.
        final String? toName = rideIdx < rides.length
            ? rides[rideIdx]['boardStop'] as String?
            : _destination.name;
        out.add(_tappableRun(j, _walkSegment(secs, to: toName)));
      }
    }
    return out;
  }

  /// Wraps a journey row so tapping it selects that exact run on the map:
  /// closes the sheet, highlights the run's polyline, zooms to it, and
  /// surfaces its own chip (all driven by the tapped-polyline id).
  Widget _tappableRun(int runIndex, Widget child) {
    if (_legIndex < 0) return child;
    return InkWell(
      borderRadius: BorderRadius.circular(4),
      onTap: () {
        Navigator.of(context).pop();
        ref
            .read(mapUIStateProvider.notifier)
            .setTappedPolyline('leg_${_legIndex}_s$runIndex');
      },
      child: child,
    );
  }

  /// The passage through the station — "Exit A · 1 min" — between the ride
  /// and the street walk, so the journey reads the way the signs do.
  Widget _gateSegment(int seconds,
      {required String title, required bool isEntrance}) {
    final p = LinesPalette.of(context);
    final mins = (seconds / 60).round().clamp(1, 999);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        Icon(isEntrance ? Icons.login_rounded : Icons.logout_rounded,
            size: 18, color: p.quiet),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '$title · $mins min',
            style: LinesType.body(p.ink, weight: FontWeight.w500),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ]),
    );
  }

  Widget _walkSegment(int seconds, {String? to}) {
    final p = LinesPalette.of(context);
    final mins = (seconds / 60).round().clamp(1, 999);
    final hasTo = to != null && to.trim().isNotEmpty;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        Icon(Icons.directions_walk_rounded, size: 18, color: p.quiet),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            hasTo ? 'Walk to $to · $mins min' : 'Walk · $mins min',
            style: LinesType.body(p.ink, weight: FontWeight.w500),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (_legIndex >= 0)
          Icon(Icons.chevron_right_rounded, size: 18, color: p.quiet),
      ]),
    );
  }

  /// Minutes the recommended [option] saves over the APPLIED route; 0 when
  /// it IS the applied route (or nothing is applied).
  int _fasterByMinutes(LegRoute option) {
    final applied = _appliedAltIndex;
    final options = _alternatives;
    if (options == null || applied == null || applied == 0) return 0;
    if (applied >= options.length) return 0;
    final delta = options[applied].duration - option.duration;
    return delta.isNegative ? 0 : delta.inMinutes;
  }

  /// A route option's line badge — the "[N680]" ahead of its times.
  Widget _optionLineBadge(Map<String, dynamic> seg) {
    final fill = transitLineFill(seg);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(3),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 168),
        child: Text(
          (seg['lineShort'] as String?) ?? 'Ride',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
              color: lineBadgeTextColor(fill,
                  preferred: transitLineTextColor(seg)),
              fontSize: 11,
              fontWeight: FontWeight.w800),
        ),
      ),
    );
  }

  /// One route option, departure-board style: bold duration (the decision
  /// fact), identity line (transit badge chain + times / "via …" for
  /// roads), radio-style selection at the right. Index 0 = Google's
  /// default route, chipped RECOMMENDED.
  Widget _optionRow(int index, LegRoute option) {
    final p = LinesPalette.of(context);
    final selected = index == _appliedAltIndex;
    final applying = index == _applyingAltIndex;

    Widget identity;
    if (option.transit != null && option.transit!.isNotEmpty) {
      final dep = _localTime(option.departureTime);
      final arr = _localTime(option.arrivalTime);
      // Wrap, not Row: itineraries with 4-5 rides overflowed the card and
      // the trailing chips were clipped at its edge. Chips flow onto
      // further lines instead, and a single very long route name (some
      // Taiwanese bus routes carry whole sentences) is capped + ellipsized
      // so it can never exceed the card on its own.
      identity = Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        runSpacing: 4,
        children: [
          for (var s = 0; s < option.transit!.length; s++) ...[
            if (s > 0)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text('›', style: LinesType.body(p.quiet, size: 13)),
              ),
            _optionLineBadge(option.transit![s]),
          ],
          if (dep != null && arr != null)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(
                '$dep – $arr',
                style: LinesType.body(p.quiet, size: 13),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
      );
    } else {
      identity = Text(
        legDistanceLine(option.distance, option.description),
        style: LinesType.body(p.quiet, size: 13),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }

    Widget chip(String text, {required bool filled}) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          decoration: BoxDecoration(
            color: filled ? p.action : null,
            border: Border.all(color: filled ? p.action : p.ink, width: 1.5),
            borderRadius: BorderRadius.circular(2),
          ),
          child: Text(text,
              style: LinesType.button(filled ? p.onAction : p.ink, size: 11)),
        );

    return Padding(
      key: ValueKey('leg-option-$index'),
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(4),
          side: BorderSide(
              color: selected ? p.actionLine : p.rule,
              width: selected ? 2 : 1.5),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap:
              _applyingAltIndex != null ? null : () => _applyAlternative(index),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(capsDuration(option.duration),
                              style: LinesType.button(p.ink, size: 17)),
                          // The price beside the time — the two facts a
                          // choice between routes is made on.
                          if (option.fare != null)
                            Text(option.fare!.label,
                                style: LinesType.body(p.quiet,
                                    size: 14, weight: FontWeight.w600)),
                          if (index == 0) chip('RECOMMENDED', filled: false),
                          // The actionable nudge: how much the recommended
                          // option beats the APPLIED route by, right now.
                          if (index == 0 && _fasterByMinutes(option) >= 2)
                            chip('${_fasterByMinutes(option)} MIN FASTER',
                                filled: true),
                        ],
                      ),
                      const SizedBox(height: 4),
                      identity,
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                if (applying)
                  const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else if (selected)
                  _tick(p)
                else
                  Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: p.rule, width: 1.5),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// One ridden vehicle: [badge] line · headsign, board → alight, times.
  Widget _transitSegment(Map<String, dynamic> seg) {
    final p = LinesPalette.of(context);
    final color = transitLineFill(seg);
    final lineShort = (seg['lineShort'] as String?) ?? '';
    // Other lines that serve this same hop, from the leg's route options
    // — Google's "15 or 23". Only once the options have loaded.
    final others = alternativeLinesFor(seg,
        (_alternatives ?? const <LegRoute>[]).map((o) => o.transit).toList());
    final headsign = (seg['headsign'] as String?) ?? '';
    final stops = (seg['stopCount'] as num?)?.toInt() ?? 0;
    final board = (seg['boardStop'] as String?) ?? '';
    final alight = (seg['alightStop'] as String?) ?? '';
    final dep = _localTime(seg['departureTime'] as String?);
    final arr = _localTime(seg['arrivalTime'] as String?);
    // "Departs 11:55 AM · in 8 min · every 10 min" — when the bus comes and
    // how often, so a missed one is a wait, not a lost plan.
    final schedule = transitScheduleLine(
      departureTime: seg['departureTime'] as String?,
      headwaySeconds: (seg['headwaySeconds'] as num?)?.toInt(),
      now: DateTime.now(),
      formatTime: (t) => MaterialLocalizations.of(context)
          .formatTimeOfDay(TimeOfDay.fromDateTime(t)),
    );

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Container(
        padding: const EdgeInsets.all(12),
        // Square corners: Flutter draws mixed border colours only
        // without a radius. The line's colour runs down the left edge.
        decoration: BoxDecoration(
          color: p.surface,
          border: Border(
            left: BorderSide(color: color, width: 4),
            top: BorderSide(color: p.rule, width: 1.5),
            right: BorderSide(color: p.rule, width: 1.5),
            bottom: BorderSide(color: p.rule, width: 1.5),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (lineShort.isNotEmpty)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: Text(
                      lineShort,
                      style: TextStyle(
                          color: lineBadgeTextColor(color,
                              preferred: transitLineTextColor(seg)),
                          fontWeight: FontWeight.w800,
                          fontSize: 13),
                    ),
                  ),
                if (lineShort.isNotEmpty) const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    // Some agencies' headsigns are full sentences already
                    // ("From Kwasa Damansara to Kajang") — prefixing "to"
                    // there produced "to From … to …".
                    headsign.isEmpty
                        ? 'Ride'
                        : (headsign.toLowerCase().startsWith('from ') ||
                                headsign.toLowerCase().startsWith('to ')
                            ? headsign
                            : 'to $headsign'),
                    style: LinesType.body(p.ink, weight: FontWeight.w600),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (stops > 0)
                  Text(
                    '$stops stop${stops == 1 ? '' : 's'}',
                    style: LinesType.body(p.quiet, size: 13),
                  ),
              ],
            ),
            if (schedule != null) ...[
              const SizedBox(height: 6),
              Row(children: [
                Icon(Icons.schedule_rounded, size: 13, color: p.quiet),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    schedule,
                    style: LinesType.body(p.quiet,
                        size: 13, weight: FontWeight.w600),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ]),
            ],
            if (others.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                runSpacing: 4,
                children: [
                  Text('or', style: LinesType.body(p.quiet, size: 13)),
                  for (final o in others) _optionLineBadge(o),
                ],
              ),
            ],
            const SizedBox(height: 8),
            _stopRow(board, dep,
                isBoard: true,
                gate: StationGate.fromJson(seg['boardGate'])?.title),
            const SizedBox(height: 4),
            _stopRow(alight, arr,
                isBoard: false,
                gate: StationGate.fromJson(seg['alightGate'])?.title),
          ],
        ),
      ),
    );
  }

  /// A stop line; [gate] ("Exit A") names the way in or out when known.
  Widget _stopRow(String stop, String? time,
      {required bool isBoard, String? gate}) {
    final p = LinesPalette.of(context);
    final name = stop.isEmpty ? (isBoard ? 'Board' : 'Alight') : stop;
    return Row(
      children: [
        Icon(
          isBoard ? Icons.radio_button_checked : Icons.place_rounded,
          size: 14,
          color: p.quiet,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            gate == null ? name : '$name · $gate',
            style: LinesType.body(p.ink, size: 13),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (time != null)
          Text(
            time,
            style: LinesType.body(p.ink, size: 13, weight: FontWeight.w700),
          ),
      ],
    );
  }
}
