import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voyza/models/trip.dart';
import 'package:voyza/models/saved_location.dart';
import 'package:voyza/models/location_model.dart' show ToLocationModel;
import 'package:voyza/providers/user_trip_provider.dart';
import 'package:voyza/services/trip_reminders.dart';
import 'package:voyza/widgets/reminders_sheet.dart';
import 'package:voyza/providers/auth_provider.dart';
import 'package:voyza/providers/location_provider.dart';
import 'package:voyza/providers/trip_collaborator_provider.dart';
import 'package:voyza/providers/local_active_trip_provider.dart';
import 'package:voyza/providers/onboarding_provider.dart';
import 'package:voyza/utils/open_trip_on_map.dart';
import 'package:voyza/screens/trip_details_screen.dart';
import 'package:voyza/services/analytics_service.dart';
import 'package:voyza/services/subscription_limit_service.dart';
import 'package:voyza/providers/day_plan_provider.dart';
import 'package:voyza/services/trip_dates_service.dart';
import 'package:voyza/utils/countries.dart';
import 'package:voyza/utils/trip_date_validator.dart';
import 'package:voyza/widgets/app_toast.dart';
import 'package:voyza/widgets/country_flag_icon.dart';
import 'package:voyza/utils/same_day_place_guard.dart';
import 'package:voyza/utils/trip_dates.dart';
import 'package:voyza/widgets/country_picker_sheet.dart';
import 'package:voyza/providers/onboarding_checklist_provider.dart';
import 'package:voyza/widgets/getting_started_card.dart';
import 'package:voyza/widgets/app_update_badge.dart';
import 'package:voyza/widgets/promo_days_card.dart';
import 'package:voyza/widgets/save_trips_account_card.dart';
import 'package:voyza/screens/create_trip_screen.dart';
import 'package:voyza/screens/copy_trip_wizard.dart';
import 'package:voyza/widgets/trip_progress_block.dart';
import 'package:voyza/screens/trip_recap_screen.dart';
import 'package:voyza/services/celebrations_prefs.dart';
import 'package:voyza/widgets/plan_sheet.dart';
import 'package:voyza/utils/external_app_links.dart';
import 'package:voyza/providers/maps_app_provider.dart';
import 'package:voyza/screens/plan_together_screen.dart';
import 'package:voyza/widgets/trip_skeleton.dart';
import 'package:voyza/utils/search_text.dart';
import 'package:voyza/core/haptics.dart';
import 'package:voyza/core/lines.dart';
import 'package:voyza/utils/trips_overview.dart';
import 'package:voyza/widgets/lines_action_sheet.dart';
import 'package:voyza/widgets/trips_overview.dart';

/// Home-list filter. "Gone" = the trip's last day is already past;
/// "No Date" = trips planned without dates yet (numbered days).
enum _TripFilter {
  all('ALL'),
  ongoing('ON NOW'),
  gone('PAST'),
  noDate('NO DATES');

  const _TripFilter(this.label);
  final String label;
}

class TripScreen extends ConsumerStatefulWidget {
  const TripScreen({super.key});

  @override
  ConsumerState<TripScreen> createState() => _TripScreenState();
}

class _TripScreenState extends ConsumerState<TripScreen> {
  // Drives the scroll-to-top after activating a trip, so the Active Trip
  // section (pinned at the top) is immediately in view.
  final ScrollController _tripsScrollController = ScrollController();

  // Home trip search + start-date sort (toggle asc/desc; dateless trips
  // sink to the end either way).
  final _tripSearchController = TextEditingController();
  String _tripQuery = '';

  /// Home-list filter chips under the search field. Single-select, [all]
  /// by default. "Gone" = the trip's last day is already past.
  _TripFilter _tripFilter = _TripFilter.all;
  bool _tripSortAsc = false;

  /// The search panel (search field, filters, date order) is open.
  bool _searchOpen = false;

  // Multi-select state
  bool _selectionMode = false;
  final Set<String> _selectedTripIds = {};

