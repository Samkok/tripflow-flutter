import 'package:flutter/material.dart';
import 'package:voyza/core/haptics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/providers/map_ui_state_provider.dart';
import '../utils/trip_times.dart';
import '../models/stop_hold.dart';
import '../providers/day_plan_provider.dart';
import '../providers/trip_listener_provider.dart';
import '../providers/trip_provider.dart';
import '../providers/trip_simulation_provider.dart';
import '../utils/geo_utils.dart';
import '../services/leg_mode_prefs.dart';
import '../services/places_service.dart';
import '../core/lines.dart';
import '../models/location_model.dart';
import '../providers/all_days_route_provider.dart' show tripDayColorsProvider;
import '../utils/optimize_sheet_text.dart';
import '../utils/trip_dates.dart' show dayKey;
import 'lines_time_picker.dart';
import '../providers/trip_day_labeler_provider.dart';

/// The day planner: where today's route starts (and ends), then
/// Optimize. Hosted by the Plan sheet's "This day" segment. Lays out:
///   - A prominent "Start at" card sourced from [effectiveTripStartTimeProvider].
///   - "My Location" (when device location is known).
///   - "Active stops" — the day's stops eligible for optimization.
///   - "Skipped & done" — usable as a route anchor but excluded from the
///     optimizer. Lets users start the next leg from a place they already
///     visited (or one they decided to skip) without re-adding it to the
///     plan.
class DayPlanPanel extends ConsumerStatefulWidget {
  const DayPlanPanel({
    super.key,
    this.scrollController,
    required this.isReoptimizing,
    this.screen = 'map',
  });

  /// The host sheet's controller, if the sheet is draggable; the Optimize
  /// sheet sizes itself to the panel instead (board App-07).
  final ScrollController? scrollController;
  final bool isReoptimizing;

  /// Where Optimize was pressed, 'map' or 'trip': the card after it shows
  /// there.
  final String screen;

  @override
  ConsumerState<DayPlanPanel> createState() => _DayPlanPanelState();
}

class _DayPlanPanelState extends ConsumerState<DayPlanPanel> {
  String? _selectedStartId;
  bool _initialized = false;

  /// Set once the user taps a start tile themselves. The async in-country
  /// promotion of the device GPS (see build) must never override an
  /// explicit pick.
  bool _userPickedStart = false;
  void _pickStart(String? v) => setState(() {
        _selectedStartId = v;
        _userPickedStart = true;
        _startOpen = false;
      });

  /// Optional "end the day at" stop (null = let the optimizer decide).
  String? _selectedFinalId;

  /// "Return to accommodation" — per-trip pref, default ON. Decides whether
  /// the day's route ends at the hotel (and whether a start-at-hotel day
  /// gets a ride home).
  bool _returnToAcc = true;

  // ── Travel style (multi-modal anchor) ─────────────────────────────────
  // 'auto' sniffs the trip's scale (compact ⇒ walking city); 'walk'/'drive'
  // force the anchor mode. Persisted per trip; the optimizer reads it on
  // every run. Loaded lazily the first time the sheet has the trip id.
  String _travelProfile = 'auto';
  bool _profileLoaded = false;

  /// "Max walk between stops" (routed meters) — a GLOBAL preference (the
  /// traveller's tolerance, not the trip's), fed into the routing ladder.
  double _maxWalkMeters = LegModePrefs.defaultMaxWalkMeters.toDouble();

  /// Where the day starts and ends come filled in, one box each with a
  /// tap to change it (board App-07): the picked start is right most of
  /// the time.
  bool _startOpen = false;
  bool _endOpen = false;

  /// Start time, travel style and max walk sit behind "More options". All
  /// three are remembered: the style per trip and the walk on this phone,
  /// the start time in the day's plan.
  bool _moreOpen = false;

