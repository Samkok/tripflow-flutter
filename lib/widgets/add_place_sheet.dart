import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:intl/intl.dart';

import '../core/haptics.dart';
import '../core/lines.dart';
import '../models/saved_location.dart';
import '../models/trip.dart';
import '../providers/local_active_trip_provider.dart';
import '../providers/location_provider.dart';
import '../providers/map_ui_state_provider.dart';
import '../providers/nearby_radius_provider.dart';
import '../providers/paginated_search_provider.dart';
import '../providers/trip_provider.dart';
import '../providers/trip_suggestions_provider.dart';
import '../services/analytics_service.dart';
import '../services/location_add_service.dart';
import '../services/places_gateway.dart';
import '../services/places_service.dart';
import '../services/subscription_limit_service.dart';
import '../utils/countries.dart';
import '../utils/same_day_place_guard.dart';
import '../utils/trip_day_labels.dart';
import '../utils/trip_dates.dart';
import 'app_toast.dart';
import 'nearby_places_picker_sheet.dart';

/// The three ways to name a place.
enum AddPlaceSegment { search, nearby, paste }

/// "Add a place" (flow plan 4.3): THE way to add a place, from every door
/// (the trip page, a day, "To sort", the map's search bar and long hold,
/// the accommodation prompt). Bound to one [trip] (null on a trip-less
/// map: loose places) and to where the place lands: [day], or "To sort"
/// when [day] is null on a trip. The chip in the header shows that place
/// and can change it; a trip's chip also offers "No trip".
///
/// Search, tap, done: a toast confirms with "Change" and "Undo"; the
/// results stay, the row says "Added", ready for the next place. No tag step (the tag comes from
/// Google's place types). At the free limit the sheet still opens and says
/// so; the paywall comes on the add itself. On a traveller's first trip the
/// sheet suggests famous sights of the destination. [onSeeOnMap]: once a
/// place went onto a day, a "See them on the map" button hands that day on.
Future<void> showAddPlaceSheet(
  BuildContext context, {
  required Trip? trip,
  required DateTime? day,
  AddPlaceSegment initial = AddPlaceSegment.search,
  LatLng? nearbyCenter,
  String? nearbyCenterLabel,
  double? nearbyRadius,
  void Function(DateTime day)? onSeeOnMap,
  bool fromDayLine = false,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => AddPlaceSheet(
      trip: trip,
      day: day,
      initial: initial,
      nearbyCenter: nearbyCenter,
      nearbyCenterLabel: nearbyCenterLabel,
      nearbyRadius: nearbyRadius,
      onSeeOnMap: onSeeOnMap,
      fromDayLine: fromDayLine,
    ),
  );
}

/// Where a place lands: a day of [trip], "To sort" ([trip] set, [day]
/// null), or no trip ([trip] null, dated [day]).
class AddPlaceTarget {
  const AddPlaceTarget(this.trip, this.day);
  final Trip? trip;
  final DateTime? day;
}

class AddPlaceSheet extends ConsumerStatefulWidget {
  const AddPlaceSheet({
    super.key,
    required this.trip,
    required this.day,
    this.initial = AddPlaceSegment.search,
    this.nearbyCenter,
    this.nearbyCenterLabel,
    this.nearbyRadius,
    this.onSeeOnMap,
    this.fromDayLine = false,
  });

  final Trip? trip;

  /// The day places land on; null on a trip = "To sort". Without a trip a
  /// null day means today.
  final DateTime? day;
  final AddPlaceSegment initial;

  /// Where "Nearby" looks around. Null: the day's first stop, else the
  /// middle of the map, else the device.
  final LatLng? nearbyCenter;
  final String? nearbyCenterLabel;

  /// The Nearby radius for this opening (an area's circle), in metres;
  /// null uses the remembered one. Not remembered itself.
  final double? nearbyRadius;

  /// "See them on the map", with the day the last place went to.
  final void Function(DateTime day)? onSeeOnMap;

  /// Opened from the "+" at the end of a day's line (boards UX-6b, UX-6c):
  /// the day is the title ("Adding to · Day 1 · Monday") and the search
  /// field sits at the bottom, by the keyboard and the thumb.
  final bool fromDayLine;

  @override
  ConsumerState<AddPlaceSheet> createState() => _AddPlaceSheetState();
}

class _AddPlaceSheetState extends ConsumerState<AddPlaceSheet> {
  late AddPlaceSegment _segment = widget.initial;
  bool _nearbyVisited = false;

  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();
  final _pasteController = TextEditingController();
  Timer? _debounce;

  /// Label of the request in flight; the overlay shows it and blocks taps.
  String? _busy;

  /// Captured in initState: `ref` is unusable from dispose, and the search
  /// state is app-lifetime, so clearing it after unmount is safe.
  late final PaginatedSearchNotifier _search;

  /// Where the next place goes (the chip in the header).
  late Trip? _target = widget.trip;
  late DateTime? _day = widget.trip == null
      ? dayKey(widget.day ?? DateTime.now())
      : (widget.day == null ? null : dayKey(widget.day!));

  /// Places saved while the sheet was open, for the close event.
  int _addedCount = 0;

  /// Google place ids added while the sheet was open: their rows say
  /// "Added".
  final _addedPlaceIds = <String>{};

  /// The day of the trip the last place went onto, for "See them on the
  /// map"; null until one did.
  DateTime? _lastDay;

  Trip? get _trip => _target;
  PlacesGateway get _places => ref.read(placesGatewayProvider);