  @override
  void dispose() {
    _tripsScrollController.dispose();
    _tripSearchController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    // Post-trip recap: check once per launch, after the first frame + a
    // settle delay so it never races the startup prompts.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future.delayed(const Duration(seconds: 3), _maybeShowTripRecap);
      // Checklist reconciliation for data that resolved BEFORE this
      // screen's listeners registered (providers only notify on change —
      // an already-completed load would otherwise never re-emit).
      if (mounted) _deriveChecklist();
    });
  }

  /// Reconciles the checklist against whatever trips + locations are
  /// already known: create/activate from the trips list, add-3-places from
  /// the per-trip location counts (same source the cards' "N places" meta
  /// uses). Idempotent and cheap; called on every emission of either
  /// provider and once post-frame at startup. All marks are SILENT — the
  /// seal celebration stays reserved for steps completed live.
  void _deriveChecklist() {
    final trips = ref.read(userTripsProvider).valueOrNull;
    if (trips == null || trips.isEmpty) return;
    final notifier = ref.read(checklistProvider.notifier);
    notifier.deriveFromTrips(trips);
    final stats = ref.read(tripCardStatsProvider);
    var maxPerTrip = 0;
    for (final trip in trips) {
      final n = stats[trip.id]?.count ?? 0;
      if (n > maxPerTrip) maxPerTrip = n;
    }
    if (maxPerTrip > 0) {
      notifier.reportTripLocationCount(maxPerTrip, silent: true);
    }
  }

  /// Opens the recap page once for a trip that ended 1–3 days ago (mirrors
  /// the trip-date-nudges post_trip window — the T+1 push brings the user
  /// back; this is what they land on). One trip per launch; each trip only
  /// ever recaps by itself once (SharedPreferences flag).
  Future<void> _maybeShowTripRecap() async {
    try {
      if (!mounted) return;
      // Guests too (flow plan step 8: the recap for everyone).
      final trips = await ref.read(userTripsProvider.future);
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);

      for (final trip in trips) {
        final end = trip.endDate;
        if (end == null || trip.datesTbd) continue;
        final endDay = DateTime(end.year, end.month, end.day);
        final daysSinceEnd = today.difference(endDay).inDays;
        if (daysSinceEnd < 1 || daysSinceEnd > 3) continue;

        final prefs = await SharedPreferences.getInstance();
        final shownKey = 'trip_recap_shown_${trip.id}';
        if (prefs.getBool(shownKey) ?? false) continue;

        // The trip's places (all saved, incl. done/skipped — it's a recap).
        final locationsAsync = ref.read(savedLocationsProvider);
        final places = locationsAsync.maybeWhen(
          data: (all) => all.where((l) => l.tripId == trip.id).length,
          orElse: () => 0,
        );
        if (places == 0) continue; // nothing to recap

        await prefs.setBool(shownKey, true);
        // Celebrations off: no recap comes up by itself; the trip card's
        // Recap button still opens it.
        if (!await CelebrationsPrefs.isOn()) return;
        if (!mounted) return;
        await openTripRecap(context, trip, source: 'auto');
        return; // at most one recap per launch
      }
    } catch (e) {
      debugPrint('TripScreen._maybeShowTripRecap: $e');
    }
  }

  bool _matchesTripQuery(String name) => matchesSearchQuery(name, _tripQuery);

  int _compareTripStart(DateTime? sa, DateTime? sb) {
    if (sa == null && sb == null) return 0;
    if (sa == null) return 1; // dateless last in both directions
    if (sb == null) return -1;
    return _tripSortAsc ? sa.compareTo(sb) : sb.compareTo(sa);
  }

  // ── Date classification (cheap: a handful of day compares per build) ──
  static DateTime _todayKey() {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  static DateTime? _dayOf(DateTime? d) =>
      d == null ? null : DateTime(d.year, d.month, d.day);

  /// The trip's last day is behind us (end date, else start date).
  static bool _isGone(DateTime? start, DateTime? end, DateTime today) {
    final last = _dayOf(end) ?? _dayOf(start);
    return last != null && today.isAfter(last);
  }

  /// Checklist tap → go to the step. This screen does createTrip and
  /// activateTrip itself; trip details opens Add place for addLocations,
  /// the map opens Plan for optimizeRoute. Each step hands on to the next:
  /// a trip created from the card opens with Add place up, two places in
  /// offers the map, the map offers Optimize.
  void _onChecklistStep(ChecklistStep step) {
    AnalyticsService.instance.checklistStepTapped(step.name);
    final guide = ref.read(checklistGuideRequestProvider.notifier);
    switch (step) {
      case ChecklistStep.createTrip:
        _openCreateTrip(TripEntrySource.checklist);
      case ChecklistStep.addLocations:
        final trip = _checklistTrip();
        if (trip == null) return;
        guide.state = ChecklistGuide.addLocations;
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => TripDetailsScreen(trip: trip)),
        );
      case ChecklistStep.activateTrip:
        // The trip being planned (the one the places went into).
        final trip = _checklistTrip();
        if (trip == null) return;
        unawaited(_openTripOnMap(trip).then((_) {
          final c = ref.read(checklistProvider);
          if (c.isDone(ChecklistStep.addLocations) &&
              !c.isDone(ChecklistStep.optimizeRoute)) {
            guide.state = ChecklistGuide.suggestOptimize;
          }
        }));
      case ChecklistStep.optimizeRoute:
        guide.state = ChecklistGuide.optimizeRoute;
        ref.read(mainTabRequestProvider.notifier).state = 1; // Map tab
    }
  }

  /// The trip the checklist works on (see [checklistTripFor]).
  Trip? _checklistTrip() {
    final trips = ref.read(userTripsProvider).valueOrNull ?? const <Trip>[];
    final counts = <String, int>{};
    for (final l in ref.read(savedLocationsProvider).valueOrNull ??
        const <SavedLocation>[]) {
      final id = l.tripId;
      if (id != null) counts[id] = (counts[id] ?? 0) + 1;
    }
    return checklistTripFor(trips,
        mapTripId: ref.read(localActiveTripIdProvider), placeCounts: counts);
  }

  /// [source]: which button (a TripEntrySource), for analytics.
  void _openCopyTripWizard(String source) =>
      openCopyTripWizard(context, ref, source);

  /// [source]: which button (a TripEntrySource); trip_created repeats it.
  void _openCreateTrip(String source) {
    AnalyticsService.instance.createTripTapped(source);
    // Guests create trips too — stored on-device (TripRepository's local
    // branch) and offered for sync at sign-in.
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => CreateTripScreen(source: source)),
    );
  }

  /// "Open on map" on a trip card: this trip becomes the one the map draws,
  /// the map lands on the day that matters (today while the trip is
  /// underway, day one otherwise) and the Map tab comes forward.
  Future<void> _openTripOnMap(Trip trip) => openTripOnMap(ref, trip);

  /// The trip card's one button (flow plan 4.2): what the trip needs next.
  Widget _progressBlock(Trip trip, {required bool canEdit, Widget? trailing}) {
    return TripProgressBlock(
      trip: trip,
      canEdit: canEdit,
      trailing: trailing,
      onAddPlace: () {
        AnalyticsService.instance.tripCardAction('add_place');
        ref.read(checklistGuideRequestProvider.notifier).state =
            ChecklistGuide.addLocations;
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => TripDetailsScreen(trip: trip)),
        );
      },
      onSortIntoDays: () async {
        AnalyticsService.instance.tripCardAction('sort_into_days');
        await ensureMapTrip(ref, trip);
        if (!mounted) return;
        showPlanSheet(context, initial: PlanScope.trip, screen: 'trip');
      },
      onOptimizeDay: (day) async {
        AnalyticsService.instance.tripCardAction('optimize_day');
        await openTripOnMap(ref, trip, day: day);
        ref.read(checklistGuideRequestProvider.notifier).state =
            ChecklistGuide.optimizeRoute;
      },
      onOpenMap: () {
        AnalyticsService.instance.tripCardAction('open_map');
        _openTripOnMap(trip);
      },
      onRecap: () {
        AnalyticsService.instance.tripCardAction('recap');
        openTripRecap(context, trip);
      },
      onGo: (stop) {
        final app = ref.read(mapsAppProvider);
        AnalyticsService.instance
            .directionsOpened(source: 'trip_card', app: app.name, from: 'me');
        openDirections(
          app: app,
          destination: stop.toLocationModel(),
          navigate: true,
        );
      },
    );
  }

  Future<void> _deleteTrip(Trip trip, {bool deleteLocations = false}) async {
    try {
      final locationRepository = ref.read(locationRepositoryProvider);
      final tripRepository = ref.read(tripRepositoryProvider);

      if (deleteLocations) {
        // Delete locations first while we can still filter by trip_id.
        // Once the trip row is gone, ON DELETE SET NULL fires and the trip_id
        // reference is lost.
        await locationRepository.deleteLocationsByTripId(trip.id);
      }

      await tripRepository.deleteTrip(trip.id);
      if (!deleteLocations) {
        await locationRepository.detachLocationsFromTrip(trip.id);
      }
      ref.invalidate(userTripsProvider);

      if (mounted) {
        AppToast.success(
          context,
          deleteLocations
              ? 'Trip and its locations deleted'
              : 'Trip deleted. Locations kept.',
        );
      }
    } catch (e) {
      debugPrint('Error deleting trip: $e');
      if (mounted) {
        AppToast.error(
          context,
          'Could not delete trip. Please check your connection and try again.',
        );
      }
    }
  }

  void _enterSelectionMode(String tripId) {
    setState(() {
      _selectionMode = true;
      _selectedTripIds.add(tripId);
    });
  }

  void _toggleSelection(String tripId) {
    setState(() {
      if (_selectedTripIds.contains(tripId)) {
        _selectedTripIds.remove(tripId);
        if (_selectedTripIds.isEmpty) _selectionMode = false;
      } else {
        _selectedTripIds.add(tripId);
      }
    });
  }

  void _exitSelectionMode() {
    setState(() {
      _selectionMode = false;
      _selectedTripIds.clear();
    });
  }

  void _selectAll(List<Trip> trips) {
    setState(() => _selectedTripIds.addAll(trips.map((t) => t.id)));
  }

  void _deselectAll() {
    setState(() => _selectedTripIds.clear());
  }

  Future<void> _refreshTrips() async {
    // Invalidate all trip-related providers to trigger refresh
    ref.invalidate(userTripsProvider);
    ref.invalidate(localActiveTripProvider);
    ref.invalidate(sharedTripsProvider);

    // Fetch remote locations to ensure location counts are accurate
    try {
      final locationRepository = ref.read(locationRepositoryProvider);
      await locationRepository.fetchRemoteLocations();
      debugPrint('TripScreen: Refreshed remote locations');
    } catch (e) {
      debugPrint('TripScreen: Error refreshing locations: $e');
    }

    // Wait a bit for the providers to refresh
    await Future.delayed(const Duration(milliseconds: 500));
  }

  @override
  Widget build(BuildContext context) {
    // Note: Collaborator realtime listener is now initialized at app root (main.dart)
    // No need to initialize it here anymore

    final tripsAsync = ref.watch(userTripsProvider);

    // Keep the checklist truthful for work done outside the guided path,
    // before the feature existed, or on another device. Both providers
    // feed the reconciliation: trips (create/activate) and locations
    // (add-3-places) — locations arrive AFTER trips on sign-in sync, so
    // each emission re-derives.
    ref.listen(userTripsProvider, (prev, next) => _deriveChecklist());
    ref.listen(savedLocationsProvider, (prev, next) => _deriveChecklist());

    final sharedTripsAsync = ref.watch(sharedTripsProvider);
    final p = LinesPalette.of(context);

    final ownedTrips = tripsAsync.asData?.value ?? [];
    final allSelected = ownedTrips.isNotEmpty &&
        ownedTrips.every((t) => _selectedTripIds.contains(t.id));
    final selectedTrips =
        ownedTrips.where((t) => _selectedTripIds.contains(t.id)).toList();

    // Own and shared trips together, in the tab's order (board App-01):
    // the next trip leads as the big card, the rest are rows.
    final today = _todayKey();
    final entries = <TripEntry>[
      for (final t in ownedTrips) TripEntry(t),
      for (final d
          in sharedTripsAsync.valueOrNull ?? const <Map<String, dynamic>>[])
        if (d['trips'] is Map<String, dynamic>)
          TripEntry(Trip.fromJson(d['trips'] as Map<String, dynamic>),
              permission: (d['permission'] as String?) ?? 'read'),
    ];
    final ordered = orderTrips(entries, today);

    // The getting-started card (concept B): the whole page whenever there
    // are no trips of your own, then the top of the list until its four
    // steps are done or hidden.
    final cardIsThePage = tripsAsync.hasValue && ownedTrips.isEmpty;
    final lead = cardIsThePage ? null : leadTripOf(ordered, today);
    final others = [
      for (final e in ordered)
        if (!identical(e, lead)) e
    ];
    final looseCount = ref.watch(ownLoosePlaceCountProvider);

    final List<Widget> body;
    if (_selectionMode) {
      body = [
        for (final e in ordered)
          if (e.owned)
            TripListRow(
              entry: e,
              selecting: true,
              selected: _selectedTripIds.contains(e.trip.id),
              onTap: () => _toggleSelection(e.trip.id),
            ),
      ];
    } else if (_searchOpen) {
      final results = entries
          .where((e) =>
              _matchesTripQuery(e.trip.name) && _passesFilter(e.trip, today))
          .toList()
        ..sort((a, b) => _compareTripStart(
            a.trip.isUndated ? null : a.trip.startDate,
            b.trip.isUndated ? null : b.trip.startDate));
      body = results.isEmpty
          ? [
              Padding(
                padding: const EdgeInsets.all(28),
                child: Center(
                  child: Text(
                    _tripQuery.trim().isNotEmpty
                        ? 'No trips match "${_tripQuery.trim()}"'
                        : switch (_tripFilter) {
                            _TripFilter.ongoing =>
                              'No trip is happening today.',
                            _TripFilter.gone => 'No past trips yet.',
                            _TripFilter.noDate => 'No trips without dates.',
                            _TripFilter.all => 'No trips yet.',
                          },
                    textAlign: TextAlign.center,
                    style: LinesType.body(p.quiet, size: 15),
                  ),
                ),
              ),
            ]
          : [for (final e in results) _row(e)];
    } else {
      body = [
        if (lead != null) ...[
          const SizedBox(height: 16),
          LeadTripCard(
            entry: lead,
            progress: _progressBlock(lead.trip, canEdit: lead.canEdit),
            onOpen: () => _openTrip(lead.trip),
            onActions: () => _tripActions(lead),
            onPlanTogether: () => openPlanTogether(context, ref, lead.trip),
          ),
        ],
        if (others.isNotEmpty)
          // Colour B: the list heading in blue over a blue rule.
          Container(
            margin: const EdgeInsets.only(top: 24, bottom: 2),
            padding: const EdgeInsets.only(bottom: 6),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: p.actionLine, width: 3)),
            ),
            child: Text(
              lead != null
                  ? 'OTHER TRIPS'
                  : cardIsThePage
                      ? 'SHARED WITH YOU'
                      : 'YOUR TRIPS',
              style: LinesType.eyebrow(p.actionText, size: 13),
            ),
          )
        else if (looseCount > 0)
          const SizedBox(height: 16),
        for (final e in others) _row(e),
        if (looseCount > 0)
          SavedPlacesRow(count: looseCount, onTap: _openSavedPlaces),
      ];
    }

    return Scaffold(
      backgroundColor: p.surface,
      bottomNavigationBar: _selectionMode && _selectedTripIds.isNotEmpty
          ? Container(
              padding: EdgeInsets.fromLTRB(
                16,
                12,
                16,
                MediaQuery.of(context).padding.bottom + 12,
              ),
              decoration: BoxDecoration(
                color: p.surface,
                border: Border(top: BorderSide(color: p.rule)),
              ),
              child: SizedBox(
                height: 48,
                child: FilledButton(
                  key: const Key('trips-delete-selected'),
                  onPressed: () =>
                      _showBulkDeleteConfirmation(context, selectedTrips),
                  style: FilledButton.styleFrom(
                    backgroundColor: p.error,
                    foregroundColor: Colors.white,
                  ),
                  child: Text(
                    'DELETE ${_selectedTripIds.length} '
                    'TRIP${_selectedTripIds.length == 1 ? '' : 'S'}',
                  ),
                ),
              ),
            )
          : null,
      body: Stack(
        children: [
          RefreshIndicator(
            onRefresh: _refreshTrips,
            // Spawn the spinner below the status bar.
            edgeOffset: MediaQuery.of(context).padding.top,
            child: CustomScrollView(
              controller: _tripsScrollController,
              slivers: [
                SliverToBoxAdapter(
                  child: SizedBox(height: MediaQuery.of(context).padding.top),
                ),
                if (_selectionMode)
                  SliverToBoxAdapter(
                    child: _selectionHeader(p, ownedTrips, allSelected),
                  )
                // With no trips of your own, the getting-started card is the
                // page and carries its own "Trips" title and button.
                else if (!cardIsThePage)
                  SliverToBoxAdapter(
                    child: _header(p, hasTrips: entries.isNotEmpty),
                  ),
                if (!_selectionMode && _searchOpen)
                  SliverToBoxAdapter(child: _searchPanel(p)),

                if (!_selectionMode && !_searchOpen) ...[
                  // Getting started: the four steps as one card (hides
                  // itself once they're done or hidden).
                  SliverToBoxAdapter(
                    child: GettingStartedCard(
                      noTrips: cardIsThePage,
                      onAction: _onChecklistStep,
                      onCopyTrip: () =>
                          _openCopyTripWizard(TripEntrySource.checklist),
                    ),
                  ),
                  // Referral-promo status ("N free days"), then the guest's
                  // soft sign-up ask. Both resolve asynchronously, so they
                  // sit above the list, never between its rows.
                  const SliverToBoxAdapter(child: PromoDaysCard()),
                  const SliverToBoxAdapter(child: SaveTripsAccountCard()),
                ],

                tripsAsync.when(
                  data: (_) => SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverList.list(children: body),
                  ),
                  loading: () => const SliverToBoxAdapter(
                    child: TripsListSkeleton(),
                  ),
                  error: (_, __) => SliverToBoxAdapter(
                    child: _buildConnectionError(context),
                  ),
                ),

                // Clear the floating bottom tab bar (~70px + safe-area
                // inset): MainScreen sets `extendBody: true`, so the list
                // scrolls behind the bar.
                SliverPadding(
                  padding: EdgeInsets.only(
                    bottom: 90 + MediaQuery.of(context).padding.bottom,
                  ),
                ),
              ],
            ),
          ),

          // "Update available" pill: an overlay just above the tab bar, so
          // it never covers the title row or shifts the page. The widget
          // hides itself during the getting-started steps and after a
          // per-version dismissal. The Center wrapper is hit-test
          // transparent: taps beside the pill fall through to the page.
          if (!_selectionMode)
            Positioned(
              bottom: MediaQuery.of(context).padding.bottom + 84,
              left: 0,
              right: 0,
              child: const Center(child: AppUpdateBadge()),
            ),
        ],
      ),
    );
  }

  /// "TRIPS", the search button and NEW TRIP, over a thick rule.
  Widget _header(LinesPalette p, {required bool hasTrips}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text('TRIPS', style: LinesType.title(p.ink, size: 48)),
                ),
              ),
              if (hasTrips)
                IconButton(
                  key: const Key('trips-search'),
                  tooltip: 'Search trips',
                  onPressed: () => setState(() => _searchOpen = true),
                  icon: Icon(Icons.search_rounded, size: 26, color: p.ink),
                ),
              const SizedBox(width: 4),
              SizedBox(
                height: 44,
                child: FilledButton.icon(
                  key: const Key('trips-new-trip'),
                  onPressed: _openAddTrip,
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                  ),
                  icon: const Icon(Icons.add_rounded, size: 22),
                  label: const Text('NEW TRIP'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(height: 3, color: p.actionLine),
        ],
      ),
    );
  }

  /// Multi-select's title row: close, "2 SELECTED", select all.
  Widget _selectionHeader(LinesPalette p, List<Trip> owned, bool allSelected) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 12, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Done',
                onPressed: _exitSelectionMode,
                icon: Icon(Icons.close_rounded, color: p.ink),
              ),
              Expanded(
                child: Text('${_selectedTripIds.length} SELECTED',
                    style: LinesType.title(p.ink, size: 32)),
              ),
              TextButton(
                onPressed: allSelected ? _deselectAll : () => _selectAll(owned),
                child: Text(allSelected ? 'CLEAR' : 'SELECT ALL'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(left: 12),
            child: Container(height: 3, color: p.actionLine),
          ),
        ],
      ),
    );
  }

  /// Search, the four filters and the date order, behind the search
  /// button. DONE closes it and clears all three.
  Widget _searchPanel(LinesPalette p) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 46,
                  child: TextField(
                    key: const Key('trips-search-field'),
                    controller: _tripSearchController,
                    autofocus: true,
                    cursorOpacityAnimates: false,
                    onChanged: (v) => setState(() => _tripQuery = v),
                    textAlignVertical: TextAlignVertical.center,
                    style: LinesType.body(p.ink, size: 16),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'Search trips',
                      prefixIcon:
                          Icon(Icons.search_rounded, size: 20, color: p.quiet),
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 12),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              TextButton(
                key: const Key('trips-search-done'),
                onPressed: _closeSearch,
                child: const Text('DONE'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final f in _TripFilter.values) ...[
                  LinesChip(
                    key: Key('trips-filter-${f.name}'),
                    label: f.label,
                    selected: _tripFilter == f,
                    onTap: () {
                      AppHaptics.tick();
                      setState(() => _tripFilter = f);
                    },
                  ),
                  const SizedBox(width: 8),
                ],
                IconButton(
                  tooltip: _tripSortAsc
                      ? 'Start date: earliest first'
                      : 'Start date: latest first',
                  onPressed: () => setState(() => _tripSortAsc = !_tripSortAsc),
                  icon: Icon(
                    _tripSortAsc
                        ? Icons.arrow_upward_rounded
                        : Icons.arrow_downward_rounded,
                    color: p.ink,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }

  void _closeSearch() {
    FocusScope.of(context).unfocus();
    _tripSearchController.clear();
    setState(() {
      _searchOpen = false;
      _tripQuery = '';
      _tripFilter = _TripFilter.all;
    });
  }

  bool _passesFilter(Trip trip, DateTime today) => switch (_tripFilter) {
        _TripFilter.all => true,
        _TripFilter.ongoing => tripPhaseOf(trip, today) == TripPhase.underway,
        _TripFilter.gone => tripPhaseOf(trip, today) == TripPhase.ended,
        _TripFilter.noDate => tripPhaseOf(trip, today) == TripPhase.undated,
      };

  /// One trip row: tap opens the trip, a long press its options.
  Widget _row(TripEntry e) => TripListRow(
        entry: e,
        onTap: () => _openTrip(e.trip),
        onLongPress: () => _tripActions(e),
        onRecap: () {
          AnalyticsService.instance.tripCardAction('recap');
          openTripRecap(context, e.trip);
        },
      );

  void _openTrip(Trip trip) => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => TripDetailsScreen(trip: trip)),
      );

  /// SAVED PLACES: the places saved without a trip, on the map.
  Future<void> _openSavedPlaces() async {
    await showNoTripOnMap(ref);
    if (!mounted) return;
    ref.read(mainTabRequestProvider.notifier).state = mapTabIndex;
  }

  /// NEW TRIP: plan a new one, or copy one with a code.
  Future<void> _openAddTrip() async {
    AnalyticsService.instance.addTripMenuOpened(
        hasTrips: ref.read(userTripsProvider).valueOrNull?.isNotEmpty ?? false);
    final choice = await showLinesActions<String>(
      context,
      eyebrow: 'NEW TRIP',
      actions: const [
        LinesAction('new',
            icon: Icons.add_rounded,
            label: 'Plan a new trip',
            subtitle: 'Where to, and the dates if you know them'),
        LinesAction('copy',
            icon: Icons.content_copy_rounded,
            label: 'Copy a trip with a code',
            subtitle: 'Someone sent you a TRIP- code'),
      ],
    );
    if (!mounted) return;
    if (choice == 'new') _openCreateTrip(TripEntrySource.addTripMenu);
    if (choice == 'copy') _openCopyTripWizard(TripEntrySource.addTripMenu);
  }

  /// A trip's options: the lead card's ⋯ and a long press on a row.
  Future<void> _tripActions(TripEntry e) async {
    final trip = e.trip;
    final signedIn = ref.read(currentUserIdProvider) != null;
    final phase = tripPhaseOf(trip, _todayKey());
    final remindersOn = _remindersOn(trip);
    final actions = <LinesAction<String>>[
      if (e.owned) ...[
        const LinesAction('edit',
            icon: Icons.edit_outlined,
            label: 'Edit trip',
            subtitle: 'Name, country and dates'),
        if (trip.isUndated)
          const LinesAction('setdates',
              icon: Icons.event_available_outlined,
              label: 'Set dates',
              subtitle: 'Day 1 lands on the day you pick')
        else if (phase != TripPhase.ended) ...[
          const LinesAction('reschedule',
              icon: Icons.event_repeat_outlined,
              label: 'Reschedule',
              subtitle: 'Move the whole plan to new dates'),
          const LinesAction('nodate',
              icon: Icons.event_busy_outlined,
              label: 'Switch to no dates',
              subtitle: 'Keep the days, drop the dates'),
          if (remindersOn || tripRemindersWorthOffering(trip, DateTime.now()))
            LinesAction('reminders',
                icon: remindersOn
                    ? Icons.notifications_off_outlined
                    : Icons.notifications_active_outlined,
                label: remindersOn
                    ? 'Turn off morning reminders'
                    : 'Remind me each morning'),
        ],
        const LinesAction('together',
            icon: Icons.group_add_outlined,
            label: 'Plan together',
            subtitle: 'Invite travel buddies'),
        if (signedIn) ...[
          if (trip.isPublic && trip.shareCode != null)
            LinesAction('copycode',
                icon: Icons.copy_rounded,
                label: 'Copy code TRIP-${trip.shareCode}',
                subtitle: 'Anyone with it can copy this trip'),
          LinesAction('public',
              icon: trip.isPublic ? Icons.lock_outline : Icons.public,
              label: trip.isPublic
                  ? 'Stop others copying it'
                  : 'Let others copy it',
              subtitle: trip.isPublic
                  ? 'Turns the code off'
                  : 'Gives you a code to send'),
        ],
        const LinesAction('duplicate',
            icon: Icons.copy_all_outlined, label: 'Duplicate'),
        const LinesAction('select',
            icon: Icons.checklist_rounded,
            label: 'Select trips',
            subtitle: 'To delete several at once'),
        const LinesAction('delete',
            icon: Icons.delete_outline_rounded,
            label: 'Delete trip',
            destructive: true),
      ] else
        const LinesAction('leave',
            icon: Icons.logout_rounded, label: 'Leave trip', destructive: true),
    ];
    final choice = await showLinesActions<String>(
      context,
      eyebrow: e.owned
          ? 'TRIP'
          : e.canEdit
              ? 'SHARED · CAN EDIT'
              : 'SHARED',
      title: trip.name.toUpperCase(),
      actions: actions,
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case 'edit':
        _showEditTripDialog(context, trip);
      case 'reschedule':
        _rescheduleTripFromCard(trip);
      case 'setdates':
        _setTripDatesFromCard(trip);
      case 'nodate':
        _clearTripDatesFromCard(trip);
      case 'reminders':
        _toggleTripReminders(trip);
      case 'together':
        openPlanTogether(context, ref, trip);
      case 'copycode':
        Clipboard.setData(ClipboardData(text: 'TRIP-${trip.shareCode}'));
        AppToast.success(context, 'Code copied. Send it to anyone.');
      case 'public':
        _toggleTripPublic(trip);
      case 'duplicate':
        _duplicateTripFromCard(trip);
      case 'select':
        _enterSelectionMode(trip.id);
      case 'delete':
        _showDeleteConfirmation(context, trip);
      case 'leave':
        _showLeaveConfirmation(context, trip);
    }
  }

  Widget _buildConnectionError(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: Column(
        children: [
          Icon(
            Icons.wifi_off_rounded,
            size: 40,
            color:
                Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.4),
          ),
          const SizedBox(height: 12),
          Text(
            'Connection issue',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
          ),
          const SizedBox(height: 6),
          Text(
            'Could not load your trips. Please check your connection and try refreshing.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context)
                      .colorScheme
                      .onSurface
                      .withValues(alpha: 0.6),
                ),
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: _refreshTrips,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Refresh'),
          ),
        ],
      ),
    );
  }

  bool _remindersOn(Trip trip) =>
      ref.read(tripRemindersProvider).contains(trip.id);

  /// The trip card's "Remind me each morning" / "Turn off morning
  /// reminders".
  Future<void> _toggleTripReminders(Trip trip) async {
    if (_remindersOn(trip)) {
      await turnOffTripReminders(context, ref, trip);
    } else {
      await turnOnTripReminders(context, ref, trip, source: 'menu');
    }
  }

  void _showLeaveConfirmation(BuildContext context, Trip trip) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.orange.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(
                Icons.exit_to_app_rounded,
                color: Colors.orange,
                size: 24,
              ),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text('Leave Trip?'),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Are you sure you want to leave "${trip.name}"?',
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 15,
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'You will no longer have access to this trip unless the owner adds you again.',
              style: TextStyle(fontSize: 13),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(context);
              _leaveTrip(trip);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.orange,
              foregroundColor: Colors.white,
            ),
            child: const Text('Leave'),
          ),
        ],
      ),
    );
  }

  Future<void> _leaveTrip(Trip trip) async {
    try {
      final repository = ref.read(tripCollaboratorRepositoryProvider);
      final success = await repository.leaveTrip(trip.id);

      if (success) {
        ref.invalidate(sharedTripsProvider);
        if (mounted) {
          AppToast.warning(context, 'You left "${trip.name}"');
        }
      } else {
        if (mounted) {
          AppToast.error(context, 'Failed to leave trip');
        }
      }
    } catch (e) {
      debugPrint('Error leaving trip: $e');
      if (mounted) {
        AppToast.error(
          context,
          'Could not leave trip. Please check your connection and try again.',
        );
      }
    }
  }

  /// Publish / unpublish a trip straight from its card. Both directions
  /// confirm first: publishing is privacy-affecting (anyone with the code
  /// can copy the itinerary), and unpublishing revokes every code holder's
  /// access. The server mints the code on first publish and keeps it, so
  /// re-publishing restores the same one.
  Future<void> _toggleTripPublic(Trip trip) async {
    final goPublic = !trip.isPublic;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(goPublic ? 'Make this trip public?' : 'Make it private?'),
        content: Text(
          goPublic
              ? 'You\'ll get a share code. Anyone with it can copy '
                  '"${trip.name}" as their own trip — they never see your '
                  'name, your edits, or your progress, and you can turn '
                  'this off any time.'
              : 'People who have your code will no longer be able to copy '
                  'this trip, and itinerary links sent with route cards stop '
                  'working. Making it public again restores the same code.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(goPublic ? 'Go public' : 'Go private'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    try {
      await ref.read(tripRepositoryProvider).setTripPublic(trip.id, goPublic);
      ref.invalidate(userTripsProvider);
      if (!mounted) return;
      AppToast.success(
          context,
          goPublic
              ? 'Trip is public. Its code is in the trip\'s options.'
              : 'Trip is private again');
    } catch (e) {
      debugPrint('setTripPublic failed: $e');
      if (mounted) {
        AppToast.error(
            context, 'Could not update sharing. Check your connection.');
      }
    }
  }

  void _showDeleteConfirmation(BuildContext context, Trip trip) {
    final locationsAsync = ref.read(savedLocationsProvider);

    locationsAsync.whenData((allLocations) {
      final locationCount =
          allLocations.where((loc) => loc.tripId == trip.id).length;

      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          // Buttons live inside content so they can be full-width stacked
          // vertically — three items in an actions row look cramped on mobile.
          actionsPadding: EdgeInsets.zero,
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.red.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.warning_rounded,
                  color: Colors.red,
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(child: Text('Delete Trip?')),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Are you sure you want to delete "${trip.name}"?',
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 15,
                ),
              ),
              if (locationCount > 0) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.blue.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: Colors.blue.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.info_outline,
                          color: Colors.blue, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'This trip has $locationCount ${locationCount == 1 ? 'location' : 'locations'}. '
                          'What would you like to do with them?',
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 8),
              const Text(
                'This action cannot be undone.',
                style: TextStyle(
                  color: Colors.red,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 20),
              // ── Action buttons ──────────────────────────────────────────
              if (locationCount > 0) ...[
                // Destructive option
                ElevatedButton(
                  onPressed: () {
                    Navigator.pop(context);
                    _deleteTrip(trip, deleteLocations: true);
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: const Text('Delete Trip & Locations'),
                ),
                const SizedBox(height: 8),
                // Safe option
                OutlinedButton(
                  onPressed: () {
                    Navigator.pop(context);
                    _deleteTrip(trip, deleteLocations: false);
                  },
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: const Text('Delete Trip, Keep Locations'),
                ),
              ] else
                ElevatedButton(
                  onPressed: () {
                    Navigator.pop(context);
                    _deleteTrip(trip);
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: const Text('Delete'),
                ),
              const SizedBox(height: 4),
              // Cancel is always a low-prominence text button at the bottom
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
            ],
          ),
        ),
      );
    });
  }

  void _showEditTripDialog(BuildContext context, Trip trip) {
    showDialog(
      context: context,
      builder: (context) => _EditTripDialog(
        trip: trip,
        datesLocked: _isGone(trip.startDate, trip.endDate, _todayKey()),
        onSave: ({
          required String newName,
          required String newDescription,
          required String? newCountryCode,
          required bool clearCountry,
          required DateTime? newStartDate,
          required DateTime? newEndDate,
          required bool clearDates,
        }) {
          _updateTripDetails(
            trip,
            newName: newName,
            newDescription: newDescription,
            newCountryCode: newCountryCode,
            clearCountry: clearCountry,
            newStartDate: newStartDate,
            newEndDate: newEndDate,
            clearDates: clearDates,
          );
        },
      ),
    );
  }

  /// Card action: move the whole trip to a new start date. The duration is
  /// "Set dates" on a trip planned without them: Day 1 lands on the picked
  /// day and every stop keeps its day number (TripDatesService.setStartDate,
  /// one atomic shift server-side).
  Future<void> _setTripDatesFromCard(Trip trip) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: today,
      firstDate: today,
      lastDate: DateTime(today.year + 5),
      helpText: 'First day of the trip',
    );
    if (picked == null || !mounted) return;
    try {
      final updated = await TripDatesService.setStartDate(ref, trip, picked);
      if (!mounted) return;
      final fmt = DateFormat('MMM d');
      AppToast.success(
          context,
          'Dates set — ${fmt.format(updated.startDate!)} to '
          '${fmt.format(updated.endDate!)}');
    } catch (e) {
      debugPrint('_setTripDatesFromCard: $e');
      if (mounted) {
        AppToast.error(context, 'Couldn\'t set the dates — try again.');
      }
    }
  }

  /// "Switch to No Date": takes the dates off a trip. Its days survive as
  /// Day 1 … Day N with every place in place; new dates can be set later.
  Future<void> _clearTripDatesFromCard(Trip trip) async {
    final ok = await _confirmClearDates(trip);
    if (!ok || !mounted) return;
    try {
      await TripDatesService.clearDates(ref, trip);
      if (!mounted) return;
      if (_tripFilter != _TripFilter.all && _tripFilter != _TripFilter.noDate) {
        setState(() => _tripFilter = _TripFilter.noDate);
      }
      AppToast.success(context, '"${trip.name}" has no dates now');
    } catch (e) {
      debugPrint('_clearTripDatesFromCard: $e');
      if (mounted) {
        AppToast.error(context, 'Couldn\'t remove the dates — try again.');
      }
    }
  }

  Future<bool> _confirmClearDates(Trip trip) async {
    final start = trip.startDate;
    final end = trip.endDate ?? start;
    final days = start == null || end == null
        ? null
        : daySpanDays(dayKey(start), dayKey(end)) + 1;
    final proceed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Switch to No Date?'),
        content: Text(
          'The dates come off "${trip.name}". '
          '${days == null ? 'Its days' : 'Its $days ${days == 1 ? 'day stays' : 'days stay'}'} '
          'as Day 1${days == null || days == 1 ? '' : ' – Day $days'} with '
          'every place where it is, and you can set new dates any time.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Switch'),
          ),
        ],
      ),
    );
    return proceed == true;
  }

  /// "Duplicate": a new trip in the same country with the same places (its
  /// days keep the original's layout). The user picks whether the copy
  /// starts on a date or stays undated for now. Copying the places is an
  /// add like any other, so it counts against the free places; an empty
  /// trip duplicates freely.
  Future<void> _duplicateTripFromCard(Trip trip) async {
    final all = ref.read(savedLocationsProvider).valueOrNull;
    if (all == null) {
      AppToast.info(context, 'Still loading your places — try again.');
      return;
    }
    final tripLocs = all.where((l) => l.tripId == trip.id).toList();

    // Dates for the copy: a start date now, or "no dates yet".
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Duplicate "${trip.name}"'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event_available_rounded),
              title: const Text('Pick a start date'),
              subtitle: const Text(
                  'Every day keeps its plan, starting on the day you pick.'),
              onTap: () => Navigator.of(ctx).pop('date'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event_note_rounded),
              title: const Text('No dates yet'),
              subtitle:
                  const Text('Plan by day number and set the dates later.'),
              onTap: () => Navigator.of(ctx).pop('tbd'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    DateTime? startDate;
    if (choice == 'date') {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      startDate = await showDatePicker(
        context: context,
        initialDate: today,
        firstDate: today,
        lastDate: DateTime(today.year + 5),
        helpText: 'First day of the new trip',
      );
      if (startDate == null || !mounted) return;
    }

    final allowed = await SubscriptionLimitService(ref)
        .canAddPlaces(context, tripLocs.length);
    if (!mounted) return;
    // Declined at the paywall: nothing is copied.
    if (allowed < tripLocs.length) return;
    final names = ref.read(userTripsProvider).valueOrNull?.map((t) => t.name) ??
        const <String>[];
    final newName = TripDatesService.copyName(trip.name, names);
    try {
      final copy = await TripDatesService.duplicateTrip(
        ref,
        trip,
        tripLocs,
        newName: newName,
        startDate: startDate,
      );
      if (!mounted) return;
      final fmt = DateFormat('MMM d');
      AppToast.success(
          context,
          copy.isUndated
              ? 'Duplicated as "$newName" — set its dates whenever you\'re '
                  'ready.'
              : 'Duplicated as "$newName" — ${fmt.format(copy.startDate!)} '
                  'to ${fmt.format(copy.endDate!)}');
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => TripDetailsScreen(trip: copy)),
      );
    } catch (e) {
      debugPrint('_duplicateTripFromCard: $e');
      if (mounted) {
        AppToast.error(context, 'Couldn\'t duplicate the trip — try again.');
      }
    }
  }

  /// preserved, the start can't be in the past, and every planned place
  /// shifts with it — same day-by-day grouping, same order.
  Future<void> _rescheduleTripFromCard(Trip trip) async {
    // Never reschedule against a list that hasn't loaded — an empty
    // fallback would move the trip's range while shifting zero places.
    final allAsync = ref.read(savedLocationsProvider);
    final all = allAsync.valueOrNull;
    if (all == null) {
      AppToast.info(context, 'Still loading your places — try again.');
      return;
    }
    final tripLocs = all.where((l) => l.tripId == trip.id).toList();
    final days = contiguousTripDates([
      trip.startDate,
      trip.endDate,
      // Unscheduled rows (null) don't define trip days.
      for (final l in tripLocs) ...[
        l.scheduledDate,
        l.scheduledEndDate,
      ],
    ]);
    if (days.isEmpty) {
      AppToast.info(context, 'Add dates or places first, then reschedule.');
      return;
    }
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final newStart = await showDatePicker(
      context: context,
      initialDate: days.first.isBefore(today) ? today : days.first,
      firstDate: today,
      lastDate: DateTime(today.year + 5),
      helpText: 'New start date',
    );
    if (newStart == null || !mounted) return;

    final startKey = DateTime(newStart.year, newStart.month, newStart.day);
    final span = daySpanDays(days.first, days.last);
    final newEnd = DateTime(startKey.year, startKey.month, startKey.day + span);
    try {
      final scheduled = tripLocs.where((l) => l.scheduledDate != null).toList();
      var moved = 0;
      if (scheduled.isNotEmpty) {
        // Span preserved → no clamping → the plan can never contain
        // merge-deletions on this path.
        final plan = _planTripShift(
          scheduled,
          oldStart: days.first,
          newStart: startKey,
          newEnd: newEnd,
        );
        await _executeShiftPlan(plan);
        moved = plan.moved;
      }
      await ref.read(tripRepositoryProvider).updateTrip(
            trip.id,
            startDate: startKey,
            endDate: newEnd,
          );
      // Each day's saved order moves with its day.
      await ref
          .read(dayPlanRepositoryProvider)
          .moveDays(trip.id, daySpanDays(days.first, startKey));
      TripDatesService.followOnMap(
          ref, trip.id, days.first, days.last, startKey);
      ref.invalidate(userTripsProvider);
      if (mounted) {
        final fmt = DateFormat('MMM d');
        final movedNote = moved > 0
            ? ' · $moved ${moved == 1 ? 'place' : 'places'} moved'
            : '';
        AppToast.success(
            context,
            'Trip moved — ${fmt.format(startKey)} to '
            '${fmt.format(newEnd)}$movedNote');
      }
    } catch (e) {
      debugPrint('_rescheduleTripFromCard: $e');
      if (mounted) {
        AppToast.error(
            context,
            'Couldn\'t finish rescheduling — some places may not have '
            'moved. Check the trip and try again.');
      }
    }
  }

  /// "Trip dates changed — what about the planned places?" Returns 'move'
  /// (shift them with the trip), 'keep' (leave them on their dates), or
  /// null (cancel the whole edit).
  Future<String?> _askRescheduleMode({
    required int count,
    required DateTime newStart,
  }) {
    final fmt = DateFormat('MMM d');
    return showDialog<String>(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text('Reschedule the plan too?'),
          content: Text(
            '$count planned ${count == 1 ? 'place' : 'places'} follow the '
            'old dates. Move ${count == 1 ? 'it' : 'them'} with the trip — '
            'day by day, in the same order, starting ${fmt.format(newStart)} '
            '— or keep ${count == 1 ? 'it' : 'them'} on '
            '${count == 1 ? 'its' : 'their'} current dates?',
            style: theme.textTheme.bodyMedium,
          ),
          actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          actions: [
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(ctx, 'keep'),
                    child: const Text('Keep'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton(
                    onPressed: () => Navigator.pop(ctx, 'move'),
                    child: const Text('Move'),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  /// A shift decided entirely BEFORE any write: per-row updates, rows to
  /// delete (same-place squashed onto one day by a shortening clamp), and
  /// counts for the caller's single toast. Rows whose stored dates would
  /// not change are skipped outright.
  ({
    Map<String, Map<String, dynamic>> updates,
    List<String> deletions,
    int moved,
    int merged,
  }) _planTripShift(
    List<SavedLocation> tripLocations, {
    required DateTime oldStart,
    required DateTime newStart,
    required DateTime newEnd,
  }) {
    final oldStartKey = dayKey(oldStart);
    final rangeStart = dayKey(newStart);
    final rangeEnd = dayKey(newEnd);
    // Calendar-day delta (NOT difference().inDays — that truncates across a
    // DST spring-forward and shifted every place one day early).
    final delta = daySpanDays(oldStartKey, rangeStart);

    DateTime clamp(DateTime d) {
      if (d.isBefore(rangeStart)) return rangeStart;
      if (d.isAfter(rangeEnd)) return rangeEnd;
      return d;
    }

    final sorted = [...tripLocations]
      ..sort((a, b) => a.scheduledDate!.compareTo(b.scheduledDate!));
    final updates = <String, Map<String, dynamic>>{};
    final deletions = <String>[];
    final claimedAccommodationDays = <DateTime>{};
    final placedByDay = <DateTime, List<PlaceKey>>{};
    var moved = 0, merged = 0;

    for (final loc in sorted) {
      final sched = dayKey(loc.scheduledDate!);
      final newSched =
          clamp(DateTime(sched.year, sched.month, sched.day + delta));
      DateTime? newSpanEnd;
      final end = loc.scheduledEndDate;
      if (end != null) {
        final e = dayKey(end);
        final shifted = clamp(DateTime(e.year, e.month, e.day + delta));
        if (shifted.isAfter(newSched)) newSpanEnd = shifted;
      }

      // Same-day duplicate rule: clamping a shortened trip can squash two
      // copies of a place onto one day — planned as a deletion the caller
      // must get CONSENT for before executing.
      final key = placeKeyOfSaved(loc);
      final placedHere = placedByDay.putIfAbsent(newSched, () => []);
      if (placedHere.any((o) => isSamePlace(o, key))) {
        deletions.add(loc.id);
        merged++;
        continue;
      }
      placedHere.add(key);

      var unmarkAccommodation = false;
      if (loc.isAccommodation) {
        final covered = <DateTime>[];
        for (var d = newSched;
            !d.isAfter(newSpanEnd ?? newSched);
            d = DateTime(d.year, d.month, d.day + 1)) {
          covered.add(d);
        }
        if (covered.any(claimedAccommodationDays.contains)) {
          unmarkAccommodation = true;
        } else {
          claimedAccommodationDays.addAll(covered);
        }
      }

      final endUnchanged = (newSpanEnd == null && end == null) ||
          (newSpanEnd != null &&
              end != null &&
              newSpanEnd.isAtSameMomentAs(dayKey(end)));
      if (newSched.isAtSameMomentAs(sched) &&
          endUnchanged &&
          !unmarkAccommodation) {
        continue; // no-op — don't rewrite identical rows
      }

      updates[loc.id] = {
        'scheduled_date': newSched.toIso8601String(),
        'scheduled_end_date': newSpanEnd?.toIso8601String(),
        if (unmarkAccommodation) 'is_accommodation': false,
      };
      moved++;
    }
    return (
      updates: updates,
      deletions: deletions,
      moved: moved,
      merged: merged,
    );
  }

  /// Executes a [_planTripShift] result: updates dispatched together
  /// (single round-trip wall-clock), deletions LAST so a mid-flight
  /// failure can't have destroyed rows before the moves landed.
  Future<void> _executeShiftPlan(
      ({
        Map<String, Map<String, dynamic>> updates,
        List<String> deletions,
        int moved,
        int merged,
      }) plan) async {
    final repo = ref.read(locationRepositoryProvider);
    await Future.wait(
        plan.updates.entries.map((e) => repo.updateLocation(e.key, e.value)));
    await Future.wait(plan.deletions.map(repo.deleteLocation));
  }

  Future<void> _updateTripDetails(
    Trip trip, {
    required String newName,
    required String newDescription,
    required String? newCountryCode,
    required bool clearCountry,
    required DateTime? newStartDate,
    required DateTime? newEndDate,
    required bool clearDates,
  }) async {
    if (newName.isEmpty) {
      AppToast.warning(context, 'Trip name cannot be empty');
      return;
    }

    final nameUnchanged = newName == trip.name;
    final descriptionUnchanged = newDescription == (trip.description ?? '');
    final countryUnchanged = !clearCountry &&
        (newCountryCode?.toUpperCase() ?? trip.countryCode) == trip.countryCode;
    final datesUnchanged = !clearDates &&
        newStartDate == trip.startDate &&
        newEndDate == trip.endDate;
    if (nameUnchanged &&
        descriptionUnchanged &&
        countryUnchanged &&
        datesUnchanged) {
      return; // No changes made
    }

    // When the user changed the trip's date range, planned places need a
    // decision. If both old and new ranges have a start, offer the
    // RESCHEDULE path: shift every place by the start-date delta so the
    // day-by-day plan survives on the new dates, in the same order. If
    // they'd rather keep places on their current dates (or ranges don't
    // support a shift), fall back to the fit check.
    ({
      Map<String, Map<String, dynamic>> updates,
      List<String> deletions,
      int moved,
      int merged,
    })? pendingShift;
    DateTime? shiftFrom;
    if (!datesUnchanged &&
        !clearDates &&
        (newStartDate != null || newEndDate != null)) {
      // Never plan against a list that hasn't loaded — an empty fallback
      // silently skipped the reschedule question AND the fit check.
      final allAsync = ref.read(savedLocationsProvider);
      final allLocations = allAsync.valueOrNull;
      if (allLocations == null) {
        AppToast.info(context, 'Still loading your places — try again.');
        return;
      }
      final tripLocations = allLocations
          .where((loc) => loc.tripId == trip.id && loc.scheduledDate != null)
          .toList();
      if (tripLocations.isNotEmpty) {
        if (!mounted) return;
        var shifted = false;
        // Runs for a RESCHEDULE and for the FIRST date set alike. A trip
        // that had no dates still anchors the shift — on the earliest
        // scheduled day among its places — otherwise setting dates left
        // every place stranded on whatever "today" it was added under
        // (the July-dates bug this repairs).
        if (newStartDate != null) {
          final mode = await _askRescheduleMode(
            count: tripLocations.length,
            newStart: newStartDate,
          );
          if (mode == null) return; // cancelled
          if (mode == 'move') {
            final anchor = trip.startDate ??
                tripLocations
                    .map((l) => l.scheduledDate!)
                    .reduce((a, b) => a.isBefore(b) ? a : b);
            shiftFrom = anchor;
            pendingShift = _planTripShift(
              tripLocations,
              oldStart: anchor,
              newStart: newStartDate,
              newEnd: newEndDate ?? newStartDate,
            );
            // A shortened range can squash same-place duplicates together;
            // those rows get DELETED — never without explicit consent.
            if (pendingShift.merged > 0) {
              if (!mounted) return;
              final proceed = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20)),
                  title: const Text('Some places will merge'),
                  content: Text(
                    'The shorter dates squeeze the plan: '
                    '${pendingShift!.merged} duplicate '
                    '${pendingShift.merged == 1 ? 'place lands' : 'places land'} '
                    'on a day that already has the same place, and the extra '
                    '${pendingShift.merged == 1 ? 'copy' : 'copies'} will be '
                    'deleted. Continue?',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Continue'),
                    ),
                  ],
                ),
              );
              if (proceed != true) return;
            }
            shifted = true;
          }
        }
        if (!shifted) {
          if (!mounted) return;
          final ok = await ensureLocationsFitNewTripRange(
            context,
            tripName: trip.name,
            newStart: newStartDate,
            newEnd: newEndDate,
            existingScheduledDates:
                tripLocations.map((loc) => loc.scheduledDate!).toList(),
          );
          if (!ok) return;
        }
      }
    }

    try {
      // The shift runs INSIDE this try — a mid-flight failure must surface
      // as an error, not escape as an unhandled async exception with the
      // itinerary half-moved.
      if (pendingShift != null) {
        await _executeShiftPlan(pendingShift);
      }
      final tripRepository = ref.read(tripRepositoryProvider);
      await tripRepository.updateTrip(
        trip.id,
        name: nameUnchanged ? null : newName,
        description: descriptionUnchanged ? null : newDescription,
        countryCode: clearCountry ? null : newCountryCode,
        clearCountryCode: clearCountry,
        startDate: clearDates ? null : newStartDate,
        endDate: clearDates ? null : newEndDate,
      );
      // The places moved with the dates: so do each day's saved order and
      // the map's day.
      final from = shiftFrom;
      if (pendingShift != null && from != null && newStartDate != null) {
        await ref
            .read(dayPlanRepositoryProvider)
            .moveDays(trip.id, daySpanDays(from, newStartDate));
        TripDatesService.followOnMap(
            ref, trip.id, from, trip.endDate ?? from, newStartDate);
      }
      // "Clear dates" = switch the trip to No Date: the plan keeps its
      // days as Day 1 … N (never a trip with a hole where its dates were).
      if (clearDates && !trip.isUndated) {
        await TripDatesService.clearDates(ref, trip);
      }

      ref.invalidate(userTripsProvider);

      if (mounted) {
        final parts = <String>[
          if ((pendingShift?.moved ?? 0) > 0)
            '${pendingShift!.moved} '
                '${pendingShift.moved == 1 ? 'place' : 'places'} moved',
          if ((pendingShift?.merged ?? 0) > 0) '${pendingShift!.merged} merged',
        ];
        AppToast.success(
            context,
            parts.isEmpty
                ? 'Trip updated'
                : 'Trip updated · ${parts.join(' · ')}');
      }
    } catch (e) {
      debugPrint('Error updating trip: $e');
      if (mounted) {
        AppToast.error(
          context,
          'Could not update trip. Please check your connection and try again.',
        );
      }
    }
  }

  void _showBulkDeleteConfirmation(BuildContext context, List<Trip> trips) {
    final locationsAsync = ref.read(savedLocationsProvider);

    locationsAsync.whenData((allLocations) {
      // Count total locations across all selected trips
      final totalLocations = allLocations
          .where((loc) => trips.any((t) => t.id == loc.tripId))
          .length;
      final hasLocations = totalLocations > 0;
      final tripCount = trips.length;

      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          actionsPadding: EdgeInsets.zero,
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.red.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.warning_rounded,
                  color: Colors.red,
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Delete $tripCount ${tripCount == 1 ? 'Trip' : 'Trips'}?',
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'You are about to delete $tripCount ${tripCount == 1 ? 'trip' : 'trips'}.',
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 15,
                ),
              ),
              if (hasLocations) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.blue.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: Colors.blue.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.info_outline,
                          color: Colors.blue, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'These trips contain $totalLocations ${totalLocations == 1 ? 'location' : 'locations'}. '
                          'What would you like to do with them?',
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 8),
              const Text(
                'This action cannot be undone.',
                style: TextStyle(
                  color: Colors.red,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 20),
              if (hasLocations) ...[
                ElevatedButton(
                  onPressed: () {
                    Navigator.pop(context);
                    _bulkDeleteTrips(trips, deleteLocations: true);
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: const Text('Delete Trips & Locations'),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: () {
                    Navigator.pop(context);
                    _bulkDeleteTrips(trips, deleteLocations: false);
                  },
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: const Text('Delete Trips, Keep Locations'),
                ),
              ] else
                ElevatedButton(
                  onPressed: () {
                    Navigator.pop(context);
                    _bulkDeleteTrips(trips);
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: Text(
                    'Delete ${tripCount == 1 ? 'Trip' : 'Trips'}',
                  ),
                ),
              const SizedBox(height: 4),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
            ],
          ),
        ),
      );
    });
  }

  Future<void> _bulkDeleteTrips(
    List<Trip> trips, {
    bool deleteLocations = false,
  }) async {
    try {
      final locationRepository = ref.read(locationRepositoryProvider);
      final tripRepository = ref.read(tripRepositoryProvider);

      for (final trip in trips) {
        if (deleteLocations) {
          await locationRepository.deleteLocationsByTripId(trip.id);
        }
        await tripRepository.deleteTrip(trip.id);
        if (!deleteLocations) {
          await locationRepository.detachLocationsFromTrip(trip.id);
        }
      }

      ref.invalidate(userTripsProvider);
      _exitSelectionMode();

      if (mounted) {
        final count = trips.length;
        AppToast.success(
          context,
          deleteLocations
              ? '$count ${count == 1 ? 'trip' : 'trips'} and their locations deleted'
              : '$count ${count == 1 ? 'trip' : 'trips'} deleted. Locations kept.',
        );
      }
    } catch (e) {
      debugPrint('Error bulk deleting trips: $e');
      if (mounted) {
        AppToast.error(
          context,
          'Could not delete all trips. Please check your connection and try again.',
        );
      }
    }
  }
}

