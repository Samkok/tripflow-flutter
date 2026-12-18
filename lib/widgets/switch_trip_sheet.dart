import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../models/trip.dart';
import '../providers/local_active_trip_provider.dart';
import '../providers/location_provider.dart';
import '../providers/trip_collaborator_provider.dart';
import '../providers/user_trip_provider.dart';
import '../screens/create_trip_screen.dart';
import '../services/analytics_service.dart';
import '../utils/countries.dart';
import '../core/lines.dart';
import 'lines_kit.dart';
import '../utils/open_trip_on_map.dart';

/// "Which trip should the map show?" — "No trip" (the places saved without
/// one) and every trip the user can open, the current one marked. Picking
/// a trip makes it the map trip and lands on its day; "No trip" clears it.
/// A "Create a trip" button is pinned under the list, trips or not.
Future<void> showSwitchTripSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const SwitchTripSheet(),
  );
}

/// A trip the map can show: own (no permission) or shared ('read' /
/// 'write').
typedef MapTripChoice = ({Trip trip, String? permission});
typedef _Row = MapTripChoice;

/// Every trip the map can show, own trips first, then shared ones, each
/// group by start date (undated trips sit on the far-future anchor, so they
/// fall last on their own). Also the day picker's trip tabs.
List<MapTripChoice> mapTripChoices(
    List<Trip>? own, List<Map<String, dynamic>>? shared) {
  int byStart(_Row a, _Row b) {
    final x = a.trip.startDate, y = b.trip.startDate;
    if (x == null || y == null) return x == null ? (y == null ? 0 : 1) : -1;
    return x.compareTo(y);
  }

  final mine = [
    for (final t in own ?? const <Trip>[]) (trip: t, permission: null)
  ]..sort(byStart);
  final theirs = <_Row>[];
  for (final row in shared ?? const <Map<String, dynamic>>[]) {
    final raw = row['trips'];
    if (raw is! Map) continue;
    try {
      theirs.add((
        trip: Trip.fromJson(Map<String, dynamic>.from(raw)),
        permission: row['permission']?.toString(),
      ));
    } catch (_) {
      // An incomplete embed row is left out rather than crashing the list.
    }
  }
  theirs.sort(byStart);
  return [...mine, ...theirs];
}

class SwitchTripSheet extends ConsumerWidget {
  const SwitchTripSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = LinesPalette.of(context);
    final own = ref.watch(userTripsProvider);
    final shared = ref.watch(sharedTripsProvider);
    final onMapId = ref.watch(localActiveTripIdProvider);
    final looseCount = ref.watch(ownLoosePlaceCountProvider);