  @override
  void initState() {
    super.initState();
    _search = ref.read(paginatedSearchProvider.notifier);
    _nearbyVisited = widget.initial == AddPlaceSegment.nearby;
    AnalyticsService.instance.enter('add_place');
  }

  @override
  void dispose() {
    AnalyticsService.instance
      ..addPlaceClosed(added: _addedCount, segment: _segment.name)
      ..leave('add_place');
    _debounce?.cancel();
    _searchController.dispose();
    _searchFocus.dispose();
    _pasteController.dispose();
    // Not synchronously: clearing notifies this (still subscribed) element.
    // Guarded: in a test the container may already have disposed it.
    final search = _search;
    Future.microtask(() {
      if (search.mounted) search.clear();
    });
    super.dispose();
  }

  // ── Where it lands ──────────────────────────────────────────────────

  /// 1-based number of [day] in [trip]; null when it is outside the trip
  /// or the trip has no start.
  static int? _dayNumber(Trip? trip, DateTime day) {
    final start = trip?.startDate;
    if (start == null) return null;
    final n = tripDayNumber(start, day);
    final end = trip!.endDate;
    if (n < 1) return null;
    if (end != null && dayKey(day).isAfter(dayKey(end))) return null;
    return n;
  }

  /// "Day 3", "To sort", "No trip". A day outside the trip reads as its
  /// date.
  static String whereLabel(Trip? trip, DateTime? day) {
    if (trip == null) return 'No trip';
    if (day == null) return 'To sort';
    final n = _dayNumber(trip, day);
    return n != null ? 'Day $n' : DayLabeler.forTrip(trip)(day);
  }

  String get _where => whereLabel(_trip, _day);

  /// The day the next place is written on: null = "To sort".
  DateTime? get _dayForAdd =>
      _trip == null ? (_day ?? dayKey(DateTime.now())) : _day;

  /// The choices of the chip and of "Change": "To sort", each day of the
  /// trip (and the current day when it lies outside), and "No trip".
  List<AddPlaceTarget> _choices() {
    final trip = widget.trip;
    if (trip == null) return const [];
    final out = <AddPlaceTarget>[AddPlaceTarget(trip, null)];
    final start = trip.startDate;
    if (start != null) {
      final first = dayKey(start);
      final last = dayKey(trip.endDate ?? start);
      final count = (daySpanDays(first, last) + 1).clamp(1, 60);
      for (var i = 0; i < count; i++) {
        out.add(AddPlaceTarget(trip, shiftTripDay(first, i)));
      }
    }
    final current = _target == null ? null : _day;
    if (current != null &&
        !out.any((t) => t.day != null && dayKey(t.day!) == current)) {
      out.add(AddPlaceTarget(trip, current));
    }
    out.add(AddPlaceTarget(null, dayKey(DateTime.now())));
    return out;
  }

  /// "Day 3 · Wed 16 Apr" on a dated trip, "Day 3" on an undated one.
  String _choiceLabel(AddPlaceTarget t) {
    final label = whereLabel(t.trip, t.day);
    final trip = t.trip;
    final day = t.day;
    if (trip == null || day == null || trip.isUndated) return label;
    if (_dayNumber(trip, day) == null) return label;
    return '$label · ${DayLabeler.forTrip(trip)(day, pattern: 'EEE d MMM')}';
  }

  void _setTarget(AddPlaceTarget t) {
    final countryChanged = t.trip?.countryCode != _target?.countryCode;
    AppHaptics.tick();
    setState(() {
      _target = t.trip;
      _day = t.day == null ? null : dayKey(t.day!);
    });
    // Results lean to the target's country: ask again for the new one.
    final query = _searchController.text;
    if (countryChanged && query.isNotEmpty) _onSearchChanged(query);
  }

  // ── Shared checks ────────────────────────────────────────────────────

  /// The rows already where the next place lands: the day's (scheduled on
  /// it), or "To sort" (no day).
  Iterable<SavedLocation> _rowsOnDay() {
    final all =
        ref.read(savedLocationsProvider).valueOrNull ?? const <SavedLocation>[];
    final day = _dayForAdd;
    if (day == null) {
      return all.where((l) => l.tripId == _trip?.id && l.scheduledDate == null);
    }
    final key = dayKey(day);
    return all.where((l) =>
        l.tripId == _trip?.id &&
        l.scheduledDate != null &&
        l.isActiveOnDate(key));
  }

  /// Same-day duplicate rule, run before paying for Place Details. "To
  /// sort" has no such rule (the same place may wait there twice).
  bool _isAlreadyOnDay({
    String? placeId,
    String? name,
    double? lat,
    double? lng,
  }) {
    if (_dayForAdd == null) return false;
    final hasId = placeId != null && placeId.isNotEmpty;
    final hasName = name != null && name.isNotEmpty;
    if (!hasId && !hasName) return false;
    final candidate = (
      id: '',
      placeId: placeId,
      name: name ?? '',
      lat: lat ?? double.nan,
      lng: lng ?? double.nan,
    );
    return filterSameDayDuplicates(
      moving: [candidate],
      occupantsOnDay: _rowsOnDay().map(placeKeyOfSaved),
      samePlace: isLikelySamePlace,
    ).allowedIds.isEmpty;
  }

  void _toastDuplicate(String name) =>
      AppToast.warning(context, '"$name" is already planned for $_where');