extension on String {}

typedef _EditTripSaveCallback = void Function({
  required String newName,
  required String newDescription,
  required String? newCountryCode,
  required bool clearCountry,
  required DateTime? newStartDate,
  required DateTime? newEndDate,
  required bool clearDates,
});

class _EditTripDialog extends StatefulWidget {
  final Trip trip;
  final _EditTripSaveCallback onSave;

  /// True once the trip has ended: its dates are history and can't be
  /// changed here (places can still be added to those days).
  final bool datesLocked;

  const _EditTripDialog({
    required this.trip,
    required this.onSave,
    this.datesLocked = false,
  });

  @override
  State<_EditTripDialog> createState() => _EditTripDialogState();
}

class _EditTripDialogState extends State<_EditTripDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _descriptionController;
  late String? _countryCode;
  late bool _clearedCountry;
  late DateTime? _startDate;
  late DateTime? _endDate;
  late bool _clearedDates;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.trip.name);
    _descriptionController =
        TextEditingController(text: widget.trip.description ?? '');
    _countryCode = widget.trip.countryCode;
    _clearedCountry = false;
    _startDate = widget.trip.startDate;
    _endDate = widget.trip.endDate;
    _clearedDates = false;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _pickCountry() async {
    final result = await showCountryPickerSheet(
      context,
      selectedCode: _countryCode,
    );
    if (result == null) return;
    setState(() {
      if (result.code == kClearCountry.code) {
        _countryCode = null;
        _clearedCountry = true;
      } else {
        _countryCode = result.code;
        _clearedCountry = false;
      }
    });
  }

  Future<void> _pickDateRange() async {
    if (widget.datesLocked || widget.trip.isUndated) return;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final initialRange = (_startDate != null && _endDate != null)
        ? DateTimeRange(start: _startDate!, end: _endDate!)
        : null;
    final picked = await showDateRangePicker(
      context: context,
      initialDateRange: initialRange,
      firstDate: DateTime(today.year - 1),
      lastDate: DateTime(today.year + 5),
    );
    if (picked == null) return;
    setState(() {
      _startDate = picked.start;
      _endDate = picked.end;
      _clearedDates = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final country = findCountryByCode(_countryCode);

    return AlertDialog(
      title: const Text('Edit Trip'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            cursorOpacityAnimates: false,
            controller: _nameController,
            maxLength: 30,
            decoration: InputDecoration(
              hintText: 'Trip name',
              labelText: 'Trip Name',
              counterText: '',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            autofocus: true,
          ),
          const SizedBox(height: 12),
          TextField(
            cursorOpacityAnimates: false,
            controller: _descriptionController,
            minLines: 2,
            maxLines: 3,
            decoration: InputDecoration(
              hintText: 'Optional description',
              labelText: 'Description',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
          const SizedBox(height: 12),
          InkWell(
            onTap: _pickCountry,
            borderRadius: BorderRadius.circular(8),
            child: InputDecorator(
              decoration: InputDecoration(
                labelText: 'Destination Country',
                hintText: 'Optional — biases location search',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                suffixIcon: country == null
                    ? const Icon(Icons.arrow_drop_down)
                    : IconButton(
                        icon: const Icon(Icons.clear, size: 20),
                        tooltip: 'Clear country',
                        onPressed: () => setState(() {
                          _countryCode = null;
                          _clearedCountry = true;
                        }),
                      ),
              ),
              child: Row(
                children: [
                  if (country != null) ...[
                    CountryFlagIcon(country.code, height: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        country.name,
                        style: theme.textTheme.bodyLarge,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ] else
                    Expanded(
                      child: Text(
                        'Choose a country',
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: theme.hintColor,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          _buildDateRangeField(theme),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () {
            Navigator.pop(context);
            widget.onSave(
              newName: _nameController.text.trim(),
              newDescription: _descriptionController.text.trim(),
              newCountryCode: _countryCode,
              clearCountry: _clearedCountry,
              newStartDate: _startDate,
              newEndDate: _endDate,
              clearDates: _clearedDates,
            );
          },
          child: const Text('Save'),
        ),
      ],
    );
  }

  Widget _buildDateRangeField(ThemeData theme) {
    final hasRange = _startDate != null && _endDate != null;
    final fmt = DateFormat('MMM d, y');
    final locked = widget.datesLocked;
    final undated = widget.trip.isUndated;
    final String text;
    if (undated) {
      text = 'No dates yet — use "Set dates" in the trip menu';
    } else if (_clearedDates) {
      text = 'No dates — the days become Day 1, Day 2, …';
    } else if (hasRange) {
      text = '${fmt.format(_startDate!)} - ${fmt.format(_endDate!)}';
    } else {
      text = 'Add a date range';
    }
    return InkWell(
      onTap: locked || undated ? null : _pickDateRange,
      borderRadius: BorderRadius.circular(8),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: 'Trip Dates',
          hintText: 'Optional — pick start and end dates',
          helperText: locked
              ? 'This trip has ended — its dates can\'t be changed.'
              : null,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
          ),
          suffixIcon: locked
              ? const Icon(Icons.lock_outline_rounded)
              : !hasRange || undated
                  ? const Icon(Icons.calendar_today_outlined)
                  : IconButton(
                      icon: const Icon(Icons.clear, size: 20),
                      tooltip: 'Switch to No Date',
                      onPressed: () => setState(() {
                        _startDate = null;
                        _endDate = null;
                        _clearedDates = true;
                      }),
                    ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                text,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: hasRange && !undated ? null : theme.hintColor,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
