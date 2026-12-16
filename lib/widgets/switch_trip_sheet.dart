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
import 'static_glow.dart';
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
    final theme = Theme.of(context);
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
            color: theme.scaffoldBackgroundColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 8, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Show on the map',
                        style: theme.textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: own.isLoading && !own.hasValue
                    ? const Center(
                        child: CircularProgressIndicator(strokeWidth: 2))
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
                    16, 12, 16, 12 + MediaQuery.paddingOf(context).bottom),
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(
                        color: theme.dividerColor.withValues(alpha: 0.25)),
                  ),
                ),
                child: const _CreateTripButton(),
              ),
            ],
          ),
        );
      },
    );
  }

  /// The places saved without a trip, shown on the map like a trip is.
  Widget _noTripRow(
      BuildContext context, WidgetRef ref, String? onMapId, int looseCount) {
    final theme = Theme.of(context);
    final onMap = onMapId == null;
    return ListTile(
      key: const ValueKey('switch-trip-no-trip'),
      leading:
          Icon(Icons.bookmark_border_rounded, color: theme.colorScheme.primary),
      title: const Text('No trip'),
      subtitle: Text(
        looseCount == 0
            ? 'Places you save without a trip'
            : looseCount == 1
                ? '1 place saved without a trip'
                : '$looseCount places saved without a trip',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: onMap
          ? Text('On the map',
              style: theme.textTheme.labelMedium
                  ?.copyWith(color: theme.colorScheme.primary))
          : const Icon(Icons.chevron_right),
      selected: onMap,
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
    final theme = Theme.of(context);
    if (rows.isEmpty) {
      return ListView(
        controller: controller,
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 24),
        children: [
          _noTripRow(context, ref, onMapId, looseCount),
          const Divider(height: 1, indent: 56),
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              'No trips yet. The map shows one trip at a time: create one '
              'below to see it here.',
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      );
    }

    return ListView.separated(
      controller: controller,
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 24),
      itemCount: rows.length + 1,
      separatorBuilder: (_, __) => const Divider(height: 1, indent: 56),
      itemBuilder: (context, i) {
        if (i == 0) return _noTripRow(context, ref, onMapId, looseCount);
        final row = rows[i - 1];
        final trip = row.trip;
        final onMap = trip.id == onMapId;
        return ListTile(
          leading: Icon(
            onMap ? Icons.map_rounded : Icons.luggage_outlined,
            color: theme.colorScheme.primary,
          ),
          title: Text(trip.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(_subtitle(row),
              maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: onMap
              ? Text('On the map',
                  style: theme.textTheme.labelMedium
                      ?.copyWith(color: theme.colorScheme.primary))
              : const Icon(Icons.chevron_right),
          selected: onMap,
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

/// The sheet's pinned "Create a trip" button: full width, the app's cyan
/// with black content (set here, not taken from the theme) and the same
/// soft glow as the other create buttons. It closes the sheet and opens
/// the create form over the map; once the trip is made, its trip page
/// replaces the form.
class _CreateTripButton extends StatelessWidget {
  const _CreateTripButton();

  static const _radius = 14.0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textStyle = Theme.of(context).textTheme.titleSmall?.copyWith(
          color: scheme.onPrimary,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.3,
        );
    return StaticGlow(
      shape: BoxShape.rectangle,
      borderRadius: BorderRadius.circular(_radius),
      glowColor: scheme.primary,
      minBlur: 6,
      maxBlur: 16,
      maxSpread: 1,
      minAlpha: 0.12,
      maxAlpha: 0.35,
      child: Material(
        color: scheme.primary,
        borderRadius: BorderRadius.circular(_radius),
        child: InkWell(
          borderRadius: BorderRadius.circular(_radius),
          splashColor: Colors.black12,
          highlightColor: Colors.black12,
          onTap: () {
            AnalyticsService.instance
                .createTripTapped(TripEntrySource.mapSheet);
            final navigator = Navigator.of(context);
            navigator.pop();
            navigator.push(MaterialPageRoute(
                builder: (_) =>
                    const CreateTripScreen(source: TripEntrySource.mapSheet)));
          },
          child: SizedBox(
            height: 52,
            width: double.infinity,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: scheme.onPrimary,
                  ),
                  child:
                      Icon(Icons.add_rounded, size: 20, color: scheme.primary),
                ),
                const SizedBox(width: 10),
                Text('Create a trip', style: textStyle),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