  @override
  void initState() {
    super.initState();
    // "Now" is read once and kept; planning starts from the real now.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ref.read(tripStartTimeOverrideProvider) == null) {
        ref.invalidate(effectiveTripStartTimeProvider);
      }
    });
  }

  Future<void> _loadTravelProfile(String tripId) async {
    if (_profileLoaded) return;
    _profileLoaded = true;
    final profile = await LegModePrefs.travelProfile(tripId);
    final maxWalk = await LegModePrefs.maxWalkMeters();
    final returnToAcc = await LegModePrefs.returnToAccommodation(tripId);
    if (mounted) {
      setState(() {
        _travelProfile = profile;
        _maxWalkMeters = maxWalk.toDouble();
        _returnToAcc = returnToAcc;
      });
    }
  }

  String get _maxWalkLabel => _maxWalkMeters < 1000
      ? '${_maxWalkMeters.round()} m'
      : '${(_maxWalkMeters / 1000).toStringAsFixed(1)} km';

  Future<void> _setTravelProfile(String tripId, String profile) async {
    final changed = profile != _travelProfile;
    setState(() => _travelProfile = profile);
    await LegModePrefs.setTravelProfile(tripId, profile);
    // A style switch is "re-plan the trip THIS way" — manual per-leg
    // overrides from the previous style would silently win over the new
    // ladder on every leg they touched, which read as the picker doing
    // nothing. Fresh style, fresh slate.
    if (changed) await LegModePrefs.clearAllLegModes(tripId);
  }

  Widget _buildTravelStyleRow(BuildContext context, String tripId) {
    final p = LinesPalette.of(context);
    const options = [
      ('auto', Icons.auto_awesome_rounded, 'Auto'),
      ('walk', Icons.directions_walk_rounded, 'Walking city'),
      ('transit', Icons.directions_transit_rounded, 'Public transport'),
      ('drive', Icons.directions_car_rounded, 'Road trip'),
    ];
    Widget chip(String value, IconData icon, String label) {
      final on = _travelProfile == value;
      final fg = on ? p.onAction : p.ink;
      final shape = RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(4),
        side: on ? BorderSide.none : BorderSide(color: p.rule, width: 1.5),
      );
      return Material(
        key: Key('travel-style-$value'),
        color: on ? p.action : p.surface,
        shape: shape,
        child: InkWell(
          customBorder: shape,
          onTap: () => _setTravelProfile(tripId, value),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 16, color: fg),
                const SizedBox(width: 6),
                Text(label.toUpperCase(),
                    style: LinesType.button(fg, size: 14)),
              ],
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionLabel(context, 'Travel style'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (value, icon, label) in options)
              chip(value, icon, label),
          ],
        ),
        const SizedBox(height: 16),
        // ── Travel preferences ────────────────────────────────────────
        _sectionLabel(context, 'Max walk between stops'),
        Row(
          children: [
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: p.action,
                  inactiveTrackColor: p.rule,
                  thumbColor: p.action,
                  overlayColor: p.action.withValues(alpha: 0.08),
                  valueIndicatorColor: p.action,
                  activeTickMarkColor: p.onAction.withValues(alpha: 0.5),
                  inactiveTickMarkColor: p.quiet.withValues(alpha: 0.4),
                ),
                child: Slider(
                  value: _maxWalkMeters.clamp(
                      LegModePrefs.minMaxWalkMeters.toDouble(),
                      LegModePrefs.maxMaxWalkMeters.toDouble()),
                  min: LegModePrefs.minMaxWalkMeters.toDouble(),
                  max: LegModePrefs.maxMaxWalkMeters.toDouble(),
                  divisions: (LegModePrefs.maxMaxWalkMeters -
                          LegModePrefs.minMaxWalkMeters) ~/
                      100,
                  label: _maxWalkLabel,
                  onChanged: (v) => setState(() => _maxWalkMeters = v),
                  onChangeEnd: (v) => LegModePrefs.setMaxWalkMeters(v.round()),
                ),
              ),
            ),
            SizedBox(
              width: 64,
              child: Text(
                _maxWalkLabel,
                textAlign: TextAlign.end,
                style: LinesType.button(p.ink, size: 16),
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(left: 2),
          child: Text(
            'Longer hops get a ride instead. Ignored when your travel '
            'style is Walking city.',
            style: LinesType.body(p.quiet, size: 13),
          ),
        ),
      ],
    );
  }

  // Country-mismatch gate for the "My current location" anchor.
  //
  // Trip has a tagged country and the device is sitting in a different one
  // (e.g. user planning a Tokyo trip from home in NYC). Anchoring the
  // optimizer to the device GPS would silently route a leg across the
  // ocean. We disable the option in that case and tell the user to pick a
  // stop inside the trip's country.
  //
  // Resolution is a single reverse-geocode kicked off the first time the
  // sheet builds with the data it needs; cached in [_currentCountryCode]
  // afterward.
  bool _countryCheckStarted = false;
  bool _countryCheckInFlight = false;
  String? _currentCountryCode; // ISO-2 of the device GPS, once resolved.

  Future<void> _resolveCurrentCountry(LatLng coords) async {
    if (_countryCheckStarted) return;
    _countryCheckStarted = true;
    setState(() => _countryCheckInFlight = true);
    try {
      final details = await PlacesService.getPlaceFromCoordinates(coords);
      if (!mounted) return;
      setState(() {
        _currentCountryCode = details?.countryCode?.toUpperCase();
        _countryCheckInFlight = false;
      });
    } catch (_) {
      if (!mounted) return;
      // On failure, leave _currentCountryCode null so we don't block the
      // option — the strict country guard at add time still has the user's
      // back if the chosen anchor is actually wrong.
      setState(() => _countryCheckInFlight = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tripState = ref.watch(tripProvider);
    final selectedDate = ref.watch(selectedDateProvider);
    final activeTrip = ref.watch(realtimeActiveTripProvider).valueOrNull;
    final tripCountry = activeTrip?.countryCode?.toUpperCase();

    // Day's stops — including skipped/done, since those can serve as
    // anchors even though they won't be visited by the optimizer.
    final dayStops = tripState.pinnedLocations
        .where((loc) => loc.isActiveOnDate(selectedDate))
        .toList();
    // The day's accommodation gets its own section (and is the default
    // anchor — days naturally start from where you slept).
    final dayAccommodations = dayStops.where((l) => l.isAccommodation).toList();
    final activeStops = dayStops
        .where((l) => !l.isSkipped && !l.isDone && !l.isAccommodation)
        .toList();
    final inactiveStops = dayStops
        .where((l) => (l.isSkipped || l.isDone) && !l.isAccommodation)
        .toList();
    final hasCurrentLocation = tripState.currentLocation != null;
    // The stop to start from when the day has no stay and the phone's
    // location is no use: one held first (flow plan, step 4), else the
    // first stop that is not held last or at a set time (a 7 PM dinner is
    // no start), else the first stop.
    final dayHolds = holdsOf(ref.watch(selectedDayPlanProvider));
    final firstStop = activeStops
            .where((l) => dayHolds[l.id]?.kind == HoldKind.first)
            .firstOrNull ??
        activeStops.where((l) => dayHolds[l.id] == null).firstOrNull ??
        activeStops.firstOrNull;

    // Kick off a one-shot reverse geocode the moment we know the trip has
    // a tagged country and the device has a fix. Cheap to call repeatedly
    // — _resolveCurrentCountry guards itself via [_countryCheckStarted].
    if (tripCountry != null && tripState.currentLocation != null) {
      _resolveCurrentCountry(tripState.currentLocation!);
    }

    // True only once we've confirmed the device is in a DIFFERENT country
    // than the trip. Null country code (lookup pending or failed) is not
    // a mismatch — we don't want a flaky geocode to lock out the option.
    final bool currentLocationMismatch;
    if (tripCountry != null) {
      currentLocationMismatch =
          _currentCountryCode != null && _currentCountryCode != tripCountry;
    } else {
      // No trip country (anonymous session / country-less trip): fall back to
      // proximity — if the device is far from every stop, anchoring the route
      // to its GPS would route a leg across the world (e.g. optimizing the
      // Lisbon sample from a phone in Cambodia).
      currentLocationMismatch = hasCurrentLocation &&
          dayStops.isNotEmpty &&
          minMetersToAny(tripState.currentLocation!,
                  dayStops.map((s) => s.coordinates)) >
              kForeignFallbackMeters;
    }
    final currentLocationDisabled =
        hasCurrentLocation && currentLocationMismatch;

    // Is the device CONFIRMED to be in the trip's country (or, for a
    // country-less trip, near the day's stops)? Only a positive answer
    // promotes the GPS to the default start — "unknown" (lookup pending or
    // failed) keeps the accommodation-first order below.
    final bool inTripRegion;
    if (tripCountry != null) {
      inTripRegion =
          _currentCountryCode != null && _currentCountryCode == tripCountry;
    } else {
      inTripRegion =
          hasCurrentLocation && dayStops.isNotEmpty && !currentLocationMismatch;
    }
    final preferCurrent =
        hasCurrentLocation && !currentLocationDisabled && inTripRegion;

    // Default selection. Priority: the device GPS when we KNOW the user is
    // in the trip's country (they're on the ground — the day starts from
    // where they stand); else the day's accommodation (routes naturally
    // start from where you slept); else the GPS unless it's known to be in
    // the wrong country; then stops. The country lookup is async, so the
    // GPS promotion is re-applied on later builds until the user picks a
    // tile themselves ([_userPickedStart]).
    String? fallbackStart() => dayAccommodations.isNotEmpty
        ? dayAccommodations.first.id
        : (hasCurrentLocation && !currentLocationDisabled)
            ? 'current_location'
            : (firstStop != null
                ? firstStop.id
                : (inactiveStops.isNotEmpty ? inactiveStops.first.id : null));
    if (!_initialized) {
      _initialized = true;
      _selectedStartId = preferCurrent ? 'current_location' : fallbackStart();
    } else if (!_userPickedStart &&
        preferCurrent &&
        _selectedStartId != 'current_location') {
      // The country lookup landed AFTER the first build and confirmed the
      // user is in the trip's country — promote the GPS now.
      _selectedStartId = 'current_location';
    } else if (currentLocationDisabled &&
        _selectedStartId == 'current_location') {
      // The country lookup landed AFTER the first build and invalidated
      // the device-GPS preselection — swap to the accommodation / first
      // usable stop so the Optimize button doesn't fire with a
      // now-disabled anchor.
      _selectedStartId = dayAccommodations.isNotEmpty
          ? dayAccommodations.first.id
          : firstStop != null
              ? firstStop.id
              : (inactiveStops.isNotEmpty ? inactiveStops.first.id : null);
    }

    final scrollController = widget.scrollController;
    final p = LinesPalette.of(context);
    String clock(int m) => formatMinuteOfDay(context, m);
    final leave = ref.watch(effectiveTripStartTimeProvider);
    final leaveAt = clock(leave.hour * 60 + leave.minute);

    // ── The START box ──────────────────────────────────────────────────
    var startName = 'Pick a stop';
    LocationModel? startPlace;
    if (_selectedStartId == 'current_location') {
      startName = 'My current location';
    } else {
      for (final l in dayStops) {
        if (l.id == _selectedStartId) {
          startName = l.name;
          startPlace = l;
          break;
        }
      }
    }
    final startLine = _selectedStartId == null
        ? 'Where does the day begin?'
        : optimizeStartLine(
            isStay: startPlace?.isAccommodation ?? false,
            isCurrentLocation: _selectedStartId == 'current_location',
            isDone: startPlace?.isDone ?? false,
            isSkipped: startPlace?.isSkipped ?? false,
            leaveAt: leaveAt,
          );

    // ── The END box ────────────────────────────────────────────────────
    // Candidates: today's active stops minus the chosen start, minus the
    // accommodation while the round trip is on (it's already the end then).
    final hasAcc = dayAccommodations.isNotEmpty;
    final roundTrip = hasAcc && _returnToAcc;
    final endCandidates = activeStops
        .where((l) =>
            l.id != _selectedStartId && !(roundTrip && l.isAccommodation))
        .toList();
    if (_selectedFinalId != null &&
        !endCandidates.any((l) => l.id == _selectedFinalId)) {
      _selectedFinalId = null; // start took it / hidden
    }
    final chosenEnd = _selectedFinalId == null
        ? null
        : endCandidates.firstWhere((l) => l.id == _selectedFinalId);
    final accName = hasAcc ? dayAccommodations.first.name : '';
    final endText = optimizeEndText(
      roundTrip: roundTrip,
      startIsStay: startPlace?.isAccommodation ?? false,
      stayName: hasAcc ? accName : null,
      lastStopName: chosenEnd?.name,
    );
    final canPickEnd = hasAcc || endCandidates.isNotEmpty;

    final holdNote = optimizeHoldNote([
      for (final l in activeStops)
        if (dayHolds[l.id] case final h?) (l.name, h),
    ], clock);
    final dayColor =
        ref.watch(tripDayColorsProvider)[dayKey(selectedDate)] ?? p.day(0);
    final onDay = p.onDay(dayColor);

    // Nothing auto-picked: the start choices have to show.
    final showStart = _startOpen || _selectedStartId == null;
    // As tall as what it holds, up to what the sheet allows; the list
    // scrolls past that.
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: ListView(
            controller: scrollController,
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            children: [
              Text(
                'Where does the day start and end? Everything else stays '
                'as you set it.',
                style: LinesType.body(p.quiet, size: 15),
              ),
              const SizedBox(height: 14),
              _choiceBox(
                p,
                key: const Key('day-plan-start'),
                label: 'START',
                title: startName,
                line: startLine,
                open: showStart,
                onTap: () => setState(() => _startOpen = !showStart),
              ),
              if (showStart) ...[
                const SizedBox(height: 12),
                if (dayAccommodations.isNotEmpty) ...[
                  _sectionLabel(context, 'Accommodation'),
                  ...dayAccommodations.map((loc) => _StartPointTile(
                        leading: Icon(Icons.hotel_outlined, color: p.ink),
                        title: loc.name,
                        subtitle: 'Your stay — start the day from here',
                        value: loc.id,
                        groupValue: _selectedStartId,
                        onChanged: _pickStart,
                      )),
                  const SizedBox(height: 12),
                ],
                if (hasCurrentLocation) ...[
                  _sectionLabel(context, 'My location'),
                  _StartPointTile(
                    leading: Icon(Icons.my_location,
                        color: currentLocationDisabled ? p.quiet : p.ink),
                    title: 'My current location',
                    subtitle: currentLocationDisabled
                        ? (tripCountry != null
                            ? 'You\'re outside this trip\'s country — pick a stop within ${activeTrip?.countryCode ?? 'the trip\'s region'} to start from instead.'
                            : 'You\'re far from these stops — pick a stop to start from instead.')
                        : (_countryCheckInFlight && tripCountry != null
                            ? 'Checking whether you\'re in the trip\'s country…'
                            : (inTripRegion && tripCountry != null
                                ? 'You\'re in this trip\'s country — start from where you stand'
                                : 'Use device GPS as the start anchor')),
                    value: 'current_location',
                    groupValue: _selectedStartId,
                    onChanged: _pickStart,
                    disabled: currentLocationDisabled,
                  ),
                  const SizedBox(height: 12),
                ],
                _sectionLabel(
                  context,
                  'Active stops',
                  trailing:
                      activeStops.isEmpty ? null : '${activeStops.length}',
                ),
                if (activeStops.isEmpty)
                  _emptyHint(
                      context, 'No active stops on this day to start from.')
                else
                  ...activeStops.map((loc) => _StartPointTile(
                        leading: Icon(Icons.place_outlined, color: p.ink),
                        title: loc.name,
                        subtitle: loc.address.isNotEmpty ? loc.address : null,
                        value: loc.id,
                        groupValue: _selectedStartId,
                        onChanged: _pickStart,
                      )),
                if (inactiveStops.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _sectionLabel(
                    context,
                    'Skipped & done',
                    trailing: '${inactiveStops.length}',
                  ),
                  Padding(
                    padding:
                        const EdgeInsets.only(bottom: 8, left: 2, right: 2),
                    child: Text(
                      'Selectable as anchor only — these aren\'t '
                      'included in the optimized route.',
                      style: LinesType.body(p.quiet, size: 13),
                    ),
                  ),
                  ...inactiveStops.map((loc) => _StartPointTile(
                        leading: Icon(
                          loc.isDone
                              ? Icons.check_circle_outline
                              : Icons.remove_circle_outline,
                          color: p.quiet,
                        ),
                        title: loc.name,
                        subtitle: loc.address.isNotEmpty ? loc.address : null,
                        value: loc.id,
                        groupValue: _selectedStartId,
                        onChanged: _pickStart,
                        statusChip:
                            _StatusChip(label: loc.isDone ? 'Done' : 'Skipped'),
                        mutedTitle: true,
                      )),
                ],
              ],
              const SizedBox(height: 12),
              _choiceBox(
                p,
                key: const Key('day-plan-end'),
                label: 'END',
                title: endText.title,
                line: endText.line,
                open: _endOpen && canPickEnd,
                onTap: canPickEnd
                    ? () => setState(() => _endOpen = !_endOpen)
                    : null,
              ),
              if (_endOpen && canPickEnd) ...[
                const SizedBox(height: 12),
                if (hasAcc) ...[
                  // Round trip: does the day END back at the hotel? Fed
                  // into the optimizer as its fixed destination / loop-home
                  // leg. Persisted per trip.
                  _returnToStaySwitch(p, dayAccommodations),
                  const SizedBox(height: 12),
                ],
                if (endCandidates.isNotEmpty) ...[
                  _sectionLabel(context, 'End the day at'),
                  _StartPointTile(
                    leading: Icon(Icons.auto_awesome_rounded, color: p.ink),
                    title: 'Let VoyZa decide',
                    subtitle: roundTrip
                        ? 'The day ends back at $accName.'
                        : 'The day ends at the stop farthest from your '
                            'start.',
                    value: '',
                    groupValue: _selectedFinalId ?? '',
                    onChanged: (_) => setState(() {
                      _selectedFinalId = null;
                      _endOpen = false;
                    }),
                  ),
                  ...endCandidates.map((loc) => _StartPointTile(
                        leading: Icon(Icons.flag_outlined, color: p.ink),
                        title: loc.name,
                        subtitle: loc.address.isNotEmpty ? loc.address : null,
                        value: loc.id,
                        groupValue: _selectedFinalId ?? '',
                        onChanged: (v) => setState(() {
                          _selectedFinalId = v;
                          _endOpen = false;
                        }),
                      )),
                ],
              ],
              const SizedBox(height: 16),
              Divider(height: 1, thickness: 1.5, color: p.rule),
              _buildMoreOptions(context),
              Divider(height: 1, thickness: 1.5, color: p.rule),
              if (holdNote != null)
                Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: Row(
                    key: const Key('day-plan-hold-note'),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Icon(Icons.lock_outline_rounded,
                            size: 16, color: p.ink),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(holdNote, style: LinesType.body(p.ink)),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: SizedBox(
              width: double.infinity,
              height: 54,
              child: FilledButton.icon(
                key: const Key('day-plan-optimize'),
                onPressed: _selectedStartId == null
                    ? null
                    : () {
                        final id = _selectedStartId!;
                        AppHaptics.medium();
                        Navigator.of(context).pop();
                        // Fresh user-initiated optimize: clear any "Go
                        // anyway" acknowledgements from a previous
                        // planning attempt so warnings re-surface from
                        // scratch.
                        ref
                            .read(acknowledgedTimingWarningsProvider.notifier)
                            .state = const {};
                        ref.read(tripProvider.notifier).generateOptimizedRoute(
                            startLocationId: id,
                            finalLocationId: _selectedFinalId,
                            selectedDate: selectedDate,
                            screen: widget.screen);
                      },
                icon: const Icon(Icons.route_rounded, size: 20),
                label: Text(
                  widget.isReoptimizing ? 'RE-OPTIMIZE' : 'OPTIMIZE',
                  style: LinesType.button(onDay, size: 18),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: dayColor,
                  foregroundColor: onDay,
                  disabledBackgroundColor: dayColor.withValues(alpha: 0.45),
                  disabledForegroundColor: onDay,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(4)),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// A START or END box (board App-07): what it is, its name, one line,
  /// and a chevron when there is something to pick.
  Widget _choiceBox(
    LinesPalette p, {
    required Key key,
    required String label,
    required String title,
    required String line,
    required bool open,
    VoidCallback? onTap,
  }) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(4),
      side: BorderSide(color: p.ink, width: 2),
    );
    return Material(
      key: key,
      color: p.surface,
      shape: shape,
      child: InkWell(
        customBorder: shape,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: LinesType.eyebrow(p.quiet, size: 11)),
                    const SizedBox(height: 3),
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: LinesType.body(p.ink,
                          size: 17, weight: FontWeight.w700),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      line,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: LinesType.body(p.quiet, size: 13),
                    ),
                  ],
                ),
              ),
              if (onTap != null)
                Icon(
                  open ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                  color: p.ink,
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// "Return to accommodation": the day as a loop back to the stay, or
  /// open-ended. Persisted per trip.
  Widget _returnToStaySwitch(
      LinesPalette p, List<LocationModel> dayAccommodations) {
    final tripId =
        ref.read(realtimeActiveTripProvider).valueOrNull?.id ?? 'no_trip';
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: p.rule, width: 1.5),
      ),
      child: Column(
        children: [
          SwitchListTile.adaptive(
            value: _returnToAcc,
            onChanged: (v) {
              setState(() {
                _returnToAcc = v;
                // With the round trip on, the hotel is the end by
                // definition — a final pick of the hotel itself is
                // redundant.
                if (v &&
                    dayAccommodations.any((a) => a.id == _selectedFinalId)) {
                  _selectedFinalId = null;
                }
              });
              LegModePrefs.setReturnToAccommodation(tripId, v);
            },
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            title: Text('Return to accommodation',
                style:
                    LinesType.body(p.ink, size: 15, weight: FontWeight.w600)),
            activeTrackColor: p.action,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: Text(
              _returnToAcc
                  ? 'The route ends back at your stay: the day is planned '
                      'as a loop. Pick an end point below and it becomes '
                      'the last stop before heading home.'
                  : 'Open-ended day: the route finishes at its last stop, '
                      'with no ride back to your stay.',
              style: LinesType.body(p.quiet, size: 13),
            ),
          ),
        ],
      ),
    );
  }

  /// "More options": one line saying what the three are set to, a tap to
  /// open them.
  Widget _buildMoreOptions(BuildContext context) {
    final p = LinesPalette.of(context);
    final tripId =
        ref.watch(realtimeActiveTripProvider).valueOrNull?.id ?? 'no_trip';
    _loadTravelProfile(tripId);
    final picked = _pickedStartMinute();
    final start = ref.watch(effectiveTripStartTimeProvider);
    // Today without a pick leaves now; another day leaves when it starts.
    final today =
        DateUtils.isSameDay(ref.watch(selectedDateProvider), DateTime.now());
    const styles = {
      'auto': 'Auto',
      'walk': 'Walking city',
      'transit': 'Public transport',
      'drive': 'Road trip',
    };
    final summary = [
      picked != null
          ? 'Start ${formatMinuteOfDay(context, picked)}'
          : today
              ? 'Starts now'
              : 'Start ${formatMinuteOfDay(context, start.hour * 60 + start.minute)}',
      styles[_travelProfile] ?? 'Auto',
      if (_travelProfile != 'walk') 'walks up to $_maxWalkLabel',
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          key: const Key('optimize-more-options'),
          onTap: () => setState(() => _moreOpen = !_moreOpen),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('MORE OPTIONS',
                          style: LinesType.button(p.ink, size: 17)),
                      if (!_moreOpen) ...[
                        const SizedBox(height: 2),
                        Text(summary, style: LinesType.body(p.quiet, size: 13)),
                      ],
                    ],
                  ),
                ),
                Icon(
                  _moreOpen
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  color: p.ink,
                ),
              ],
            ),
          ),
        ),
        if (_moreOpen) ...[
          _buildStartAtCard(context),
          const SizedBox(height: 16),
          // Travel style: which mode anchors the whole route. Loose
          // locations (no active trip) optimize with the SAME machinery
          // under the 'no_trip' sentinel — the exact key the optimizer
          // reads (`tripId ?? 'no_trip'` in trip_provider) — so the picker
          // shows either way.
          _buildTravelStyleRow(context, tripId),
          const SizedBox(height: 14),
        ],
      ],
    );
  }

  /// The day's start as picked (this session's pick, else the one saved in
  /// the day's plan); null when it starts now.
  int? _pickedStartMinute() {
    final session = ref.watch(tripStartTimeOverrideProvider);
    if (session != null) return session.hour * 60 + session.minute;
    return ref.watch(selectedDayPlanProvider)?.startMinute;
  }

  Widget _buildStartAtCard(BuildContext context) {
    final p = LinesPalette.of(context);
    final start = ref.watch(effectiveTripStartTimeProvider);
    // Only a pick needs a way back: without one the day starts now.
    final hasOverride = _pickedStartMinute() != null;
    final timeLabel =
        formatMinuteOfDay(context, start.hour * 60 + start.minute);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(4),
      side: BorderSide(color: p.rule, width: 1.5),
    );

    return Material(
      color: p.surface,
      shape: shape,
      child: InkWell(
        customBorder: shape,
        onTap: () async {
          final picked = await showLinesTimePicker(
            context,
            initial: TimeOfDay(hour: start.hour, minute: start.minute),
            eyebrow: ref.read(activeTripDayLabelerProvider)(
                ref.read(selectedDateProvider),
                pattern: 'EEEE d MMM'),
            title: 'Start at',
          );
          if (picked == null) return;
          // Saved in the day's plan for editors: remembered and shared.
          await ref
              .read(tripProvider.notifier)
              .setDayStart(picked.hour * 60 + picked.minute);
          if (mounted) setState(() {});
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Row(
            children: [
              Icon(Icons.schedule_rounded, color: p.ink, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('START AT',
                        style: LinesType.eyebrow(p.quiet, size: 11)),
                    const SizedBox(height: 2),
                    Text(timeLabel, style: LinesType.title(p.ink, size: 28)),
                  ],
                ),
              ),
              if (hasOverride) ...[
                TextButton(
                  onPressed: () async {
                    await ref.read(tripProvider.notifier).setDayStart(null);
                    if (mounted) setState(() {});
                  },
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    foregroundColor: p.ink,
                  ),
                  child: Text('RESET TO NOW',
                      style: LinesType.button(p.ink, size: 14)),
                ),
                const SizedBox(width: 4),
              ],
              Icon(Icons.edit_outlined, size: 18, color: p.ink),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionLabel(BuildContext context, String text, {String? trailing}) {
    final p = LinesPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 4, 2, 8),
      child: Row(
        children: [
          Text(text.toUpperCase(), style: LinesType.eyebrow(p.quiet)),
          if (trailing != null)
            Text(' · $trailing', style: LinesType.eyebrow(p.quiet)),
        ],
      ),
    );
  }

  Widget _emptyHint(BuildContext context, String text) {
    final p = LinesPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: p.pale,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(text, style: LinesType.body(p.quiet, size: 13)),
    );
  }
}