  /// Writes one place where the chip says, through the app's one add path.
  Future<SavedLocation?> _add(PlaceDetails details,
      {String? tag,
      bool tagConfirmed = false,
      bool skipLimitCheck = false,
      String? alsoPlaceId}) async {
    final row = await LocationAddService(ref).addPlaceRow(
      context,
      details,
      trip: _trip,
      day: _dayForAdd,
      tag: tag,
      tagConfirmed: tagConfirmed,
      skipLimitCheck: skipLimitCheck,
    );
    if (row == null) return null;
    _addedCount++;
    AppHaptics.light();
    if (mounted) {
      setState(() {
        if (details.placeId != null) _addedPlaceIds.add(details.placeId!);
        if (alsoPlaceId != null) _addedPlaceIds.add(alsoPlaceId);
        if (_trip != null && row.scheduledDate != null) {
          _lastDay = dayKey(row.scheduledDate!);
        }
      });
    }
    return row;
  }

  // ── After an add: the toast, Change, Undo ────────────────────────────

  /// "Fushimi Inari Taisha added to Day 3", with "Change" (another day,
  /// "To sort") and "Undo". Works after the sheet has closed too: it holds
  /// the container and the root overlay, not this sheet.
  void _toastAdded(List<SavedLocation> rows, String what) {
    if (rows.isEmpty) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final host = Navigator.of(context, rootNavigator: true).overlay!.context;
    final trip = _trip;
    final hidden = trip == null && ref.read(localActiveTripIdProvider) != null;
    final message = trip == null
        ? (hidden
            ? '$what saved without a trip. To see it, tap the trip name on '
                'the map and pick No trip.'
            : '$what saved without a trip')
        // "Day 1" stays on one line.
        : '$what added to ${_where.replaceAll(' ', '\u00A0')}';
    void undo() => _undoAdd(container, host, rows, what);
    AppToast.success(
      context,
      message,
      duration: const Duration(seconds: 6),
      actionLabel: trip == null ? 'Undo' : 'Change',
      onAction: trip == null
          ? undo
          : () => _changeDay(container, host, trip, rows, what),
      secondLabel: trip == null ? null : 'Undo',
      onSecond: trip == null ? null : undo,
    );
  }

  Future<void> _undoAdd(ProviderContainer container, BuildContext host,
      List<SavedLocation> rows, String what) async {
    final repo = container.read(locationRepositoryProvider);
    for (final row in rows) {
      await repo.deleteLocation(row.id);
    }
    _routeIsStale(container, rows.first.tripId);
    AppHaptics.light();
    if (mounted) {
      setState(() {
        for (final row in rows) {
          _addedPlaceIds.remove(row.placeId);
        }
      });
    }
    if (host.mounted) AppToast.info(host, 'Removed $what');
  }

  Future<void> _changeDay(ProviderContainer container, BuildContext host,
      Trip trip, List<SavedLocation> rows, String what) async {
    final choice = await showModalBottomSheet<AddPlaceTarget>(
      context: host,
      builder: (ctx) => _MoveToSheet(
        title: 'Move $what to',
        choices: [
          for (final c in _choices())
            if (c.trip != null) (target: c, label: _choiceLabel(c)),
        ],
        current: rows.first.scheduledDate == null
            ? null
            : dayKey(rows.first.scheduledDate!),
      ),
    );
    if (choice == null) return;
    final day = choice.day == null ? null : dayKey(choice.day!);
    final all = container.read(savedLocationsProvider).valueOrNull ??
        const <SavedLocation>[];
    final repo = container.read(locationRepositoryProvider);
    var moved = 0;
    for (final row in rows) {
      if (day != null) {
        final occupants = all.where((l) =>
            l.id != row.id &&
            l.tripId == trip.id &&
            l.scheduledDate != null &&
            l.isActiveOnDate(day));
        final dup = filterSameDayDuplicates(
          moving: [placeKeyOfSaved(row)],
          occupantsOnDay: occupants.map(placeKeyOfSaved),
          samePlace: isLikelySamePlace,
        ).allowedIds.isEmpty;
        if (dup) continue;
      }
      await repo.updateLocation(row.id, {
        'scheduled_date': day?.toIso8601String(),
        'scheduled_end_date': null,
      });
      moved++;
    }
    _routeIsStale(container, trip.id);
    final where = whereLabel(trip, day);
    if (mounted && day != null) setState(() => _lastDay = day);
    if (!host.mounted) return;
    if (moved == 0) {
      AppToast.warning(host, '$what is already planned for $where');
    } else {
      AppHaptics.light();
      AppToast.success(host, 'Moved $what to $where');
    }
  }

  /// The map shows this trip: its route no longer matches its places.
  void _routeIsStale(ProviderContainer container, String? tripId) {
    if (tripId != null && tripId == container.read(localActiveTripIdProvider)) {
      container.read(tripProvider.notifier).clearRouteForEdit();
    }
  }

  // ── Search ───────────────────────────────────────────────────────────

