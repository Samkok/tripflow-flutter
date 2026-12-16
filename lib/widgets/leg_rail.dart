import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/lines.dart';
import '../providers/optimized_map_overlay_provider.dart';
import '../utils/leg_card_text.dart';
import '../models/location_model.dart';
import '../services/analytics_service.dart';
import '../models/transit_fare.dart';
import '../utils/line_badge_colors.dart';
import '../utils/marker_utils.dart';
import 'stop_line.dart';
import '../utils/transit_line_style.dart';

/// The travel segment BETWEEN two stop cards in the trip plan list — the
/// Google-Maps-itinerary treatment in VoyZa's language: a short vertical
/// rail (dotted for walking, solid in the line's official color for
/// transit) beside one compact fact line, expandable transit details, and
/// a tap-through to the leg sheet (mode switcher lives there).
class LegRail extends ConsumerWidget {
  const LegRail({
    super.key,
    required this.legIndex,
    required this.legData,
    required this.from,
    required this.to,
    this.line,
    this.leaveAt,
  });

  final int legIndex;
  final Map<String, dynamic> legData;
  final LocationModel from;
  final LocationModel to;

  /// The day's line (Lines): drawn down the rail column in the day's
  /// colour so the stops above and below join up. Null keeps the dots and
  /// the bar.
  final StopLine? line;

  /// When the plan leaves [from] (the list's stop times). A ride's
  /// departure shows only when it fits this; null hides it.
  final DateTime? leaveAt;

  String _fact(BuildContext context) {
    final distance = ((legData['distance'] as num?) ?? 0).toDouble();
    final duration = legData['duration'] as Duration?;
    final distanceLabel = distance >= 1000
        ? '${(distance / 1000).toStringAsFixed(1)} km'
        : '${distance.round()} m';
    final durationLabel = duration == null || duration == Duration.zero
        ? null
        : duration.inHours > 0
            ? '${duration.inHours}h ${duration.inMinutes % 60}m'
            : '${duration.inMinutes} min';

    final mode = legData['mode'] as String? ?? 'drive';
    final verb = switch (mode) {
      'walk' => 'Walk',
      'transit' => 'Ride',
      'bicycle' => 'Bike',
      'two_wheeler' => 'Motorbike',
      'direct' => 'No route found',
      _ => 'Drive',
    };
    if (mode == 'direct') return '$verb · $distanceLabel direct';
    final fare = TransitFare.ofLeg(legData);
    final fareSuffix = fare == null ? '' : ' · ${fare.label}';
    return durationLabel == null
        ? '$verb · $distanceLabel$fareSuffix'
        : '$verb $durationLabel · $distanceLabel$fareSuffix';
  }

  /// The rail's middle: transit legs with step data render a VERTICAL
  /// segment stack (walk › ride › transfer walk › ride, ↓ between each);
  /// every other mode keeps the plain one-fact line.
  Widget _buildChainOrFact(BuildContext context, ThemeData theme) {
    final mode = legData['mode'] as String? ?? 'drive';
    final steps = (legData['transitSteps'] as List?)?.cast<Map>();
    final factStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontWeight: FontWeight.w600,
    );