    return DraggableScrollableSheet(
      initialChildSize: 0.55,
      minChildSize: 0.35,
      maxChildSize: 0.92,
      expand: false,
      builder: (context, scrollController) {
        return Container(
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // The Lines sheet frame (LinesSheet), kept here because the
              // list scrolls under a fixed head and a pinned button.
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                        color: p.rule, borderRadius: BorderRadius.circular(2)),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'SHOW ON THE MAP',
                        key: const Key('lines-sheet-eyebrow'),
                        style: LinesType.eyebrow(p.actionText, size: 12),
                      ),
                    ),
                    IconButton(
                      key: const Key('lines-sheet-close'),
                      tooltip: 'Close',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: Icon(Icons.close_rounded, color: p.ink),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Text(
                  'PICK A TRIP',
                  key: const Key('lines-sheet-title'),
                  style:
                      LinesType.title(p.ink, size: 30).copyWith(height: 0.95),
                ),
              ),
              Divider(height: 1, thickness: 1, color: p.rule),
              Expanded(
                child: own.isLoading && !own.hasValue
                    ? Center(
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: p.ink))
                    : _list(
                        context,
                        ref,
                        scrollController,
                        mapTripChoices(own.valueOrNull, shared.valueOrNull),
                        onMapId,
                        looseCount),
              ),
              // Always offered, with or without trips (2026-11-29), and
              // pinned so a long list never scrolls it away.
              Container(
                padding: EdgeInsets.fromLTRB(
                    20, 12, 20, 12 + MediaQuery.paddingOf(context).bottom),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: p.rule)),
                ),
                child: const _CreateTripButton(),
              ),
            ],
          ),
        );
      },
    );
  }

  /// One ruled row: a square mark, the name in capitals over a quiet line,
  /// and "ON THE MAP" on the one the map shows (its square filled, the row
  /// tinted) or a chevron.
  static Widget _row(
    BuildContext context, {
    Key? key,
    required IconData icon,
    required String title,
    required String subtitle,
    required bool onMap,
    required VoidCallback onTap,
  }) {
    final p = LinesPalette.of(context);
    return Material(
      color: onMap ? p.pale : Colors.transparent,
      child: InkWell(
        key: key,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 68),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 16, 10),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: onMap ? p.ink : null,
                    border: Border.all(color: p.ink, width: 2),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Icon(icon, size: 18, color: onMap ? p.surface : p.ink),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title.toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: LinesType.heading(p.ink, size: 19),
                      ),
                      if (subtitle.isNotEmpty)
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: LinesType.body(p.quiet, size: 13)
                              .copyWith(height: 18 / 13),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (onMap)
                  Text('ON THE MAP',
                      style: LinesType.eyebrow(p.actionText, size: 12))
                else
                  Icon(Icons.chevron_right_rounded, size: 22, color: p.quiet),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The places saved without a trip, shown on the map like a trip is.
  Widget _noTripRow(
      BuildContext context, WidgetRef ref, String? onMapId, int looseCount) {
    final onMap = onMapId == null;
    return _row(
      context,
      key: const ValueKey('switch-trip-no-trip'),
      icon: Icons.bookmark_border_rounded,
      title: 'No trip',
      subtitle: looseCount == 0
          ? 'Places you save without a trip'
          : looseCount == 1
              ? '1 place saved without a trip'
              : '$looseCount places saved without a trip',
      onMap: onMap,
      onTap: onMap
          ? () => Navigator.of(context).pop()
          : () async {
              await showNoTripOnMap(ref);
              if (context.mounted) Navigator.of(context).pop();
            },
    );
  }

  Widget _list(BuildContext context, WidgetRef ref, ScrollController controller,
      List<_Row> rows, String? onMapId, int looseCount) {
    final p = LinesPalette.of(context);
    final rule = Divider(height: 1, thickness: 1, color: p.rule);
    if (rows.isEmpty) {
      return ListView(
        controller: controller,
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          _noTripRow(context, ref, onMapId, looseCount),
          rule,
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 24, 28, 0),
            child: Text(
              'No trips yet. The map shows one trip at a time: create one '
              'below to see it here.',
              style: LinesType.body(p.quiet, size: 14),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      );
    }

    return ListView.separated(
      controller: controller,
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: rows.length + 1,
      separatorBuilder: (_, __) => rule,
      itemBuilder: (context, i) {
        if (i == 0) return _noTripRow(context, ref, onMapId, looseCount);
        final row = rows[i - 1];
        final trip = row.trip;
        final onMap = trip.id == onMapId;
        return _row(
          context,
          key: ValueKey('switch-trip-${trip.id}'),
          icon: onMap ? Icons.map_rounded : Icons.work_outline_rounded,
          title: trip.name,
          subtitle: _subtitle(row),
          onMap: onMap,
          onTap: onMap
              ? () => Navigator.of(context).pop()
              : () async {
                  await openTripOnMap(ref, trip, source: 'switch_sheet');
                  if (context.mounted) Navigator.of(context).pop();
                },
        );
      },
    );
  }

  /// "Japan · Nov 5 – Nov 9", "No dates yet", "Shared · View only · …".
  String _subtitle(_Row row) {
    final trip = row.trip;
    final parts = <String>[];
    if (row.permission != null) {
      parts.add(row.permission == 'write'
          ? 'Shared · Can edit'
          : 'Shared · View only');
    }
    final country = findCountryByCode(trip.countryCode)?.name;
    if (country != null) parts.add(country);
    if (trip.isUndated) {
      parts.add('No dates yet');
    } else if (trip.startDate != null && trip.endDate != null) {
      final fmt = DateFormat('MMM d');
      parts
          .add('${fmt.format(trip.startDate!)} – ${fmt.format(trip.endDate!)}');
    }
    return parts.join(' · ');
  }
}

/// The sheet's pinned "CREATE A TRIP" button (Lines, filled blue). It
/// closes the sheet and opens the create form over the map; once the trip
/// is made, its trip page replaces the form.
class _CreateTripButton extends StatelessWidget {
  const _CreateTripButton();

  @override
  Widget build(BuildContext context) {
    return LinesButton(
      key: const ValueKey('switch-trip-create'),
      label: 'Create a trip',
      icon: Icons.add_rounded,
      onPressed: () {
        AnalyticsService.instance.createTripTapped(TripEntrySource.mapSheet);
        final navigator = Navigator.of(context);
        navigator.pop();
        navigator.push(MaterialPageRoute(
            builder: (_) =>
                const CreateTripScreen(source: TripEntrySource.mapSheet)));
      },
    );
  }
}