  void _onSearchChanged(String value) {
    setState(() {}); // clear-button visibility
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (value.isEmpty) {
        _search.clear();
      } else {
        _search.search(value, countryCodeOverride: _trip?.countryCode);
      }
    });
  }

  /// Back to "ready for the next one": field cleared, keyboard kept.
  void _resetSearch() {
    _debounce?.cancel();
    _searchController.clear();
    _search.clear();
    if (mounted) {
      setState(() {});
      _searchFocus.requestFocus();
    }
  }

  Future<void> _selectPrediction(PlacePrediction prediction) async {
    if (_busy != null) return;
    if (_addedPlaceIds.contains(prediction.placeId)) return;
    if (_isAlreadyOnDay(placeId: prediction.placeId)) {
      _toastDuplicate(prediction.mainText);
      return;
    }
    setState(() => _busy = 'Adding…');
    try {
      var details = await _places.details(prediction.placeId);
      if (!mounted) return;
      if (details == null) {
        AppToast.error(context, 'Failed to get location details');
        return;
      }
      // Place Details may answer with a canonical id that differs from the
      // prediction's; re-check against that one before writing.
      if (details.placeId == null) {
        details = placeDetailsWithPlaceId(details, prediction.placeId);
      }
      if (_isAlreadyOnDay(
        placeId: details.placeId,
        name: details.name,
        lat: details.coordinates.latitude,
        lng: details.coordinates.longitude,
      )) {
        _toastDuplicate(details.name);
        return;
      }
      // The results stay, the row now says "Added": the next place may be
      // in the same list ("temple" → three temples).
      final row = await _add(details, alsoPlaceId: prediction.placeId);
      if (!mounted || row == null) return;
      _toastAdded([row], details.name);
    } catch (e) {
      if (mounted) AppToast.error(context, 'Error: $e');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  // ── Suggested places ─────────────────────────────────────────────────

  Future<void> _addSuggested(NearbyPlace p) async {
    if (_busy != null || _addedPlaceIds.contains(p.placeId)) return;
    // A card tap is not typing: close the keyboard so the cards and
    // "See them on the map" are in view.
    _searchFocus.unfocus();
    if (_isAlreadyOnDay(placeId: p.placeId, name: p.name)) {
      _toastDuplicate(p.name);
      return;
    }
    setState(() => _busy = 'Adding…');
    try {
      final details = await _places.details(p.placeId).catchError((_) => null);
      if (!mounted) return;
      final merged = _mergeNearby(p, details);
      final row = await _add(merged, alsoPlaceId: p.placeId);
      if (!mounted || row == null) return;
      _toastAdded([row], merged.name);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  // ── Paste a link ─────────────────────────────────────────────────────

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData('text/plain');
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty || !mounted) return;
    setState(() {
      _pasteController.text = text;
      _pasteController.selection =
          TextSelection(baseOffset: 0, extentOffset: text.length);
    });
  }

  Future<void> _addFromLink() async {
    final text = _pasteController.text.trim();
    if (text.isEmpty || _busy != null) return;
    setState(() => _busy = 'Decoding link…');
    try {
      final PlaceDetails? details;
      try {
        details = await _places.fromMapsLink(text);
      } on InvalidMapsLink {
        if (mounted) AppToast.warning(context, 'Not a valid Google Maps link');
        return;
      }
      if (!mounted) return;
      if (details == null) {
        AppToast.error(context, 'Could not decode location from URL');
        return;
      }
      if (_isAlreadyOnDay(
        placeId: details.placeId,
        name: details.name,
        lat: details.coordinates.latitude,
        lng: details.coordinates.longitude,
      )) {
        _toastDuplicate(details.name);
        return;
      }
      final row = await _add(details);
      if (!mounted || row == null) return;
      _toastAdded([row], details.name);
      setState(() => _pasteController.clear());
    } catch (e) {
      if (mounted) AppToast.error(context, 'Failed to decode URL: $e');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  // ── Nearby ───────────────────────────────────────────────────────────

  /// Where to look around, and how to say it. The press point when the
  /// map handed one over; otherwise the day's first stop, the middle of
  /// the map, the device — whichever is known first.
  ({LatLng center, String label})? _nearbyAround() {
    final given = widget.nearbyCenter;
    if (given != null) {
      return (
        center: given,
        label: widget.nearbyCenterLabel ?? 'where you tapped'
      );
    }
    final rows = _rowsOnDay().toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    if (rows.isNotEmpty) {
      final r = rows.first;
      return (
        center: LatLng(r.lat, r.lng),
        label: _day == null
            ? 'your first place to sort'
            : 'your first stop that day'
      );
    }
    final camera = ref.read(mapCameraTargetProvider);
    if (camera != null) return (center: camera, label: 'the middle of the map');
    final here = ref.read(tripProvider).currentLocation;
    if (here != null) return (center: here, label: 'where you are');
    return null;
  }

  Future<void> _addNearby(List<NearbyPlace> picked) async {
    if (_busy != null || picked.isEmpty) return;
    // ONE decision — and at most one paywall — for the batch.
    final allowed = await SubscriptionLimitService(ref).canAddPlaces(
        context, picked.length,
        tripId: _trip?.id,
        placeName: picked.length == 1 ? picked.first.name : null);
    if (!mounted || allowed == 0) return;
    setState(() => _busy =
        picked.length == 1 ? 'Adding…' : 'Adding ${picked.length} places…');
    try {
      // Nearby Search alone returns one photo and no country; Place
      // Details fills both in. A failed lookup keeps the nearby row.
      final enriched = await Future.wait(picked
          .map((p) => _places.details(p.placeId).catchError((_) => null)));
      if (!mounted) return;
      final rows = <SavedLocation>[];
      for (var i = 0; i < picked.length; i++) {
        final details = _mergeNearby(picked[i], enriched[i]);
        final row = await _add(details,
            tag: picked[i].tag,
            tagConfirmed: true,
            skipLimitCheck: true,
            alsoPlaceId: picked[i].placeId);
        if (!mounted) return;
        if (row != null) rows.add(row);
      }
      if (rows.isEmpty) return;
      _toastAdded(
          rows, rows.length == 1 ? rows.single.name : '${rows.length} places');
      if (_trip?.id == ref.read(localActiveTripIdProvider)) {
        ref.read(mapUIStateProvider.notifier).clearHighlights();
      }
      // A batch closes the sheet, as the picker did: its ticks would stay
      // on otherwise. The toast (Change, Undo) lives on the root overlay.
      if (mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  // ── Build ────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final lines = LinesPalette.of(context);
    final showMapButton = widget.onSeeOnMap != null && _lastDay != null;
    return DraggableScrollableSheet(
      initialChildSize: 0.9,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scrollController) {
        return Stack(
          children: [
            Column(
              children: [
                Container(
                  margin: const EdgeInsets.only(top: 10, bottom: 8),
                  height: 4,
                  width: 40,
                  decoration: BoxDecoration(
                    color: lines.rule,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                widget.fromDayLine ? _dayHeader(lines) : _header(lines),
                if (_segment == AddPlaceSegment.search && !widget.fromDayLine)
                  _searchField(lines),
                _waysRow(lines),
                Expanded(
                  // The segments keep their state while hidden; the
                  // nearby list is only built once it was opened, so
                  // nobody pays for a request they never asked for.
                  child: IndexedStack(
                    index: _segment.index,
                    children: [
                      _searchBody(lines, scrollController),
                      _nearbyVisited
                          ? _nearbySegment(scrollController)
                          : const SizedBox.shrink(),
                      _pasteSegment(lines),
                    ],
                  ),
                ),
                // From a day's line the field is at the bottom: over the
                // keyboard while one is open, else over the home bar.
                if (widget.fromDayLine && _segment == AddPlaceSegment.search)
                  SafeArea(
                    top: false,
                    bottom: !showMapButton,
                    child: Padding(
                      padding: EdgeInsets.only(
                          top: 8,
                          bottom: showMapButton
                              ? 0
                              : MediaQuery.viewInsetsOf(context).bottom),
                      child: _searchField(lines),
                    ),
                  ),
                if (showMapButton)
                  SafeArea(
                    top: false,
                    child: Padding(
                      // Above the keyboard while one is open.
                      padding: EdgeInsets.fromLTRB(16, 6, 16,
                          10 + MediaQuery.viewInsetsOf(context).bottom),
                      child: SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          key: const ValueKey('add-place-see-on-map'),
                          onPressed: () {
                            final day = _lastDay!;
                            Navigator.of(context).pop();
                            widget.onSeeOnMap!(day);
                          },
                          child: Text('SEE THEM ON THE MAP',
                              style: LinesType.button(
                                  Theme.of(context).colorScheme.onPrimary)),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            if (_busy != null) _busyOverlay(lines, _busy!),
          ],
        );
      },
    );
  }

  Widget _header(LinesPalette lines) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('ADD A PLACE',
                    style: LinesType.title(lines.ink, size: 28)),
                _freePlacesLine(lines),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _targetChip(lines),
          IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }

  /// The header from a day's line (board UX-6c): "ADDING TO", then the
  /// day's square and "DAY 1 · MONDAY" as the title. A trip's title opens
  /// the same choices as the chip.
  Widget _dayHeader(LinesPalette lines) {
    final trip = _trip;
    final day = _day;
    final n = trip != null && day != null ? _dayNumber(trip, day) : null;
    var title = _where;
    if (n != null && trip != null && !trip.isUndated) {
      title = '$title · ${DateFormat.EEEE().format(day!)}';
    }
    Widget heading = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (n != null) ...[
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            color: lines.day(n - 1),
            child: Text('$n',
                style:
                    LinesType.heading(lines.onDay(lines.day(n - 1)), size: 17)),
          ),
          const SizedBox(width: 8),
        ],
        Flexible(
          child: Text(
            title.toUpperCase(),
            key: const ValueKey('add-place-where'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: LinesType.title(lines.ink, size: 22),
          ),
        ),
        if (widget.trip != null)
          Icon(Icons.expand_more, size: 20, color: lines.ink),
      ],
    );
    if (widget.trip != null) {
      heading = PopupMenuButton<AddPlaceTarget>(
        key: const ValueKey('add-place-target'),
        tooltip: 'Where the place goes',
        position: PopupMenuPosition.under,
        onSelected: _setTarget,
        itemBuilder: (_) => [
          for (final c in _choices())
            CheckedPopupMenuItem<AddPlaceTarget>(
              value: c,
              checked: c.trip?.id == _trip?.id &&
                  (c.day == null ? _day == null : _day == dayKey(c.day!)),
              child: Text(_choiceLabel(c),
                  maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
        ],
        child: heading,
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('ADDING TO',
                    style: LinesType.eyebrow(lines.quiet, size: 12)),
                const SizedBox(height: 4),
                heading,
                _freePlacesLine(lines),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }

  /// Free plan only: how many of the free places are left, so the paywall
  /// at the next one is no surprise. At the limit the sheet still opens;
  /// the paywall comes on the add.
  Widget _freePlacesLine(LinesPalette lines) {
    final left = ref.watch(freePlacesLeftForTripProvider(_trip?.id));
    if (left == null) return const SizedBox.shrink();
    const total = SubscriptionLimitService.freePlaceAllowance;
    final text = left == 0
        ? 'Free places used — the next one needs Pro'
        : '$left of $total free places left';
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(
        text,
        key: const ValueKey('add-place-counter'),
        style: LinesType.body(left == 0 ? lines.error : lines.quiet, size: 12),
      ),
    );
  }

  /// "ADDING TO [3] DAY 3": where the place lands. Opened for a trip, a
  /// menu: "To sort", each day, "No trip".
  Widget _targetChip(LinesPalette lines) {
    final trip = _trip;
    final day = _day;
    final n = trip != null && day != null ? _dayNumber(trip, day) : null;
    final badgeColor = n != null ? lines.day(n - 1) : lines.ink;
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        border: Border.all(color: lines.ink, width: 1.5),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('ADDING TO', style: LinesType.eyebrow(lines.quiet, size: 11)),
          const SizedBox(width: 6),
          if (n != null) ...[
            Container(
              width: 20,
              height: 20,
              alignment: Alignment.center,
              color: badgeColor,
              child: Text('$n',
                  style: LinesType.eyebrow(lines.onDay(badgeColor), size: 12)),
            ),
            const SizedBox(width: 6),
          ],
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 110),
            child: Text(
              _where.toUpperCase(),
              key: const ValueKey('add-place-where'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: LinesType.eyebrow(lines.ink, size: 14),
            ),
          ),
          if (widget.trip != null)
            Icon(Icons.expand_more, size: 18, color: lines.ink),
        ],
      ),
    );
    if (widget.trip == null) return chip;
    return PopupMenuButton<AddPlaceTarget>(
      key: const ValueKey('add-place-target'),
      tooltip: 'Where the place goes',
      position: PopupMenuPosition.under,
      onSelected: _setTarget,
      itemBuilder: (_) => [
        for (final c in _choices())
          CheckedPopupMenuItem<AddPlaceTarget>(
            value: c,
            checked: c.trip?.id == _trip?.id &&
                (c.day == null ? _day == null : _day == dayKey(c.day!)),
            child: Text(_choiceLabel(c),
                maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
      ],
      child: chip,
    );
  }

  Widget _searchField(LinesPalette lines) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: TextField(
        key: const ValueKey('add-place-search'),
        cursorOpacityAnimates: false,
        controller: _searchController,
        focusNode: _searchFocus,
        autofocus: widget.initial == AddPlaceSegment.search,
        textInputAction: TextInputAction.search,
        style: LinesType.body(lines.ink, size: 16, weight: FontWeight.w500),
        decoration: InputDecoration(
          hintText: 'Search for a place',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: _searchController.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear',
                  icon: const Icon(Icons.close),
                  onPressed: _resetSearch,
                ),
        ),
        onChanged: _onSearchChanged,
      ),
    );
  }

  /// "Nearby" and "Paste a link". The open one is filled; tapping it again
  /// goes back to the search.
  Widget _waysRow(LinesPalette lines) {
    Widget way(AddPlaceSegment s, IconData icon, String label) {
      final on = _segment == s;
      final onPrimary = lines.onAction;
      final style = LinesType.button(on ? onPrimary : lines.ink, size: 14);
      void tap() {
        AppHaptics.tick();
        setState(() {
          _segment = on ? AddPlaceSegment.search : s;
          if (_segment == AddPlaceSegment.nearby) _nearbyVisited = true;
        });
      }

      final child = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(on ? Icons.close : icon,
              size: 16, color: on ? onPrimary : lines.ink),
          const SizedBox(width: 6),
          Text(label.toUpperCase(), style: style),
        ],
      );
      const pad = EdgeInsets.symmetric(horizontal: 12, vertical: 8);
      return on
          ? FilledButton(
              key: ValueKey('add-place-way-${s.name}'),
              onPressed: tap,
              style: FilledButton.styleFrom(
                  padding: pad, minimumSize: const Size(0, 36)),
              child: child,
            )
          : OutlinedButton(
              key: ValueKey('add-place-way-${s.name}'),
              onPressed: tap,
              style: OutlinedButton.styleFrom(
                  padding: pad, minimumSize: const Size(0, 36)),
              child: child,
            );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            way(AddPlaceSegment.nearby, Icons.near_me_outlined, 'Nearby'),
            way(AddPlaceSegment.paste, Icons.link, 'Paste a link'),
          ],
        ),
      ),
    );
  }

  // ── Search body: results, suggestions, attribution ───────────────────

  Widget _searchBody(LinesPalette lines, ScrollController scrollController) {
    final query = _searchController.text;
    final suggestions = _trip == null
        ? const <NearbyPlace>[]
        : ref.watch(tripSuggestionsProvider(_trip!.id)).valueOrNull ??
            const <NearbyPlace>[];
    final destination = _trip == null
        ? null
        : ref.watch(
            firstTripDestinationsProvider.select((all) => all[_trip!.id]));
    final children = <Widget>[];
    var canLoadMore = false;

    if (query.isEmpty) {
      if (suggestions.isEmpty) {
        final country = findCountryByCode(_trip?.countryCode)?.name;
        children.add(Padding(
          padding: const EdgeInsets.fromLTRB(20, 32, 20, 8),
          child: Column(
            children: [
              Text('Type a place name to start searching',
                  textAlign: TextAlign.center,
                  style: LinesType.body(lines.quiet, size: 14)),
              if (country != null) ...[
                const SizedBox(height: 4),
                Text('Results favour $country',
                    style: LinesType.body(lines.quiet, size: 12)),
              ],
            ],
          ),
        ));
      }
    } else {
      final state = ref.watch(paginatedSearchProvider);
      if (state.isLoading && state.results.isEmpty) {
        children.add(const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
        ));
      } else if (state.error != null && state.results.isEmpty) {
        children.add(Padding(
          padding: const EdgeInsets.all(16),
          child:
              Text('Error: ${state.error}', style: LinesType.body(lines.error)),
        ));
      } else if (state.results.isEmpty) {
        children.add(Padding(
          padding: const EdgeInsets.all(24),
          child: Center(
            child: Text('No places found',
                style: LinesType.body(lines.quiet, size: 14)),
          ),
        ));
      } else {
        canLoadMore = state.hasMore;
        for (final p in state.results) {
          children.add(_resultRow(lines, p));
        }
        if (state.hasMore) {
          children.add(Padding(
            padding: const EdgeInsets.all(16),
            child: Center(
              child: state.isLoading
                  ? const SizedBox(
                      height: 22,
                      width: 22,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const SizedBox.shrink(),
            ),
          ));
        }
      }
    }

    if (suggestions.isNotEmpty) {
      children.add(_suggestionsSection(
          lines, destination?.name ?? _trip?.name ?? '', suggestions));
    }
    children.add(Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      child: Text.rich(
        TextSpan(children: [
          const TextSpan(text: 'Place details and travel times from '),
          TextSpan(
            text: 'Google Maps',
            style: LinesType.body(lines.ink, size: 12, weight: FontWeight.w600),
          ),
        ]),
        style: LinesType.body(lines.quiet, size: 12),
      ),
    ));

    return NotificationListener<ScrollUpdateNotification>(
      onNotification: (n) {
        if (canLoadMore &&
            n.metrics.pixels >= n.metrics.maxScrollExtent * 0.8) {
          _search.loadMore();
        }
        return false;
      },
      // From a day's line the results stand on the field at the bottom
      // (board UX-6c), so a short list is next to the thumb.
      child: widget.fromDayLine
          ? CustomScrollView(
              controller: scrollController,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: children,
                  ),
                ),
              ],
            )
          : ListView(
              controller: scrollController,
              padding: EdgeInsets.zero,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: children,
            ),
    );
  }

  Widget _resultRow(LinesPalette lines, PlacePrediction p) {
    final added = _addedPlaceIds.contains(p.placeId);
    return InkWell(
      key: ValueKey('add-place-result-${p.placeId}'),
      onTap: added ? null : () => _selectPrediction(p),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 16),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: lines.rule)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(p.mainText,
                      style: LinesType.body(lines.ink,
                          size: 15, weight: FontWeight.w600)),
                  if (p.secondaryText.isNotEmpty)
                    Text(p.secondaryText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: LinesType.body(lines.quiet, size: 12)),
                  if (p.distanceMeters != null)
                    Text(_formatDistance(p.distanceMeters!),
                        style: LinesType.body(lines.quiet,
                            size: 12, weight: FontWeight.w600)),
                ],
              ),
            ),
            const SizedBox(width: 10),
            added ? _addedBadge(lines) : _plusBox(lines),
          ],
        ),
      ),
    );
  }

  Widget _addedBadge(LinesPalette lines) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        color: lines.day(2),
        child: Text('ADDED',
            style: LinesType.eyebrow(lines.onDay(lines.day(2)), size: 12)),
      );

  Widget _plusBox(LinesPalette lines) => Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          border: Border.all(color: lines.ink, width: 1.5),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Icon(Icons.add, size: 20, color: lines.ink),
      );

  /// "POPULAR IN KYOTO": the first trip's suggested places, one tap each.
  Widget _suggestionsSection(
      LinesPalette lines, String destination, List<NearbyPlace> places) {
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text('POPULAR IN ${destination.toUpperCase()}',
                style: LinesType.eyebrow(lines.quiet, size: 13)),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 148,
            child: ListView.separated(
              key: const ValueKey('add-place-suggestions'),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: places.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (_, i) => _suggestionCard(lines, places[i]),
            ),
          ),
        ],
      ),
    );
  }

  Widget _suggestionCard(LinesPalette lines, NearbyPlace p) {
    final added = _addedPlaceIds.contains(p.placeId);
    final type = p.primaryType == null ? null : _humanize(p.primaryType!);
    return InkWell(
      key: ValueKey('add-place-suggestion-${p.placeId}'),
      onTap: added ? null : () => _addSuggested(p),
      child: Container(
        width: 140,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          border: Border.all(color: lines.ink, width: 1.5),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(p.name.toUpperCase(),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: LinesType.heading(lines.ink, size: 16)),
            if (type != null)
              Text(type,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: LinesType.body(lines.quiet, size: 12)),
            const Spacer(),
            added
                ? _addedBadge(lines)
                : Text('+ ADD', style: LinesType.button(lines.ink, size: 14)),
          ],
        ),
      ),
    );
  }

  // ── Nearby segment ───────────────────────────────────────────────────

  Widget _nearbySegment(ScrollController scrollController) {
    final lines = LinesPalette.of(context);
    final around = _nearbyAround();
    if (around == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.near_me_disabled_outlined,
                  size: 48, color: lines.quiet),
              const SizedBox(height: 12),
              Text(
                'Nothing to look around yet — long-press the map where you '
                'want to look, or find a first place by name.',
                style: LinesType.body(lines.quiet, size: 14),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () =>
                    setState(() => _segment = AddPlaceSegment.search),
                icon: const Icon(Icons.search),
                label: const Text('Search by name'),
              ),
            ],
          ),
        ),
      );
    }
    final center = around.center;
    return NearbyPlacesPickerSheet(
      key: ValueKey('nearby-${center.latitude}-${center.longitude}'),
      embedded: true,
      scrollController: scrollController,
      places: const [],
      loadOnOpen: true,
      radiusMeters: (widget.nearbyRadius ??
              ref.read<double>(nearbyRadiusProvider))
          .clamp(NearbyRadiusNotifier.minRadius, NearbyRadiusNotifier.maxRadius)
          .round(),
      aroundLabel: around.label,
      occupantsOnDay: _rowsOnDay().map(placeKeyOfSaved).toList(),
      // Apply in the picker: the new radius becomes the default next time.
      onRequery: (r) async {
        await ref.read(nearbyRadiusProvider.notifier).set(r.toDouble());
        return _places.nearby(center, radiusMeters: r);
      },
      onSearchText: (q, r) => _places.nearbyByText(q, center, radiusMeters: r),
      onConfirm: _addNearby,
      onCancel: () => Navigator.of(context).pop(),
    );
  }

  // ── Paste segment ────────────────────────────────────────────────────

  Widget _pasteSegment(LinesPalette lines) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Paste a Google Maps link and the place lands on $_where.',
            style: LinesType.body(lines.quiet, size: 14),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('add-place-link'),
            cursorOpacityAnimates: false,
            controller: _pasteController,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.go,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _addFromLink(),
            decoration: InputDecoration(
              hintText: 'https://maps.app.goo.gl/...',
              suffixIcon: IconButton(
                icon: const Icon(Icons.content_paste_rounded),
                tooltip: 'Paste',
                onPressed: _pasteFromClipboard,
              ),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _pasteController.text.trim().isEmpty || _busy != null
                ? null
                : _addFromLink,
            child: Text('ADD THIS PLACE',
                style:
                    LinesType.button(Theme.of(context).colorScheme.onPrimary)),
          ),
        ],
      ),
    );
  }

  Widget _busyOverlay(LinesPalette lines, String label) {
    return Positioned.fill(
      child: AbsorbPointer(
        child: ColoredBox(
          color: Colors.black.withValues(alpha: 0.2),
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
              decoration: BoxDecoration(
                color: lines.surface,
                border: Border.all(color: lines.ink, width: 1.5),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.4),
                  ),
                  const SizedBox(width: 14),
                  Text(label,
                      style: LinesType.body(lines.ink,
                          size: 15, weight: FontWeight.w600)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Move Fushimi Inari Taisha to": "To sort" and each day. The toast's
/// "Change".
class _MoveToSheet extends StatelessWidget {
  const _MoveToSheet({
    required this.title,
    required this.choices,
    required this.current,
  });

  final String title;
  final List<({AddPlaceTarget target, String label})> choices;
  final DateTime? current;

  @override
  Widget build(BuildContext context) {
    final lines = LinesPalette.of(context);
    return SafeArea(
      child: ConstrainedBox(
        constraints:
            BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Text(title.toUpperCase(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: LinesType.heading(lines.ink)),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final c in choices)
                    ListTile(
                      key: ValueKey(
                          'add-place-move-${c.target.day?.toIso8601String() ?? 'to-sort'}'),
                      title: Text(c.label),
                      trailing: (c.target.day == null
                              ? current == null
                              : current == dayKey(c.target.day!))
                          ? Icon(Icons.check, color: lines.ink)
                          : null,
                      onTap: () => Navigator.of(context).pop(c.target),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _humanize(String type) => type
    .split('_')
    .where((w) => w.isNotEmpty)
    .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
    .join(' ');

String _formatDistance(int meters) {
  if (meters < 1000) return '${meters}m away';
  return '${(meters / 1000).toStringAsFixed(1)}km away';
}

/// Place Details answered without an id (it happens for some CID rows):
/// keep the prediction's, so the duplicate rule and later lookups work.
/// [d] with its Google place id set (Place Details may answer without one).
PlaceDetails placeDetailsWithPlaceId(PlaceDetails d, String placeId) =>
    PlaceDetails(
      name: d.name,
      address: d.address,
      coordinates: d.coordinates,
      photoReference: d.photoReference,
      photoReferences: d.photoReferences,
      photoWidth: d.photoWidth,
      photoHeight: d.photoHeight,
      photoAttributions: d.photoAttributions,
      countryCode: d.countryCode,
      placeId: placeId,
      openingHours: d.openingHours,
      types: d.types,
      floor: d.floor,
    );

/// A nearby row enriched by Place Details where Details answered, the
/// nearby row's own facts where it did not.
PlaceDetails _mergeNearby(NearbyPlace p, PlaceDetails? d) => PlaceDetails(
      name: d != null && d.name.isNotEmpty ? d.name : p.name,
      address: d != null && d.address.isNotEmpty ? d.address : p.vicinity,
      coordinates: d?.coordinates ?? p.coordinates,
      photoReference: d?.photoReference ?? p.photoReference,
      photoReferences: d != null && d.photoReferences.isNotEmpty
          ? d.photoReferences
          : p.photoReferences,
      photoAttributions: d?.photoAttributions ?? p.photoAttributions,
      countryCode: d?.countryCode,
      placeId: d?.placeId ?? p.placeId,
      openingHours: d?.openingHours,
      types: d != null && d.types.isNotEmpty ? d.types : p.types,
      floor: d?.floor,
    );
