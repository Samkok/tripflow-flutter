import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voyza/models/trip.dart';
import 'package:voyza/models/saved_location.dart';
import 'package:voyza/models/location_model.dart' show ToLocationModel;
import 'package:voyza/providers/user_trip_provider.dart';
import 'package:voyza/providers/location_provider.dart';
import 'package:voyza/providers/trip_collaborator_provider.dart';
import 'package:voyza/providers/local_active_trip_provider.dart';
import 'package:voyza/providers/onboarding_provider.dart';
import 'package:voyza/utils/open_trip_on_map.dart';
import 'package:voyza/screens/trip_details_screen.dart';
import 'package:voyza/services/analytics_service.dart';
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
import 'package:voyza/widgets/trips_overview.dart';
import 'package:voyza/services/trip_actions.dart';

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
    // Picking trips (a long press): your own to delete, shared ones to
    // leave — both in one go.
    final selectedOwn = [
      for (final e in entries)
        if (e.owned && _selectedTripIds.contains(e.trip.id)) e.trip
    ];
    final selectedShared = [
      for (final e in entries)
        if (!e.owned && _selectedTripIds.contains(e.trip.id)) e.trip
    ];
    final allSelected = entries.isNotEmpty &&
        entries.every((e) => _selectedTripIds.contains(e.trip.id));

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
            onLongPress: () => _enterSelectionMode(lead.trip.id),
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
                  onPressed: () => _deleteOrLeaveSelected(
                      own: selectedOwn, shared: selectedShared),
                  style: FilledButton.styleFrom(
                    backgroundColor: p.error,
                    foregroundColor: Colors.white,
                  ),
                  child: Text(_selectedBarLabel(
                      selectedOwn.length, selectedShared.length)),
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
                    child: _selectionHeader(
                        p, [for (final e in entries) e.trip], allSelected),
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
  /// "DELETE 2 TRIPS", "LEAVE 1 TRIP", "DELETE 1 · LEAVE 1".
  String _selectedBarLabel(int own, int shared) {
    String trips(int n) => '$n TRIP${n == 1 ? '' : 'S'}';
    if (own > 0 && shared > 0) return 'DELETE $own · LEAVE $shared';
    if (shared > 0) return 'LEAVE ${trips(shared)}';
    return 'DELETE ${trips(own)}';
  }

  Future<void> _deleteOrLeaveSelected(
      {required List<Trip> own, required List<Trip> shared}) async {
    final done =
        await deleteOrLeaveTrips(context, ref, own: own, shared: shared);
    if (done && mounted) _exitSelectionMode();
  }

  Widget _row(TripEntry e) => TripListRow(
        entry: e,
        onTap: () => _openTrip(e.trip),
        onLongPress: () => _enterSelectionMode(e.trip.id),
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

  /// NEW TRIP: straight to the new-trip form (Sam, 2026-12-16: fewer
  /// steps). Copying a trip with a code sits under the form's button, so
  /// the old two-row menu in front of it was an extra tap.
  void _openAddTrip() => _openCreateTrip(TripEntrySource.addTripMenu);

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
}
