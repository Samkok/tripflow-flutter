import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../core/theme.dart';
import '../models/location_model.dart';
import '../models/trip.dart';
import '../providers/trip_collaborator_provider.dart';
import '../providers/trip_provider.dart';
import '../services/analytics_service.dart';
import '../services/location_add_service.dart';
import '../services/map_poi_taps.dart';
import '../services/places_gateway.dart';
import '../services/places_service.dart';
import '../utils/external_app_links.dart';
import '../utils/geo_utils.dart';
import '../utils/trip_day_labels.dart';
import 'add_place_sheet.dart' show placeDetailsWithPlaceId;
import 'app_toast.dart';

/// One of Google's own places was tapped on the map: show it and offer to
/// add it to the map's day. The add goes through THE add path
/// ([LocationAddService.addPlace]): write access, same-day duplicate,
/// free-place limit, trip country, dates and tag, like every other door.
///
/// Opening the sheet costs one Place Details request (the same request an
/// add from search makes); the add reuses its answer.
Future<void> showMapPoiSheet(
  BuildContext context, {
  required MapPoi poi,
  required Trip? trip,
  required DateTime day,
}) {
  AnalyticsService.instance.mapPlaceTapped();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppTheme.sheetBarrierColor(context),
    builder: (_) => MapPoiSheet(poi: poi, trip: trip, day: day),
  );
}

/// "About 450 m from Kōdai-ji, stop 3": the nearest stop of the day, as
/// the crow flies (no extra request for a walking time). Null when the day
/// has no stops.
String? nearestStopLine(LatLng from, List<LocationModel> dayStops) {
  if (dayStops.isEmpty) return null;
  var best = 0;
  var bestMeters = double.infinity;
  for (var i = 0; i < dayStops.length; i++) {
    final m = minMetersToAny(from, [dayStops[i].coordinates]);
    if (m < bestMeters) {
      bestMeters = m;
      best = i;
    }
  }
  final distance = bestMeters < 1000
      ? '${((bestMeters / 10).round() * 10).clamp(10, 990)} m'
      : '${(bestMeters / 1000).toStringAsFixed(1)} km';
  return 'About $distance from ${dayStops[best].name}, stop ${best + 1}';
}

class MapPoiSheet extends ConsumerStatefulWidget {
  const MapPoiSheet({
    super.key,
    required this.poi,
    required this.trip,
    required this.day,
  });

  final MapPoi poi;
  final Trip? trip;
  final DateTime day;

  @override
  ConsumerState<MapPoiSheet> createState() => _MapPoiSheetState();
}

class _MapPoiSheetState extends ConsumerState<MapPoiSheet> {
  PlaceDetails? _details;
  bool _loading = true;
  bool _adding = false;

  String get _dayLabel => DayLabeler.forTrip(widget.trip)(widget.day);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    PlaceDetails? details;
    try {
      details =
          await ref.read(placesGatewayProvider).details(widget.poi.placeId);
      if (details != null && details.placeId == null) {
        details = placeDetailsWithPlaceId(details, widget.poi.placeId);
      }
    } catch (e) {
      debugPrint('map place details: $e');
    }
    if (!mounted) return;
    setState(() {
      _details = details;
      _loading = false;
    });
  }

  bool _isOnDay(List<LocationModel> dayStops) {
    final ids = {widget.poi.placeId, _details?.placeId}..remove(null);
    return dayStops.any((l) => l.placeId != null && ids.contains(l.placeId));
  }

  Future<void> _add() async {
    final details = _details;
    if (details == null || _adding) return;
    HapticFeedback.lightImpact();
    setState(() => _adding = true);
    var added = false;
    try {
      added = await LocationAddService(ref).addPlace(
        context,
        details,
        trip: widget.trip,
        day: widget.day,
      );
    } catch (e) {
      if (mounted) AppToast.error(context, 'Could not add the place: $e');
    }
    if (!mounted) return;
    setState(() => _adding = false);
    if (!added) return;
    AnalyticsService.instance.mapPlaceAdded();
    AppToast.success(
      context,
      widget.trip == null
          ? 'Added ${details.name}'
          : 'Added ${details.name} to $_dayLabel',
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final trip = widget.trip;
    final dayStops = ref.watch(locationsForSelectedDateProvider);
    final viewOnly = trip != null &&
        ref.watch(hasWriteAccessProvider(trip.id)).valueOrNull == false;
    final details = _details;
    final name = details?.name.isNotEmpty == true
        ? details!.name
        : (widget.poi.name.isNotEmpty ? widget.poi.name : 'Place');
    final onDay = _isOnDay(dayStops);
    final near = onDay ? null : nearestStopLine(widget.poi.position, dayStops);

    final String addLabel;
    if (onDay) {
      addLabel = 'Already on $_dayLabel';
    } else if (trip == null) {
      addLabel = 'Add to the map';
    } else {
      addLabel = 'Add to $_dayLabel';
    }

    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        decoration: BoxDecoration(
          color: theme.scaffoldBackgroundColor,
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
                  color: theme.dividerColor,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Text(
              'You tapped a place on the map',
              style: theme.textTheme.labelMedium?.copyWith(color: muted),
            ),
            const SizedBox(height: 4),
            Text(
              name,
              key: const ValueKey('map-poi-name'),
              style: theme.textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            if (details != null && details.address.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                details.address,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
            ],
            if (near != null) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(Icons.near_me_outlined, size: 16, color: muted),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(near,
                        style:
                            theme.textTheme.bodySmall?.copyWith(color: muted)),
                  ),
                ],
              ),
            ],
            if (!_loading && details == null) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Could not load this place.',
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: theme.colorScheme.error),
                    ),
                  ),
                  TextButton(onPressed: _load, child: const Text('Try again')),
                ],
              ),
            ],
            const SizedBox(height: 16),
            if (viewOnly)
              Text(
                'You can only view this trip, so you can\'t add places to it.',
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              )
            else
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  key: const ValueKey('map-poi-add'),
                  onPressed: (_loading || _adding || details == null || onDay)
                      ? null
                      : _add,
                  icon: _loading || _adding
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(onDay ? Icons.check : Icons.add),
                  label: Text(addLabel),
                ),
              ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const ValueKey('map-poi-open'),
                onPressed: () => openPlaceInGoogleMaps(
                  name: name,
                  placeId: details?.placeId ?? widget.poi.placeId,
                  coordinates: details?.coordinates ?? widget.poi.position,
                ),
                icon: const Icon(Icons.open_in_new, size: 18),
                label: const Text('Open in Google Maps'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