    final hasChain = mode == 'transit' &&
        steps != null &&
        steps.isNotEmpty &&
        steps.any((s) => ((s['durationSeconds'] as num?) ?? 0) > 0);
    if (!hasChain) {
      return Text(
        _fact(context),
        style: factStyle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }

    String mins(Map s) {
      final m =
          ((((s['durationSeconds'] as num?) ?? 0) / 60).round()).clamp(1, 999);
      return '$m min';
    }

    // Vertically stacked segments in travel order — walk to the station,
    // ride, transfer walk, next ride… — with a small ↓ between each, the
    // itinerary shape users know from Google Maps. Transfer walks are
    // segments too (only curb-length shuffles under ~20s are dropped).
    final rows = <Widget>[];
    for (final s in steps) {
      final isRide = s['mode'] == 'TRANSIT';
      final secs = ((s['durationSeconds'] as num?) ?? 0).toInt();
      final gateLabel = s['gateLabel'] as String?;
      if (!isRide && gateLabel == null && secs < 20) continue;
      if (rows.isNotEmpty) {
        rows.add(Padding(
          padding: const EdgeInsets.only(left: 1, top: 2, bottom: 2),
          child: Icon(Icons.arrow_downward_rounded,
              size: 13,
              color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.5)),
        ));
      }
      if (isRide) {
        final color = transitLineFill(s);
        final label = (s['lineShort'] as String?) ?? '';
        rows.add(Row(mainAxisSize: MainAxisSize.min, children: [
          if (label.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(5),
              ),
              child: ConstrainedBox(
                // Some route names are whole sentences (e.g. 7327J經高鐵、
                // 長庚、遊客中心) — cap so chip + "Ride · N min" always fit.
                constraints: const BoxConstraints(maxWidth: 120),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: lineBadgeTextColor(color,
                          preferred: transitLineTextColor(s)),
                      fontSize: 11,
                      fontWeight: FontWeight.w800),
                ),
              ),
            )
          else
            Icon(
              MarkerUtils.legModeIcon('transit',
                  vehicleType: s['vehicleType'] as String?),
              size: 14,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          const SizedBox(width: 5),
          Text('Ride · ${mins(s)}', style: factStyle),
        ]));
      } else if (gateLabel != null) {
        // The gate the ride is boarded or left through — "Exit A" — so the
        // plan says which way out of the station, as the map does.
        final isEntrance = s['gate'] == 'entrance';
        rows.add(Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(isEntrance ? Icons.login_rounded : Icons.logout_rounded,
              size: 14, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 5),
          Text('${isEntrance ? 'Entrance' : 'Exit'} $gateLabel',
              style: factStyle),
        ]));
      } else {
        rows.add(Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.directions_walk_rounded,
              size: 14, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 5),
          Text('Walk · ${mins(s)}', style: factStyle),
        ]));
      }
    }
    if (rows.isEmpty) {
      return Text(_fact(context),
          style: factStyle, maxLines: 1, overflow: TextOverflow.ellipsis);
    }
    // The leg's fare closes the stack: one price for the whole journey,
    // rides and transfers included, when Google publishes it.
    final fare = TransitFare.ofLeg(legData);
    if (fare != null) {
      rows.add(Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.confirmation_number_outlined,
              size: 14, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 5),
          Text(fare.label, style: factStyle),
        ]),
      ));
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: rows,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final mode = legData['mode'] as String? ?? 'drive';
    final transit = (legData['transit'] as List?)?.cast<Map<String, dynamic>>();
    final firstSeg =
        (transit != null && transit.isNotEmpty) ? transit.first : null;
    final railColor = mode == 'transit'
        ? transitLineFill(firstSeg)
        : theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.5);

    String? boardTime;
    final dep = firstSeg?['departureTime'] as String?;
    if (dep != null) {
      final parsed = DateTime.tryParse(dep)?.toLocal();
      if (parsed != null) {
        boardTime = MaterialLocalizations.of(context)
            .formatTimeOfDay(TimeOfDay.fromDateTime(parsed));
      }
    }

    void open() {
      // Same request bus the map's leg chips use — MapScreen owns the
      // sheet (this list lives inside it).
      final distance = ((legData['distance'] as num?) ?? 0).toDouble();
      AnalyticsService.instance.legOpened('list');
      ref.read(routeLegSheetRequestProvider.notifier).state =
          RouteLegSheetRequest(
        origin: from,
        destination: to,
        distanceLabel: distance >= 1000
            ? '${(distance / 1000).toStringAsFixed(1)} km'
            : '${distance.round()} m',
        durationLabel: null,
        legIndex: legIndex,
        mode: mode,
        transit: transit,
      );
    }

    final l = line;
    if (l != null) return _linesRow(context, l, mode, transit, open);

    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: open,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          // Multi-segment chains stack vertically — top-align the rail bar,
          // glyph and time against them instead of floating mid-height.
          crossAxisAlignment: (mode == 'transit' &&
                  ((legData['transitSteps'] as List?)?.isNotEmpty ?? false))
              ? CrossAxisAlignment.start
              : CrossAxisAlignment.center,
          children: [
            // The rail: aligned under the cards' leading edge. Dotted for
            // walking (three dots), solid bar otherwise.
            SizedBox(
              width: 34,
              height: 34,
              child: Center(
                child: mode == 'walk' || mode == 'direct'
                    ? Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          for (var i = 0; i < 3; i++)
                            Container(
                              width: 4,
                              height: 4,
                              margin: const EdgeInsets.symmetric(vertical: 2.5),
                              decoration: BoxDecoration(
                                color: railColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                        ],
                      )
                    : Container(
                        width: 5,
                        height: 28,
                        decoration: BoxDecoration(
                          color: railColor,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              MarkerUtils.legModeIcon(mode,
                  vehicleType: firstSeg?['vehicleType'] as String?),
              size: 16,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            // Transit legs with step data render the FULL journey chain —
            // walk 4 min › [87] 30 min › [H] 10 min — matching what the map
            // draws (the old single-badge line hid second rides and the
            // station walks entirely). Other modes keep the one-fact line.
            Expanded(
              child: _buildChainOrFact(context, theme),
            ),
            if (boardTime != null)
              Text(
                boardTime,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            Icon(Icons.chevron_right_rounded,
                size: 16,
                color:
                    theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.6)),
          ],
        ),
      ),
    );
  }

  /// The leg on the day's line (board App-09): the way to travel and how
  /// long as one line in capitals ("20 MIN WALK", "BUS 206 · 15 MIN") with
  /// its icon and a chevron. A transit leg keeps its steps under it (walk
  /// › line › walk) and when it leaves and what it costs (Sam, 2026-12-16);
  /// the leg sheet, a tap away, has the stops and the other ways.
  Widget _linesRow(BuildContext context, StopLine l, String mode,
      List<Map<String, dynamic>>? transit, VoidCallback open) {
    final p = LinesPalette.of(context);
    final rides = transit;
    final label = legListLabel(
      mode: mode,
      rides: rides,
      duration: legData['duration'] as Duration?,
      metres: ((legData['distance'] as num?) ?? 0).toDouble(),
    );
    final steps = mode == 'transit'
        ? legListSteps((legData['transitSteps'] as List?)?.cast<Map>())
        : const <LegStepPiece>[];
    final firstRide = (rides != null && rides.isNotEmpty) ? rides.first : null;
    String? departs;
    final dep =
        DateTime.tryParse((firstRide?['departureTime'] as String?) ?? '')
            ?.toLocal();
    if (dep != null && legDepartureFits(dep, leaveAt)) {
      departs = MaterialLocalizations.of(context)
          .formatTimeOfDay(TimeOfDay.fromDateTime(dep));
    }
    final headway = (firstRide?['headwaySeconds'] as num?)?.toInt() ?? 0;
    final departsLine = mode == 'transit'
        ? legDepartsLine(
            departs: departs,
            everyMinutes:
                headway > 0 ? (headway / 60).round().clamp(1, 999) : null,
            fare: TransitFare.ofLeg(legData)?.label)
        : null;
    // Under the caps line's text, past its icon.
    const detailInset = 17.0 + 6;
    return InkWell(
      key: ValueKey('leg-line-${from.id}-${to.id}'),
      onTap: open,
      child: Stack(
        children: [
          Positioned(
            left: l.inset,
            top: 0,
            bottom: 0,
            width: kStopLineColumn,
            child: CustomPaint(painter: StopLinePainter(l, circle: false)),
          ),
          Padding(
            padding: EdgeInsets.only(
                left: l.inset + kStopLineColumn + 8, top: 6, bottom: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      MarkerUtils.legModeIcon(mode,
                          vehicleType: (rides != null && rides.isNotEmpty)
                              ? rides.first['vehicleType'] as String?
                              : null),
                      size: 17,
                      color: p.quiet,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: LinesType.button(p.quiet, size: 14),
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(Icons.chevron_right_rounded, size: 18, color: p.quiet),
                  ],
                ),
                // One ride and nothing else says no more than the caps
                // line, so the steps show from two pieces up.
                if (steps.length > 1)
                  Padding(
                    key: ValueKey('leg-steps-${from.id}-${to.id}'),
                    padding: const EdgeInsets.only(left: detailInset, top: 4),
                    child: _stepsWrap(p, steps),
                  ),
                if (departsLine != null)
                  Padding(
                    padding: const EdgeInsets.only(left: detailInset, top: 3),
                    child: Text(
                      departsLine,
                      key: ValueKey('leg-departs-${from.id}-${to.id}'),
                      style: LinesType.body(p.quiet, size: 13),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Walk 3 min › [206] 8 min › Exit 3 › walk 1 min, wrapping as needed.
  Widget _stepsWrap(LinesPalette p, List<LegStepPiece> steps) {
    final text = LinesType.body(p.quiet, size: 13);
    Widget piece(LegStepPiece s) {
      switch (s.kind) {
        case LegStepKind.walk:
          return Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.directions_walk_rounded, size: 14, color: p.quiet),
            const SizedBox(width: 2),
            Text('${s.minutes} min', style: text),
          ]);
        case LegStepKind.entrance:
        case LegStepKind.exit:
          final entrance = s.kind == LegStepKind.entrance;
          return Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(entrance ? Icons.login_rounded : Icons.logout_rounded,
                size: 14, color: p.quiet),
            const SizedBox(width: 3),
            Text('${entrance ? 'Entrance' : 'Exit'} ${s.gate}', style: text),
          ]);
        case LegStepKind.ride:
          final color = transitLineFill(s.step);
          final name = ((s.step['lineShort'] as String?) ?? '').trim();
          return Row(mainAxisSize: MainAxisSize.min, children: [
            if (name.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(3),
                ),
                child: ConstrainedBox(
                  // Some route names are whole sentences: cap the chip.
                  constraints: const BoxConstraints(maxWidth: 110),
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: LinesType.text,
                      color: lineBadgeTextColor(color,
                          preferred: transitLineTextColor(s.step)),
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              )
            else
              Icon(
                MarkerUtils.legModeIcon('transit',
                    vehicleType: s.step['vehicleType'] as String?),
                size: 14,
                color: p.quiet,
              ),
            const SizedBox(width: 4),
            Text('${s.minutes} min', style: text),
          ]);
      }
    }

    return Wrap(
      spacing: 3,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (var i = 0; i < steps.length; i++) ...[
          if (i > 0)
            Icon(Icons.chevron_right_rounded,
                size: 14, color: p.quiet.withValues(alpha: 0.6)),
          piece(steps[i]),
        ],
      ],
    );
  }
}