/// One choice under the START or END box: a square-cornered row, ink
/// border and a tick when picked (as the travel sheet's cards).
class _StartPointTile extends StatelessWidget {
  final Widget leading;
  final String title;
  final String? subtitle;
  final String value;
  final String? groupValue;
  final ValueChanged<String?> onChanged;
  final Widget? statusChip;
  final bool mutedTitle;
  final bool disabled;

  const _StartPointTile({
    required this.leading,
    required this.title,
    this.subtitle,
    required this.value,
    required this.groupValue,
    required this.onChanged,
    this.statusChip,
    this.mutedTitle = false,
    this.disabled = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final isSelected = !disabled && value == groupValue;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(4),
      side: BorderSide(
        color: isSelected ? p.actionLine : p.rule,
        width: isSelected ? 2 : 1.5,
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Opacity(
        opacity: disabled ? 0.55 : 1.0,
        child: Material(
          color: p.surface,
          shape: shape,
          child: InkWell(
            customBorder: shape,
            onTap: disabled ? null : () => onChanged(value),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Row(
                children: [
                  leading,
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: LinesType.body(
                                  mutedTitle ? p.quiet : p.ink,
                                  size: 15,
                                  weight: FontWeight.w600,
                                ).copyWith(
                                  decoration: mutedTitle
                                      ? TextDecoration.lineThrough
                                      : null,
                                ),
                              ),
                            ),
                            if (statusChip != null) ...[
                              const SizedBox(width: 8),
                              statusChip!,
                            ],
                          ],
                        ),
                        if (subtitle != null && subtitle!.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            subtitle!,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: LinesType.body(p.quiet, size: 13),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (disabled)
                    Icon(Icons.block, size: 22, color: p.quiet)
                  else if (isSelected)
                    Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                          color: p.action, shape: BoxShape.circle),
                      child: Icon(Icons.check_rounded,
                          size: 16, color: p.onAction),
                    )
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
      ),
    );
  }
}

/// "DONE" / "SKIPPED" next to a start-point title.
class _StatusChip extends StatelessWidget {
  final String label;

  const _StatusChip({required this.label});

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: p.quiet, width: 1.2),
      ),
      child: Text(label.toUpperCase(),
          style: LinesType.eyebrow(p.quiet, size: 10)),
    );
  }
}

/// Dashed rounded-rect outline for the add-day square — Flutter has no
/// built-in dashed BorderSide.
