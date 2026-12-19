import 'dart:async';

import 'package:voyza/core/lines.dart';
import 'package:voyza/core/haptics.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import 'package:voyza/models/trip.dart';
import 'package:voyza/providers/location_provider.dart';
import 'package:voyza/providers/trip_collaborator_provider.dart';
import 'package:voyza/models/saved_location.dart';
import 'package:voyza/providers/auth_provider.dart';
import 'package:voyza/widgets/app_toast.dart';
import 'package:voyza/models/trip_collaborator.dart';
import 'package:voyza/screens/plan_together_screen.dart';
import 'package:voyza/widgets/share_trip_sheets.dart';
import 'package:voyza/widgets/trip_collaborators_row.dart';
import 'package:voyza/widgets/sign_up_required_sheet.dart';
import 'package:voyza/providers/onboarding_checklist_provider.dart';
import 'package:voyza/widgets/onboarding_checklist.dart';
import 'package:voyza/models/location_model.dart';
import 'package:voyza/widgets/location_detail_sheet.dart';
import 'package:voyza/widgets/buddy_nudge_row.dart';
import 'package:voyza/widgets/plan_sheet.dart';
import 'package:voyza/providers/user_trip_provider.dart';
import 'package:voyza/utils/date_picker_utils.dart';
import 'package:voyza/widgets/location_photo_gallery.dart';
import 'package:voyza/providers/trip_provider.dart';
import 'package:voyza/widgets/accommodation_prompts.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/providers/map_ui_state_provider.dart';
import 'package:voyza/widgets/add_place_sheet.dart';
import 'package:voyza/widgets/optimized_location_card.dart';
import 'package:voyza/widgets/stop_line.dart';
import 'package:voyza/widgets/reordered_by_line.dart';
import 'package:voyza/widgets/optimize_day_button.dart';
import 'package:voyza/widgets/optimize_result_card.dart';
import 'package:voyza/widgets/place_selection_actions.dart';
import 'package:voyza/services/csv_service.dart';
import 'package:voyza/utils/location_order.dart';
import 'package:voyza/utils/open_trip_on_map.dart';
import 'package:voyza/utils/same_day_place_guard.dart';
import 'package:voyza/utils/search_text.dart';
import 'package:voyza/utils/trip_dates.dart';
import 'package:voyza/utils/unvisited_places.dart';
import 'package:voyza/utils/trip_day_labels.dart';
import 'package:voyza/utils/trip_qr_text.dart';
import 'package:voyza/utils/trip_share_link.dart';
import 'package:voyza/utils/countries.dart';
import 'package:voyza/widgets/trip_qr_card.dart';
import 'package:voyza/utils/trip_times.dart';
import 'package:voyza/widgets/trip_times_lines.dart';
import 'package:voyza/widgets/trip_times_sheet.dart';
import 'package:voyza/widgets/trip_day_picker.dart';
import 'package:voyza/widgets/unvisited_places_sheet.dart';
import 'package:voyza/services/itinerary_pdf_service.dart';
import 'package:voyza/services/trip_day_service.dart';
import 'package:voyza/services/trip_rollover_service.dart';
import 'package:voyza/widgets/trip_page_parts.dart';
import 'package:voyza/services/trip_actions.dart';
import 'package:voyza/services/missed_places.dart';
import 'package:voyza/providers/pin_clock_provider.dart';
import 'package:voyza/widgets/the_trip_sheet.dart';
import 'package:voyza/utils/trip_page_lines.dart';
import 'package:voyza/utils/trip_progress.dart';
import 'package:voyza/utils/trips_overview.dart';
import '../utils/next_stop.dart';
import '../models/day_plan.dart';
import '../models/stop_hold.dart';
import '../models/day_route_summary.dart';
import '../providers/all_days_route_provider.dart';
import '../providers/trip_simulation_provider.dart';
import '../repositories/day_route_summary_store.dart';
import '../providers/day_plan_provider.dart';
import '../services/day_order_actions.dart';
import '../widgets/stop_reorder_target.dart';
import '../services/analytics_service.dart';

class TripDetailsScreen extends ConsumerStatefulWidget {
  final Trip trip;

  /// When set (notification tap: "X added a place"), the screen opens that
  /// location's detail sheet as soon as its data has loaded.
  final String? initialLocationId;

  /// When set (a morning reminder or a trip-day nudge was tapped), that
  /// day's page opens over the trip page.
  final DateTime? initialDay;

  /// When true (the trip-ready moment's Export), the page opens with the
  /// Export sheet up.
  final bool openExport;

  /// A day's own page (Lines App-06 / App-09) instead of the whole trip:
  /// that day's stops on its line, Optimize under them.
  final DateTime? day;

  /// The page of the trip's places that are on no day yet ("To sort").
  final bool toSort;

  const TripDetailsScreen({
    super.key,
    required this.trip,
    this.initialLocationId,
    this.initialDay,
    this.openExport = false,
    this.day,
    this.toSort = false,
  });

  @override
  ConsumerState<TripDetailsScreen> createState() => _TripDetailsScreenState();
}

class _TripDetailsScreenState extends ConsumerState<TripDetailsScreen> {
  /// widget.trip frozen at push time, overridden after in-screen changes to
  /// the trip's date range (the add-day tile) so the day slots refresh
  /// without reopening the screen.
  Trip? _tripOverride;
  Trip get _trip => _tripOverride ?? widget.trip;

  /// Itinerary PDF export: busy flag for the app-bar button, and its key so
  /// the share sheet can anchor to it on iPad.
  bool _exportingItinerary = false;

  /// Share button: busy while the trip is published and the share sheet
  /// opens, and its key so the sheet can anchor to it on iPad.
  bool _sharingLink = false;
  final GlobalKey _shareButtonKey = GlobalKey();

  /// QR button: busy while the trip is published before its card opens.
  bool _openingQr = false;

  /// Map button: busy while the trip is made the active one.
  bool _openingMap = false;

  /// Builds the whole trip's itinerary (every day, where you stay, each
  /// place with its tag, planned time and hours) as a PDF and opens the
  /// share sheet. Always the full plan — a search filter on this page
  /// doesn't narrow it.
  /// Every place of the trip as a spreadsheet, day by day (unscheduled
  /// rows last).
  Future<void> _exportCsv() async {
    final all = ref.read(savedLocationsProvider).valueOrNull;
    if (all == null) {
      AppToast.info(context, 'Still loading your places — try again.');
      return;
    }
    final rows = all.where((l) => l.tripId == widget.trip.id).toList()
      ..sort((a, b) {
        final x = a.scheduledDate, y = b.scheduledDate;
        if (x == null || y == null) return x == null ? (y == null ? 0 : 1) : -1;
        return x.compareTo(y);
      });
    if (rows.isEmpty) {
      AppToast.info(context, 'Nothing to export yet.');
      return;
    }
    String coordAddress(SavedLocation l) =>
        '${l.lat.toStringAsFixed(5)}, ${l.lng.toStringAsFixed(5)}';
    try {
      await CsvService().generateAndShareTripCsv(
        [for (final l in rows) l.toLocationModel(address: coordAddress(l))],
        tripName: _trip.name,
        dayLabeler: _labeler,
      );
      AnalyticsService.instance.tripExported('csv');
    } on MissingPluginException {
      if (mounted) AppToast.error(context, 'Sharing is not available here.');
    } catch (e) {
      if (mounted) AppToast.error(context, 'Could not export: $e');
    }
  }

  Future<void> _exportItinerary() async {
    final all = ref.read(savedLocationsProvider).valueOrNull;
    if (all == null) {
      AppToast.info(context, 'Still loading your places — try again.');
      return;
    }
    final places = all.where((l) => l.tripId == widget.trip.id).toList();
    if (places.isEmpty) {
      AppToast.info(context, 'Add a few places first — then export the plan.');
      return;
    }
    final box =
        _shareButtonKey.currentContext?.findRenderObject() as RenderBox?;
    final origin = box == null || !box.hasSize
        ? null
        : box.localToGlobal(Offset.zero) & box.size;

    setState(() => _exportingItinerary = true);
    try {
      await ItineraryPdfService.exportAndShare(
        trip: _trip,
        locations: places,
        shareOrigin: origin,
      );
      AnalyticsService.instance.tripExported('pdf');
    } catch (e) {
      debugPrint('_exportItinerary: $e');
      if (mounted) {
        AppToast.error(context, 'Couldn\'t create the itinerary — try again.');
      }
    } finally {
      if (mounted) setState(() => _exportingItinerary = false);
    }
  }

  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  // Stream created once so rebuilds (e.g. typing in search) don't recreate it,
  // which would cause StreamBuilder to briefly flash ConnectionState.waiting.
  late final Stream<List<SavedLocation>> _locationsStream;

  // ─── Multi-select state ────────────────────────────────────────────────
  /// Multi-select lives in the shared providers the card reads; captured
  /// notifiers reset them on dispose, so leaving the page never leaves
  /// cards half-selected elsewhere.
  /// Picking places here, not on the map's list (whose selection this
  /// page leaves alone).
  bool get _selectionMode =>
      ref.watch(isSelectionModeProvider) &&
      !ref.watch(mapListSelectingProvider);
  Set<String> get _selectedIds => ref.watch(selectedLocationsProvider);
  late final StateController<bool> _selectionModeNotifier;
  late final StateController<Set<String>> _selectedNotifier;
  List<SavedLocation> _currentTripLocations = [];

  /// Last count handed to the checklist from the stream builder — so a
  /// rebuild that changes nothing doesn't schedule another provider write.
  int? _lastReportedChecklistCount;

  /// Content equality for the cached trip list: same ids in the same order.
  /// The stream builder produces a NEW list object on every build, so an
  /// identity check (`!=`) was always true.
  static bool _sameLocationIds(List<SavedLocation> a, List<SavedLocation> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id) return false;
    }
    return true;
  }

  /// Every place of the trip, unfiltered: the trip menu works out the
  /// trip's days from it.
  List<SavedLocation> _allTripLocations = const [];

  /// "Find a place" (the trip menu): the page lists the matches, day by
  /// day, with their full cards.
  bool _searchOpen = false;

  /// The trip page itself (Lines App-03), not a day's page or To sort.
  bool get _isOverview => widget.day == null && !widget.toSort;

  /// The analytics name of the page shown.
  String get _screenName => widget.day != null
      ? 'trip_day'
      : (widget.toSort ? 'trip_to_sort' : 'trip');

  void _exitSelectionMode() {
    _selectionModeNotifier.state = false;
    _selectedNotifier.state = {};
  }

  /// The selection bar's Delete: the rows go entirely (no day scope on
  /// the trip page). Through the map trip, like every other action.
  Future<void> _deleteSelected() async {
    await _ensureMapTrip();
    if (!mounted) return;
    await deleteSelectedPlaces(context, ref);
  }

  Future<void> _showLocationDetail(
    SavedLocation location,
    int indexInList,
    List<SavedLocation> dateGroup,
  ) async {
    await _ensureMapTrip();
    if (!mounted) return;
    String coordAddress(SavedLocation l) =>
        '${l.lat.toStringAsFixed(5)}, ${l.lng.toStringAsFixed(5)}';

    final locationModel =
        location.toLocationModel(address: coordAddress(location));
    final dateGroupModels = dateGroup
        .map((l) => l.toLocationModel(address: coordAddress(l)))
        .toList();

    final scrollController = ScrollController();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      // Keep a full-height sheet (photos + hours + multi-day on small
      // screens) from rendering its header under the status bar/notch.
      useSafeArea: true,
      builder: (ctx) => LocationDetailSheet(
        location: locationModel,
        number: indexInList + 1,
        parentScrollController: scrollController,
        locationsForDate: dateGroupModels,
        // Pass the viewed trip ID so the Multi-day stay section's
        // permission gate and write path target this trip rather than
        // whichever trip is currently active on the map.
        tripId: widget.trip.id,
      ),
    ).whenComplete(scrollController.dispose);
  }

  @override
  void initState() {
    super.initState();
    AnalyticsService.instance.enter(_screenName);
    _selectionModeNotifier = ref.read(isSelectionModeProvider.notifier);
    _selectedNotifier = ref.read(selectedLocationsProvider.notifier);
    _locationsStream = ref.read(locationRepositoryProvider).watchLocations();
    if (!_isOverview) {
      // A day's page or To sort, opened from the trip page: the trip page
      // has done the rest already. The arrival and departure times are
      // read again for someone else's trip (see _loadSharedTripTimes).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_loadSharedTripTimes());
      });
      return;
    }
    // Ongoing trip with "carry unvisited places forward" on: catch up now
    // (once per trip per day) so the page shows today's real plan.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(TripRolloverService.runIfDue(ref));
    });
    // Getting started: the first-trip congrats, then Add place.
    WidgetsBinding.instance.addPostFrameCallback((_) => _startFirstSteps());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Invalidate permissions when screen is first created to ensure fresh data
      ref.invalidate(hasWriteAccessProvider(widget.trip.id));
      ref.invalidate(isTripOwnerProvider(widget.trip.id));
      ref.invalidate(userTripPermissionProvider(widget.trip.id));

      // Refresh location cache from Supabase so collaborators see each other's locations.
      // The local Hive box is only populated at login, so it may be stale if the user
      // was invited after they last logged in.
      //
      // DEFERRED past the push transition (~300 ms): the refresh can write
      // Hive rows, and each write re-emits the locations stream to every
      // watcher — doing that mid-animation was a visible stutter on the
      // home → details transition. Half a second of extra staleness is
      // imperceptible; a janked push animation is not.
      Future.delayed(const Duration(milliseconds: 600), () {
        if (!mounted) return;
        ref.read(locationRepositoryProvider).fetchRemoteLocations();
        unawaited(_loadSharedTripTimes());
      });

      // A reminder about one day: that day's page, over the trip page.
      final asked = widget.initialDay;
      if (asked != null) _openDay(asked);

      // Notification tap landing: open the added location's detail sheet
      // once its row is in (the remote refresh above may still be running).
      if (widget.initialLocationId != null) {
        _maybeOpenInitialLocation();
      }
      if (widget.openExport) {
        Future.delayed(const Duration(milliseconds: 350), () {
          if (mounted) _openExport();
        });
      }
    });
  }

  /// A day's own page (Lines App-06): its stops on the day's line.
  void _openDay(DateTime day) {
    AppHaptics.tick();
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => TripDetailsScreen(trip: _trip, day: _dayKey(day))));
  }

  /// The trip's places on no day yet, on a page of their own.
  void _openToSort() {
    AppHaptics.tick();
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => TripDetailsScreen(trip: _trip, toSort: true)));
  }

  /// "All days on the map": the trip on the Map tab, every day at once.
  Future<void> _openAllDaysOnMap() async {
    if (_openingMap) return;
    setState(() => _openingMap = true);
    try {
      await openTripOnMap(ref, _trip);
      if (!mounted) return;
      ref.read(allDaysModeProvider.notifier).state = true;
      Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (e) {
      debugPrint('_openAllDaysOnMap: $e');
      if (mounted) {
        AppToast.error(context, 'Could not open the map. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _openingMap = false);
    }
  }

  /// Waits (bounded) for [TripDetailsScreen.initialLocationId] to appear in
  /// this trip's locations, then opens its detail sheet — mirroring a tap on
  /// its card, including the same day-group so the multi-day section works.
  Future<void> _maybeOpenInitialLocation() async {
    final targetId = widget.initialLocationId;
    if (targetId == null) return;
    try {
      final all = await ref
          .read(locationRepositoryProvider)
          .watchLocations()
          .firstWhere((locs) =>
              locs.any((l) => l.id == targetId && l.tripId == widget.trip.id))
          .timeout(const Duration(seconds: 10));
      if (!mounted) return;

      final tripLocations =
          all.where((l) => l.tripId == widget.trip.id).toList();
      final target = tripLocations.firstWhere((l) => l.id == targetId);
      final targetStart = target.scheduledDate;
      // Same day-cover rule as _buildLocationsList: the group holds every
      // location whose scheduled range covers the target's first day. An
      // unscheduled target groups with the other Unscheduled-bucket rows.
      final dateGroup = targetStart == null
          ? tripLocations.where((l) => l.scheduledDate == null).toList()
          : tripLocations.where((l) {
              final startRaw = l.scheduledDate;
              if (startRaw == null) return false;
              final day = _dayKey(targetStart);
              final s = _dayKey(startRaw);
              final e = _dayKey(l.scheduledEndDate ?? startRaw);
              return !day.isBefore(s) && !day.isAfter(e);
            }).toList();
      var index = dateGroup.indexWhere((l) => l.id == targetId);
      if (index < 0) index = 0;
      _showLocationDetail(target, index, dateGroup);
    } catch (_) {
      // Timed out or gone (deleted / access revoked) — the details page is
      // still the right landing; just don't pop a sheet.
    }
  }

  /// A trip just created (any door: the new-trip form always asks) or the
  /// getting-started card's "Add places" step opens with "Add a place" up.
  /// No dialog comes first (flow plan 4.4: none before the first route).
  Future<void> _startFirstSteps() async {
    if (ref.read(checklistGuideRequestProvider) !=
        ChecklistGuide.addLocations) {
      return;
    }
    ref.read(checklistGuideRequestProvider.notifier).state = null;
    await Future<void>.delayed(const Duration(milliseconds: 350));
    // On a day, not in "To sort": the first places go straight onto Day 1,
    // so "See them on the map" and Optimize follow (flow plan 4.4).
    if (mounted) _showAddLocationForDate(_defaultAddDay());
  }

  @override
  void dispose() {
    AnalyticsService.instance.leave(_screenName);
    _stopDragAutoScroll();
    _listScrollController.dispose();
    _searchController.dispose();
    // Not synchronously: a state change here notifies elements that are
    // mid-dispose. The notifiers outlive the page (app-lifetime providers).
    final mode = _selectionModeNotifier;
    final selected = _selectedNotifier;
    Future.microtask(() {
      mode.state = false;
      selected.state = {};
    });
    super.dispose();
  }

  /// The whole-trip planner, through the one Plan sheet (the planner works
  /// on the map trip's state, so this trip becomes it first).
  Future<void> _openAutoPlan() async {
    await _ensureMapTrip();
    if (!mounted) return;
    showPlanSheet(context, initial: PlanScope.trip);
  }

  /// Every place action on this page goes through `TripNotifier`, which
  /// holds the trip on the map. Viewing the page never moves the map; the
  /// first action does, and waits for this trip's pins (see ensureMapTrip).
  Future<void> _ensureMapTrip() => ensureMapTrip(ref, _trip);

  /// The map button: this trip on the Map tab, on the day that matters —
  /// today while the trip is underway, day one otherwise. The map draws one
  /// trip at a time, so this becomes it.
  Future<void> _openOnMap({DateTime? day}) async {
    if (_openingMap) return;
    final trip = _trip;
    setState(() => _openingMap = true);
    try {
      await openTripOnMap(ref, trip, day: day);
      if (!mounted) return;
      // Back to the home screen, which is switching to its Map tab.
      Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (e) {
      debugPrint('_openOnMap: $e');
      // A route card asked for on the way waits for a map that won't come.
      ref.read(routeCardRequestProvider.notifier).state = null;
      if (mounted) {
        AppToast.error(context, 'Could not open the map. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _openingMap = false);
    }
  }

  /// What both ways of handing the trip over need first: an account, and
  /// the trip public — a link or a QR code only works while it is. An owner
  /// whose trip is still private gets the same question as the Publish
  /// button. Returns the trip's share code, or null when there is nothing
  /// to hand over (not signed in, not the owner, declined, or it failed).
  Future<String?> _ensureShareCode({
    required IconData icon,
    required String signUpTitle,
    required String signUpMessage,
  }) async {
    if (ref.read(currentUserIdProvider) == null) {
      showSignUpRequiredSheet(
        context,
        icon: icon,
        title: signUpTitle,
        message: signUpMessage,
      );
      return null;
    }
    if (!(_trip.isPublic && _trip.shareCode != null)) {
      final isOwner =
          ref.read(isTripOwnerProvider(widget.trip.id)).valueOrNull ?? false;
      if (!isOwner) {
        AppToast.info(context, 'Only the trip owner can turn on sharing.');
        return null;
      }
      final published = await _setTripPublished(true, announce: false);
      if (!published || !mounted) return null;
    }
    final code = normalizeTripShareCode(_trip.shareCode);
    if (code == null && mounted) {
      AppToast.error(context, 'Could not create the link. Please try again.');
    }
    return code;
  }

  /// The share button: sends a link that opens this trip's copy flow — the
  /// share code without the typing.
  Future<void> _shareTripLink() async {
    if (_sharingLink) return;
    // Where the share sheet points on iPad — read before any await.
    final box =
        _shareButtonKey.currentContext?.findRenderObject() as RenderBox?;
    final origin = box == null || !box.hasSize
        ? null
        : box.localToGlobal(Offset.zero) & box.size;

    setState(() => _sharingLink = true);
    try {
      final code = await _ensureShareCode(
        icon: Icons.ios_share_rounded,
        signUpTitle: 'Sign up to share this trip',
        signUpMessage: 'A shared trip travels as a link: whoever opens it '
            'gets their own copy of your plan. Links belong to an account '
            '— this trip stays on your device and comes with you when you '
            'sign up.',
      );
      if (code == null || !mounted) return;
      await SharePlus.instance.share(ShareParams(
        text: tripShareMessage(tripName: _trip.name, shareCode: code),
        subject: 'A trip for you on VoyZa: ${_trip.name}',
        sharePositionOrigin: origin,
      ));
    } catch (e) {
      debugPrint('_shareTripLink: $e');
      if (mounted) {
        AppToast.error(context, 'Could not share the trip. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _sharingLink = false);
    }
  }

  /// The QR button: the trip as a card to show or send. The code on it
  /// holds the same link the share button sends, and nothing else; the
  /// card names the country — "Places to visit in Japan" — unless the
  /// traveller has written a headline of their own for this trip.
  Future<void> _showTripQr() async {
    if (_openingQr) return;
    setState(() => _openingQr = true);
    try {
      final code = await _ensureShareCode(
        icon: Icons.qr_code_2_rounded,
        signUpTitle: 'Sign up to share this trip',
        signUpMessage: 'A trip QR code lets anyone who scans it copy your '
            'plan. Codes belong to an account — this trip stays on your '
            'device and comes with you when you sign up.',
      );
      final link = tripShareLink(code);
      if (code == null || link == null || !mounted) return;

      final trip = _trip;
      final places = ref
          .read(savedLocationsProvider)
          .valueOrNull
          ?.where((l) => l.tripId == trip.id)
          .length;
      final start = trip.startDate;
      final end = trip.endDate;
      final days = start == null || end == null
          ? null
          : daySpanDays(dayKey(start), dayKey(end)) + 1;

      await showTripQrSheet(
        context,
        link: link,
        shareCode: code,
        tripId: trip.id,
        countryCode: findCountryByCode(trip.countryCode)?.code,
        text: TripQrText.forTrip(
          tripName: trip.name,
          countryName: findCountryByCode(trip.countryCode)?.name,
          placeCount: places,
          dayCount: days,
        ),
      );
    } catch (e) {
      debugPrint('_showTripQr: $e');
      if (mounted) {
        AppToast.error(
            context, 'Could not open the QR code. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _openingQr = false);
    }
  }

  Future<void> _refreshPermissions() async {
    // Invalidate permission providers to force re-fetch from database
    ref.invalidate(hasWriteAccessProvider(widget.trip.id));
    ref.invalidate(isTripOwnerProvider(widget.trip.id));
    ref.invalidate(userTripPermissionProvider(widget.trip.id));

    // Also invalidate location data to refresh the list
    ref.invalidate(locationRepositoryProvider);

    // Wait a bit for providers to refresh
    await Future.delayed(const Duration(milliseconds: 500));
  }

  @override
  Widget build(BuildContext context) {
    // Initialize collaborator realtime listener (handles permission updates and removal)
    ref.watch(collaboratorRealtimeInitProvider);

    final hasWriteAccessAsync =
        ref.watch(hasWriteAccessProvider(widget.trip.id));
    final p = LinesPalette.of(context);

    return Stack(
      children: [
        Scaffold(
          backgroundColor: p.surface,
          appBar: _selectionMode
              ? AppBar(
                  elevation: 0,
                  backgroundColor: Theme.of(context)
                      .colorScheme
                      .primary
                      .withValues(alpha: 0.08),
                  leading: IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: _exitSelectionMode,
                  ),
                  title: Text(
                    '${_selectedIds.length} selected',
                    style: Theme.of(context)
                        .textTheme
                        .headlineSmall
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  actions: [
                    // Tristate checkbox: null=some, true=all, false=none
                    Checkbox(
                      tristate: true,
                      value: _selectedIds.isEmpty
                          ? false
                          : _selectedIds.length == _currentTripLocations.length
                              ? true
                              : null,
                      onChanged: (_) {
                        if (_selectedNotifier.state.length ==
                            _currentTripLocations.length) {
                          _selectedNotifier.state = {};
                        } else {
                          _selectedNotifier.state = {
                            for (final l in _currentTripLocations) l.id,
                          };
                        }
                      },
                    ),
                    if (_selectedIds.isNotEmpty)
                      Consumer(builder: (context, ref, _) {
                        final hasWriteAccess = ref.watch(
                            hasWriteAccessProvider(widget.trip.id)
                                .select((a) => a.valueOrNull ?? false));
                        return buildPlaceSelectionMenu(
                          context,
                          ref,
                          hasWriteAccess: hasWriteAccess,
                          // Per-row past-day rules live on the cards; a
                          // bulk edit of an ended trip's leftovers must
                          // stay possible.
                          canEdit: hasWriteAccess,
                          promptContext: this.context,
                          beforeAction: _ensureMapTrip,
                        );
                      }),
                  ],
                )
              : null,
          bottomNavigationBar: _selectionMode
              ? SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 10),
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: p.error),
                      onPressed: _selectedIds.isEmpty ? null : _deleteSelected,
                      icon: const Icon(Icons.delete_outline),
                      label: Text(
                          'Delete ${_selectedIds.length} location${_selectedIds.length == 1 ? '' : 's'}'),
                    ),
                  ),
                )
              : null,
          body: SafeArea(
            bottom: false,
            top: !_selectionMode,
            child: RefreshIndicator(
              onRefresh: _refreshPermissions,
              // Write access goes down so drag handles and drop targets
              // only show for people who can edit.
              child: _buildLocationStreamBody(
                hasWriteAccess:
                    hasWriteAccessAsync.whenOrNull(data: (v) => v) ?? false,
              ),
            ),
          ),
        ),
        // Colour B: on a day's page the strip under the clock carries the
        // day's tint, so the band at the top runs to the screen's edge.
        if (widget.day != null && !_selectionMode)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: MediaQuery.paddingOf(context).top,
            child: ColoredBox(
                color: p.dayTint(_dayNumber(_dayKey(widget.day!)) - 1)),
          ),
        // Floating step-2 progress badge (checklist): visible only while
        // "add places" is the active goal — the checklist lives on home,
        // so this is the on-screen definition of done.
        if (_isOverview)
          Positioned(
            top: MediaQuery.of(context).padding.top + kToolbarHeight + 6,
            left: 0,
            right: 0,
            child: Center(
              child: AddLocationsProgressBadge(
                  count: ref.watch(checklistProvider).locCount),
            ),
          ),
      ],
    );
  }

  Future<void> _openPlanTogether() => openPlanTogether(context, ref, _trip);

  /// Members' pictures and the one Share control (flow plan 4.3, "Plan
  /// together and share", point 1). The pictures open Plan together.
  Widget _buildShareControl() {
    final p = LinesPalette.of(context);
    final collaborators =
        ref.watch(tripCollaboratorsProvider(widget.trip.id)).valueOrNull ??
            const <TripCollaborator>[];
    final busy = _exportingItinerary || _sharingLink || _openingQr;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (collaborators.isNotEmpty) ...[
          Semantics(
            button: true,
            label: 'Plan together: ${collaborators.length + 1} on this trip',
            excludeSemantics: true,
            child: InkWell(
              key: const ValueKey('members-pictures'),
              customBorder: const StadiumBorder(),
              onTap: _openPlanTogether,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: MemberAvatarStack(collaborators: collaborators),
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
        OutlinedButton.icon(
          key: _shareButtonKey,
          onPressed: busy ? null : _openShare,
          style: OutlinedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            side: BorderSide(color: p.ink, width: 2),
          ),
          icon: busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.ios_share_rounded, size: 18),
          label: Text('SHARE', style: LinesType.button(p.ink, size: 16)),
        ),
      ],
    );
  }

  /// Share: Plan together, Send a copy or Export.
  Future<void> _openShare() async {
    final signedIn = ref.read(currentUserIdProvider) != null;
    final isOwner =
        ref.read(isTripOwnerProvider(widget.trip.id)).valueOrNull ?? false;
    final copiesOn = _trip.isPublic && _trip.shareCode != null;
    final door = await showShareTripSheet(
      context,
      tripName: _trip.name,
      sendCopyNote: signedIn && !isOwner && !copiesOn
          ? "The trip's owner hasn't turned on copies."
          : null,
    );
    if (door == null || !mounted) return;
    switch (door) {
      case ShareDoor.planTogether:
        AnalyticsService.instance.shareDoorOpened('plan_together');
        await _openPlanTogether();
      case ShareDoor.sendCopy:
        AnalyticsService.instance.shareDoorOpened('send_copy');
        await _openSendCopy();
      case ShareDoor.export:
        AnalyticsService.instance.shareDoorOpened('export');
        await _openExport();
    }
  }

  /// Send a copy: the link, the code and the QR, and the switch behind
  /// them ("Publish" lives only here).
  Future<void> _openSendCopy() async {
    if (ref.read(currentUserIdProvider) == null) {
      await showSignUpRequiredSheet(
        context,
        icon: Icons.filter_none_rounded,
        title: 'Sign up to send a copy',
        message: 'A copy travels as a link, a code or a QR code: whoever '
            'opens it gets their own copy of your plan. Links belong to an '
            'account. This trip stays on your phone and comes with you when '
            'you sign up.',
      );
      return;
    }
    final isOwner =
        ref.read(isTripOwnerProvider(widget.trip.id)).valueOrNull ?? false;
    final code =
        _trip.isPublic ? normalizeTripShareCode(_trip.shareCode) : null;
    final action =
        await showSendCopySheet(context, shareCode: code, isOwner: isOwner);
    if (action == null || !mounted) return;
    switch (action) {
      case SendCopyAction.publish:
        if (await _setTripPublished(true, announce: false) && mounted) {
          await _openSendCopy();
        }
      case SendCopyAction.sendLink:
        await _shareTripLink();
      case SendCopyAction.showQr:
        await _showTripQr();
      case SendCopyAction.copyCode:
        if (code == null) return;
        await Clipboard.setData(ClipboardData(text: 'TRIP-$code'));
        AppHaptics.success();
        if (mounted) {
          AppToast.success(context, 'Code copied: TRIP-$code');
        }
      case SendCopyAction.stopCopies:
        await _setTripPublished(false);
    }
  }

  /// Export: the itinerary PDF, the spreadsheet, or a route card of a day
  /// that has a route.
  Future<void> _openExport() async {
    final plans = ref.read(dayPlansProvider(widget.trip.id)).valueOrNull ??
        const <String, DayPlan>{};
    final choice = await showExportTripSheet(
      context,
      routedDays: routeCardDaysFor(_trip, plans.values),
    );
    if (choice == null || !mounted) return;
    switch (choice.kind) {
      case ExportKind.pdf:
        await _exportItinerary();
      case ExportKind.csv:
        await _exportCsv();
      case ExportKind.routeCard:
        final day = choice.day;
        if (day == null) return;
        // The map draws the day's route, then opens its share card.
        ref.read(routeCardRequestProvider.notifier).state = dayKey(day);
        await _openOnMap(day: day);
    }
  }

  Widget _buildLocationStreamBody({required bool hasWriteAccess}) {
    return StreamBuilder<List<SavedLocation>>(
      stream: _locationsStream,
      initialData: const [],
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            snapshot.data == null) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          debugPrint('Stream error: ${snapshot.error}');
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text('Error loading locations: ${snapshot.error}'),
            ),
          );
        }

        final tripLocations = [
          for (final loc in snapshot.data ?? const <SavedLocation>[])
            if (loc.tripId == widget.trip.id) loc,
        ];
        _allTripLocations = tripLocations;

        // Checklist step 2 progress: report this trip's live count (marks
        // the step at 3). Post-frame — never mutate providers during build —
        // and only when the count actually changed.
        final checklistCount = tripLocations.length;
        if (_isOverview && checklistCount != _lastReportedChecklistCount) {
          _lastReportedChecklistCount = checklistCount;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              ref
                  .read(checklistProvider.notifier)
                  .reportTripLocationCount(checklistCount);
            }
          });
        }

        final shown = _searchOpen && _searchQuery.isNotEmpty
            ? [
                for (final loc in tripLocations)
                  if (matchesSearchQuery(loc.name, _searchQuery)) loc,
              ]
            : tripLocations;

        // Keep a reference so the selection-mode AppBar can select all.
        // Compare by CONTENT: `shown` is a fresh list every build, so an
        // identity check was always true and its post-frame setState
        // re-ran this build on every frame (the whole screen rendered at
        // ~48 fps / 62 % CPU while idle, measured). The post-frame
        // setState exists only to refresh the AppBar's select-all state on
        // a real change.
        if (!_sameLocationIds(_currentTripLocations, shown)) {
          _currentTripLocations = shown;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() {});
          });
        }

        if (widget.day != null) {
          // A finished day keeps every place it had, visited or not.
          return _buildDayPage(_groupTrip(tripLocations, splitUnvisited: false),
              hasWriteAccess: hasWriteAccess);
        }
        final group = _groupTrip(tripLocations);
        if (widget.toSort) {
          return _buildToSortPage(group, hasWriteAccess: hasWriteAccess);
        }
        if (_searchOpen) {
          return _buildSearchResults(_groupTrip(shown),
              hasWriteAccess: hasWriteAccess);
        }
        return _buildOverview(group, hasWriteAccess: hasWriteAccess);
      },
    );
  }

  /// Normalizes a [DateTime] to midnight local time so two timestamps from
  /// the same calendar day compare equal.
  DateTime _dayKey(DateTime d) => DateTime(d.year, d.month, d.day);

  /// True when [day] is a calendar day strictly before today. Drives the
  /// past tense of folded day summaries only — places CAN be added to past
  /// days (logging where you actually went), so this no longer gates the
  /// add affordances.
  bool _isPastDay(DateTime day) =>
      _dayKey(day).isBefore(_dayKey(DateTime.now()));

  /// Day labels for this trip: "Day N" while it has no dates yet.
  DayLabeler get _labeler => DayLabeler.forTrip(_trip);

  /// True once the trip's last day has passed. An ended trip keeps its
  /// dates: no rescheduling, no adding or removing days — but places can
  /// still be added to the days it had.
  bool get _tripEnded {
    final last = _trip.endDate ?? _trip.startDate;
    return last != null && _dayKey(last).isBefore(_dayKey(DateTime.now()));
  }

  /// A trip shared with this user reaches the page from a list that carries
  /// only some of its columns, and the owner's arrival and departure times
  /// are not among them. Read them from the trip itself (members may) so
  /// the page shows what the owner set. Own and guest trips arrive whole.
  Future<void> _loadSharedTripTimes() async {
    final me = ref.read(currentUserIdProvider);
    if (me == null || me == widget.trip.userId) return;
    try {
      final whole =
          await ref.read(tripRepositoryProvider).getTripById(widget.trip.id);
      if (!mounted || whole == null) return;
      if (whole.arrivalMinute == _trip.arrivalMinute &&
          whole.departureMinute == _trip.departureMinute) {
        return;
      }
      setState(() => _tripOverride = _trip.copyWith(
            arrivalMinute: whole.arrivalMinute,
            departureMinute: whole.departureMinute,
          ));
    } catch (e) {
      debugPrint('_loadSharedTripTimes: $e');
    }
  }

  /// Opens the arrival / departure sheet (owner). The two times are part of
  /// the trip, so the page's copy of it follows every save. [add] opens the
  /// clock for that time at once (the "Add arrival time" line on a day).
  void _openTripTimes({TripTimeField? add}) {
    showTripTimesSheet(
      context,
      trip: _trip,
      openClockFor: add,
      onChanged: (changed) {
        if (!mounted) return;
        setState(() => _tripOverride = _trip.copyWith(
              arrivalMinute: changed.arrivalMinute,
              departureMinute: changed.departureMinute,
            ));
      },
    );
  }

  /// Under the trip's first day: when the traveller arrives. Under its
  /// last: when they leave. See [TripDayTimeLines].
  List<Widget> _buildDayTimeLines(DateTime day) {
    if (!TripDayTimeLines.appliesTo(_trip, day)) return const [];
    return [
      Consumer(builder: (context, ref, _) {
        final isOwner =
            ref.watch(isTripOwnerProvider(widget.trip.id)).valueOrNull ?? false;
        return TripDayTimeLines(
          trip: _trip,
          day: day,
          canEdit: isOwner && !_tripEnded,
          // A time not set yet: straight to the clock. One that is set:
          // the sheet, where it can be changed or removed.
          onEdit: (field) {
            final isSet = field == TripTimeField.arrival
                ? _trip.arrivalMinute != null
                : _trip.departureMinute != null;
            _openTripTimes(add: isSet ? null : field);
          },
        );
      }),
    ];
  }

  bool _busyRollover = false;

  /// Owner toggle for "carry unvisited places forward". Persists on the
  /// trip, then — when switched ON — runs the carry-over immediately so the
  /// effect is visible right away instead of at the next launch.
  Future<void> _setAutoRoll(bool enabled) async {
    if (_busyRollover) return;
    setState(() => _busyRollover = true);
    try {
      final updated = await ref
          .read(tripRepositoryProvider)
          .updateTrip(_trip.id, autoRollUnvisited: enabled);
      ref.invalidate(userTripsProvider);
      if (!mounted) return;
      setState(() => _tripOverride = updated);
      if (enabled) {
        final notice = await TripRolloverService.rollNow(ref, updated);
        if (!mounted) return;
        AppToast.success(
          context,
          notice == null
              ? 'On — unvisited places will move to the current day.'
              : notice.message,
          duration: notice == null ? null : const Duration(seconds: 5),
        );
      } else {
        AppToast.info(context, 'Off — places stay on their planned day.');
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context, 'Couldn\'t update this setting. $e');
      }
    } finally {
      if (mounted) setState(() => _busyRollover = false);
    }
  }

  /// Builds the full, gap-free list of dates to display: the contiguous span
  /// from the earliest to the latest date the trip touches — the trip's
  /// declared start..end range unioned with every scheduled location — with
  /// every in-between day filled in. That guarantees an empty interstitial
  /// day (e.g. Jan 2 between stops on Jan 1 and Jan 3) still gets a drop
  /// slot, even when the trip has no explicit date range. Sorted
  /// chronologically. See [contiguousTripDates] — the same helper drives the
  /// trip-plan bottom sheet so both surfaces show identical days.
  List<DateTime> _buildAllDates(List<SavedLocation> locations) {
    return contiguousTripDates([
      _trip.startDate,
      _trip.endDate,
      // Unscheduled rows (null dates) don't stretch the axis — they render
      // in the Unscheduled section, not on a day. Nulls are skipped.
      for (final loc in locations) ...[
        loc.scheduledDate,
        loc.scheduledEndDate,
      ],
    ]);
  }

  /// The trip's places, the way the pages show them: each day's in its
  /// saved order (the map's order) or the order they were added, oldest
  /// first; "To sort" newest first. Multi-day stays show on every day they
  /// cover (the same SavedLocation reused, so edits and drags still work by
  /// id). With [splitUnvisited], an ended trip's leftovers (never done,
  /// never skipped) leave their days for "Not visited".
  _TripGroups _groupTrip(List<SavedLocation> locations,
      {bool splitUnvisited = true}) {
    final unvisited = splitUnvisited && _tripEnded
        ? unvisitedPlaces([for (final l in locations) l.toLocationModel()])
        : const <LocationModel>[];
    final unvisitedIds = {for (final p in unvisited) p.id};
    final unvisitedRows =
        locations.where((l) => unvisitedIds.contains(l.id)).toList();

    final byDay = <DateTime, List<SavedLocation>>{};
    final unscheduled = <SavedLocation>[];
    for (final location in locations) {
      if (unvisitedIds.contains(location.id)) continue;
      final startRaw = location.scheduledDate;
      if (startRaw == null) {
        unscheduled.add(location);
        continue;
      }
      final start = _dayKey(startRaw);
      final end = _dayKey(location.scheduledEndDate ?? startRaw);
      // Step by calendar day (not Duration(days:1)) so keys stay on local
      // midnight across DST transitions and match _buildAllDates' slots.
      for (var d = start;
          !d.isAfter(end);
          d = DateTime(d.year, d.month, d.day + 1)) {
        byDay.putIfAbsent(d, () => []).add(location);
      }
    }

    unscheduled.sort(newestAddedFirst);
    final dayPlans =
        ref.watch(dayPlansProvider(widget.trip.id)).valueOrNull ?? const {};
    for (final entry in byDay.entries) {
      final ordered = orderByPlan(entry.value,
          id: (l) => l.id,
          addedAt: (l) => l.createdAt,
          plan: dayPlans[dayPlanKey(entry.key)]);
      entry.value
        ..clear()
        ..addAll(ordered);
    }

    return _TripGroups(
      allDates: _buildAllDates(locations),
      byDay: byDay,
      unscheduled: unscheduled,
      unvisited: unvisited,
      unvisitedRows: unvisitedRows,
    );
  }

  /// Day N of the trip (Day 1 = its first day).
  int _dayNumber(DateTime day) {
    final start = _trip.startDate;
    if (start == null) return 1;
    return daySpanDays(_dayKey(start), _dayKey(day)) + 1;
  }

  /// A day as the trip page names it: "SUN 14 APR", or "Day 3" while the
  /// trip has no dates.
  String _dayName(DateTime day) =>
      _labeler.tbd ? _labeler(day) : DateFormat('EEE d MMM').format(day);

  EdgeInsets get _bottomGap =>
      EdgeInsets.only(bottom: 40 + MediaQuery.paddingOf(context).bottom);

  /// The trip page (Lines board App-03): the trip's name, dates and how
  /// many days are in order; "To sort"; one short row per day with its
  /// little line of stops; then every day on the map.
  Widget _buildOverview(_TripGroups g, {required bool hasWriteAccess}) {
    final p = LinesPalette.of(context);
    final plans = ref.watch(dayPlansProvider(widget.trip.id)).valueOrNull ??
        const <String, DayPlan>{};
    final now = DateTime.now();
    final progress = tripProgressOf(_trip, _allTripLocations, plans, now);
    // Colour B: the day that wants you next carries a band in its colour:
    // today while the trip is on, else the first day still to put in
    // order, else the first day ahead with places.
    DateTime? bandDay;
    for (final day in g.allDates) {
      if (_labeler.isToday(day)) bandDay = day;
    }
    bandDay ??= g.allDates
        .where((day) =>
            _dayRowEnd(day, g.byDay[day] ?? const <SavedLocation>[], plans,
                hasWriteAccess: hasWriteAccess) ==
            DayRowEnd.optimize)
        .firstOrNull;
    bandDay ??= g.allDates
        .where(
            (day) => !_isPastDay(day) && (g.byDay[day] ?? const []).isNotEmpty)
        .firstOrNull;
    return CustomScrollView(
      key: _listViewportKey,
      controller: _listScrollController,
      slivers: [
        SliverToBoxAdapter(child: _buildPageHeader()),
        SliverToBoxAdapter(child: _buildTripTitle(progress, now)),
        // Endorsement: how many people copied this trip, for the owner
        // only and only once it's non-zero.
        SliverToBoxAdapter(child: _buildCopyEndorsement()),
        SliverToBoxAdapter(
          child: BuddyNudgeRow(
            tripId: widget.trip.id,
            ownerId: widget.trip.userId,
            onInvite: _openPlanTogether,
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          sliver: SliverList.list(children: [
            if (autoRollOfferDue(ref, _trip,
                isOwner: ref
                        .watch(isTripOwnerProvider(widget.trip.id))
                        .valueOrNull ??
                    false))
              AutoRollOffer(
                trip: _trip,
                onTurnOn: () async {
                  await _setAutoRoll(true);
                  return _trip.autoRollUnvisited;
                },
              ),
            if (g.unvisited.isNotEmpty) ...[
              NotVisitedRow(
                count: g.unvisited.length,
                canEdit: hasWriteAccess,
                onReview: () => showUnvisitedPlacesSheet(context,
                    trip: _trip, places: g.unvisited),
              ),
              const SizedBox(height: 8),
            ],
            ToSortRow(
              count: g.unscheduled.length,
              onOpen: _openToSort,
              onAdd: hasWriteAccess ? _showAddLocationDialog : null,
              onSort: hasWriteAccess && _allTripLocations.length >= 2
                  ? _openAutoPlan
                  : null,
            ),
            const SizedBox(height: 4),
            for (final day in g.allDates)
              _buildDayRow(day, g.byDay[day] ?? const <SavedLocation>[], plans,
                  hasWriteAccess: hasWriteAccess,
                  band: day == bandDay,
                  footer: _dayFooter(day, g, hasWriteAccess: hasWriteAccess)),
            if (hasWriteAccess && !_tripEnded && g.allDates.isNotEmpty)
              AddDayRow(
                label: _addDayLabel(g.allDates),
                onTap: () => _addTripDayAtEnd(g.allDates),
              ),
            if (_allTripLocations.isNotEmpty) ...[
              const SizedBox(height: 20),
              SizedBox(
                height: 52,
                child: OutlinedButton.icon(
                  key: const ValueKey('all-days-on-map'),
                  onPressed: _openingMap ? null : _openAllDaysOnMap,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: p.actionText,
                    side: BorderSide(color: p.actionLine, width: 2),
                  ),
                  icon: Icon(Icons.map_outlined, size: 20, color: p.actionText),
                  label: Text('ALL DAYS ON THE MAP',
                      style: LinesType.button(p.actionText, size: 16)),
                ),
              ),
            ],
            _buildEndLinks(g, hasWriteAccess: hasWriteAccess),
          ]),
        ),
        SliverPadding(padding: _bottomGap),
      ],
    );
  }

  /// "+ ADD DAY 5 · THU 18 APR" (or "Add Day 5" without dates).
  String _addDayLabel(List<DateTime> allDates) {
    final last = allDates.last;
    final next = DateTime(last.year, last.month, last.day + 1);
    final n = allDates.length + 1;
    return _labeler.tbd
        ? 'Add day $n'
        : 'Add day $n · ${DateFormat('EEE d MMM').format(next)}';
  }

  /// What a day's row asks for under its line (flow A): the places a
  /// passed day missed, "Move to tomorrow" in today's evening, or Remove
  /// day on an empty last day.
  Widget? _dayFooter(DateTime day, _TripGroups g,
      {required bool hasWriteAccess}) {
    if (hasWriteAccess) {
      final missed = missedForDay(_trip, _allTripLocations, day,
          now: ref.watch(pinClockProvider));
      if (missed != null) {
        return MissedDayBox(
          key: ValueKey('missed-day-${_dayNumber(day)}'),
          count: missed.rows.length,
          color: _dayColor(day),
          toTomorrow: missed.toTomorrow,
          onMove: () => moveMissedPlaces(context, ref,
              trip: _trip, rows: missed.rows, to: missed.to),
        );
      }
    }
    final isLast = g.allDates.isNotEmpty && day == g.allDates.last;
    if (isLast &&
        hasWriteAccess &&
        !_tripEnded &&
        g.allDates.length > 1 &&
        (g.byDay[day] ?? const <SavedLocation>[]).isEmpty) {
      return Align(
        alignment: Alignment.centerLeft,
        child: LinesQuietLink(
          key: const ValueKey('remove-last-day'),
          label: 'Remove day',
          onPressed: () => _removeLastTripDay(g.allDates),
        ),
      );
    }
    return null;
  }

  /// The rare actions, quiet at the end of the trip page (flow A, board
  /// A4): sort every day again, duplicate, delete, or leave a shared trip.
  Widget _buildEndLinks(_TripGroups g, {required bool hasWriteAccess}) {
    final isOwner =
        ref.watch(isTripOwnerProvider(widget.trip.id)).valueOrNull ?? false;
    final signedIn = ref.watch(currentUserIdProvider) != null;
    final scheduled = _allTripLocations.length - g.unscheduled.length;
    final links = <Widget>[
      if (hasWriteAccess &&
          !_tripEnded &&
          g.unscheduled.isEmpty &&
          scheduled >= 2)
        LinesQuietLink(
          key: const ValueKey('trip-sort-again'),
          label: 'Sort all days again',
          onPressed: _openAutoPlan,
        ),
      if (isOwner)
        LinesQuietLink(
          key: const ValueKey('trip-duplicate'),
          label: 'Duplicate trip',
          onPressed: _duplicateTrip,
        ),
      if (isOwner)
        LinesQuietLink(
          key: const ValueKey('trip-delete'),
          label: 'Delete trip',
          destructive: true,
          onPressed: _deleteTrip,
        )
      else if (signedIn)
        LinesQuietLink(
          key: const ValueKey('trip-leave'),
          label: 'Leave trip',
          destructive: true,
          onPressed: _leaveTrip,
        ),
    ];
    if (links.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Wrap(spacing: 12, runSpacing: 0, children: links),
    );
  }

  Future<void> _duplicateTrip() async {
    final copy = await duplicateTrip(context, ref, _trip);
    if (copy == null || !mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => TripDetailsScreen(trip: copy)),
    );
  }

  Future<void> _deleteTrip() async {
    final done = await deleteOrLeaveTrips(context, ref, own: [_trip]);
    if (done && mounted) Navigator.of(context).pop();
  }

  Future<void> _leaveTrip() async {
    final done = await deleteOrLeaveTrips(context, ref, shared: [_trip]);
    if (done && mounted) Navigator.of(context).pop();
  }

  /// The trip page's top row: back; Find a place, who plans it and Share.
  /// While finding a place, the search field instead.
  Widget _buildPageHeader() {
    final p = LinesPalette.of(context);
    if (_searchOpen) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('trip-search-field'),
                controller: _searchController,
                autofocus: true,
                cursorOpacityAnimates: false,
                textInputAction: TextInputAction.search,
                decoration: const InputDecoration(
                  hintText: 'Find a place on this trip',
                  prefixIcon: Icon(Icons.search_rounded),
                  isDense: true,
                ),
                onChanged: (v) =>
                    setState(() => _searchQuery = v.trim().toLowerCase()),
              ),
            ),
            TextButton(
              key: const ValueKey('trip-search-done'),
              onPressed: _closeSearch,
              child: Text('DONE', style: LinesType.button(p.ink, size: 15)),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
      child: Row(
        children: [
          IconButton(
            key: const ValueKey('trip-page-back'),
            onPressed: () => Navigator.pop(context),
            icon: Icon(Icons.arrow_back_rounded, color: p.ink),
            tooltip: 'Back',
          ),
          const Spacer(),
          // Flow A: finding a place is a button of its own (it left the
          // trip menu, which is gone).
          IconButton(
            key: const ValueKey('trip-search'),
            onPressed: () => setState(() => _searchOpen = true),
            icon: Icon(Icons.search_rounded, color: p.ink, size: 26),
            tooltip: 'Find a place',
          ),
          const SizedBox(width: 2),
          _buildShareControl(),
          const SizedBox(width: 12),
        ],
      ),
    );
  }

  void _closeSearch() {
    _searchController.clear();
    setState(() {
      _searchOpen = false;
      _searchQuery = '';
    });
  }

  /// The trip's name, big; its dates and places; how many days are in
  /// order; its description.
  Widget _buildTripTitle(TripProgress progress, DateTime now) {
    final p = LinesPalette.of(context);
    final chip = daysInOrderLabel(progress);
    final description = _trip.description?.trim() ?? '';
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              _trip.name.toUpperCase(),
              key: const ValueKey('trip-page-name'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: LinesType.title(p.ink, size: 46).copyWith(height: 1.0),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: _buildFactsLine(progress, now)),
              if (chip != null) ...[
                const SizedBox(width: 8),
                LinesOutlineChip(chip,
                    key: const ValueKey('trip-page-in-order')),
              ],
            ],
          ),
          if (description.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(description, style: LinesType.body(p.quiet, size: 14)),
          ],
        ],
      ),
    );
  }

  /// Under the name: the dates and how many places. For the owner the
  /// dates are a button (flow A, board A3) that opens "The trip", where
  /// everything about the trip itself lives (name, dates, times, the
  /// morning note, missed places).
  Widget _buildFactsLine(TripProgress progress, DateTime now) {
    final p = LinesPalette.of(context);
    final places = progress.places == 0
        ? 'no places yet'
        : '${progress.places} place${progress.places == 1 ? '' : 's'}';
    final isOwner =
        ref.watch(isTripOwnerProvider(widget.trip.id)).valueOrNull ?? false;
    final dates = tripDatesLabel(_trip, _dayKey(now));
    if (!isOwner) {
      return Text('$dates · $places',
          key: const ValueKey('trip-page-facts'),
          style: LinesType.body(p.quiet, size: 15));
    }
    final label = _trip.isUndated ? 'No dates yet · Set dates' : dates;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [
        Semantics(
          button: true,
          label: 'The trip: $label',
          excludeSemantics: true,
          child: Material(
            color: p.pale,
            borderRadius: BorderRadius.circular(4),
            child: InkWell(
              key: const ValueKey('trip-page-dates'),
              onTap: _openTheTrip,
              borderRadius: BorderRadius.circular(4),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 36),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.calendar_today_rounded,
                          size: 16, color: p.actionText),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(label.toUpperCase(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: LinesType.heading(p.actionText, size: 17)
                                .copyWith(height: 1.1)),
                      ),
                      Icon(Icons.chevron_right_rounded,
                          size: 20, color: p.actionText),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        Text(places,
            key: const ValueKey('trip-page-facts'),
            style: LinesType.body(p.quiet, size: 15)),
      ],
    );
  }

  /// "The trip" (board A5); a CHANGE in it runs here, on the page's own
  /// copy of the trip.
  Future<void> _openTheTrip() async {
    final action = await showTheTripSheet(
      context,
      trip: _trip,
      ended: _tripEnded,
      onAutoRoll: (on) async {
        await _setAutoRoll(on);
        return _trip.autoRollUnvisited == on;
      },
    );
    if (action == null || !mounted) return;
    if (action == TheTripAction.times) {
      _openTripTimes();
      return;
    }
    final run = switch (action) {
      TheTripAction.name => editTripName,
      TheTripAction.dates => changeTripDates,
      TheTripAction.setDates => setTripStartDate,
      _ => switchTripToNoDates,
    };
    final updated = await run(context, ref, _trip);
    if (updated != null && mounted) setState(() => _tripOverride = updated);
  }

  /// Whether a day's places are a route: its plan is routed and nobody
  /// joined the day since.
  bool _dayRouted(List<SavedLocation> locations, DayPlan? plan) {
    final remaining = [
      for (final l in locations)
        if (!l.isDone && !l.isSkipped) l.id,
    ];
    return plan != null &&
        plan.routed &&
        joinedSinceRouted(plan, remaining).isEmpty;
  }

  /// What sits at the end of a day's row: Optimize while its places are
  /// not in order, + while it has none, else the arrow.
  DayRowEnd _dayRowEnd(
    DateTime day,
    List<SavedLocation> locations,
    Map<String, DayPlan> plans, {
    required bool hasWriteAccess,
  }) {
    if (locations.isEmpty) {
      return hasWriteAccess ? DayRowEnd.add : DayRowEnd.open;
    }
    final routed = _dayRouted(locations, plans[dayPlanKey(day)]);
    final toOrder = locations
        .where((l) => !l.isDone && !l.isSkipped && !l.isAccommodation)
        .length;
    if (hasWriteAccess && !_isPastDay(day) && !routed && toOrder >= 2) {
      return DayRowEnd.optimize;
    }
    return DayRowEnd.open;
  }

  /// One day on the trip page; see [DayRow]. [band] gives it the pale
  /// band in its colour (the day that wants you next).
  Widget _buildDayRow(
    DateTime day,
    List<SavedLocation> locations,
    Map<String, DayPlan> plans, {
    required bool hasWriteAccess,
    bool band = false,
    Widget? footer,
  }) {
    final plan = plans[dayPlanKey(day)];
    final isPast = _isPastDay(day);
    final routed = _dayRouted(locations, plan);
    final routeLine =
        routed ? _dayRouteLine(day, locations, plan, isPast: isPast) : null;
    final end =
        _dayRowEnd(day, locations, plans, hasWriteAccess: hasWriteAccess);
    final p = LinesPalette.of(context);
    return DayRow(
      tint: band ? p.dayTint(_dayNumber(day) - 1) : null,
      number: _dayNumber(day),
      color: _dayColor(day),
      title: _dayName(day),
      isToday: _labeler.isToday(day),
      line: dayRowLine(
        places: locations.length,
        done: locations.where((l) => l.isDone).length,
        routed: routed,
        routeLine: routeLine,
        isPast: isPast,
      ),
      done: [for (final l in locations) l.isDone],
      routed: routed,
      end: end,
      onTap: () => _openDay(day),
      onOptimize: () => _optimizeDay(day),
      onAdd: () => _showAddLocationForDate(day),
      footer: footer,
    );
  }

  /// The top row of a day's page and of To sort: back, the trip's name,
  /// and [actions] (Select places, the map).
  Widget _buildSubPageHeader({List<Widget> actions = const [], Color? tint}) {
    final p = LinesPalette.of(context);
    return Container(
      color: tint,
      padding: const EdgeInsets.fromLTRB(4, 8, 16, 4),
      child: Row(
        children: [
          IconButton(
            key: const ValueKey('trip-page-back'),
            onPressed: () => Navigator.pop(context),
            icon: Icon(Icons.arrow_back_rounded, color: p.ink),
            tooltip: 'Back',
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              _trip.name.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: LinesType.heading(p.ink, size: 20),
            ),
          ),
          for (var i = 0; i < actions.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            actions[i],
          ],
        ],
      ),
    );
  }

  /// "Select places" on a page of stops: picking several to move or
  /// delete starts here (Sam, 2026-12-16: a long press on a stop carries
  /// it now, so it no longer starts selecting).
  Widget _selectButton() => _squareButton(
        key: const ValueKey('page-select'),
        icon: Icons.checklist_rounded,
        tooltip: 'Select places',
        onPressed: () {
          AppHaptics.light();
          _selectedNotifier.state = {};
          ref.read(mapListSelectingProvider.notifier).state = false;
          _selectionModeNotifier.state = true;
        },
      );

  /// A square outlined button, as the map button on a day's page.
  Widget _squareButton({
    required Key key,
    required IconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
    bool busy = false,
  }) {
    final p = LinesPalette.of(context);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(4),
      side: BorderSide(color: p.ink, width: 2),
    );
    return Tooltip(
      message: tooltip,
      child: Material(
        key: key,
        color: p.surface,
        shape: shape,
        child: InkWell(
          onTap: onPressed,
          customBorder: shape,
          child: Semantics(
            button: true,
            label: tooltip,
            excludeSemantics: true,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Center(
                child: busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(icon, color: p.ink, size: 22),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// A day's own page (Lines App-06 / App-09).
  Widget _buildDayPage(_TripGroups g, {required bool hasWriteAccess}) {
    final day = _dayKey(widget.day!);
    return CustomScrollView(
      key: _listViewportKey,
      controller: _listScrollController,
      slivers: [
        if (!_selectionMode)
          SliverToBoxAdapter(
            // Colour B: the header shares the day title's band.
            child: _buildSubPageHeader(
                tint: LinesPalette.of(context).dayTint(_dayNumber(day) - 1),
                actions: [
                  if ((g.byDay[day] ?? const <SavedLocation>[]).isNotEmpty)
                    _selectButton(),
                  _squareButton(
                    key: const ValueKey('day-page-map'),
                    icon: Icons.map_outlined,
                    tooltip: 'See this day on the map',
                    busy: _openingMap,
                    onPressed: _openingMap ? null : () => _openOnMap(day: day),
                  ),
                ]),
          ),
        SliverToBoxAdapter(
          child: _buildDateSection(day, g.byDay[day] ?? const <SavedLocation>[],
              hasWriteAccess: hasWriteAccess, page: true),
        ),
        SliverPadding(padding: _bottomGap),
      ],
    );
  }

  /// The trip's places on no day yet, with the two ways to put them on
  /// days: Sort into days (spread by where they are) or all on one day.
  Widget _buildToSortPage(_TripGroups g, {required bool hasWriteAccess}) {
    final p = LinesPalette.of(context);
    final rows = g.unscheduled;
    final n = rows.length;
    return CustomScrollView(
      key: _listViewportKey,
      controller: _listScrollController,
      slivers: [
        if (!_selectionMode)
          SliverToBoxAdapter(
            child: _buildSubPageHeader(actions: [if (n > 0) _selectButton()]),
          ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          sliver: SliverList.list(children: [
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('TO SORT',
                      key: const ValueKey('to-sort-title'),
                      style: LinesType.title(p.ink, size: 30)
                          .copyWith(height: 1.05)),
                  const SizedBox(height: 3),
                  Text(
                    n == 0
                        ? 'Nothing waiting'
                        : '$n place${n == 1 ? '' : 's'} on no day yet',
                    style: LinesType.body(p.quiet, size: 14),
                  ),
                ],
              ),
            ),
            if (hasWriteAccess && n > 0) ...[
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: FilledButton.icon(
                        key: const ValueKey('to-sort-sort-into-days'),
                        onPressed: _openAutoPlan,
                        icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                        label: const Text('SORT INTO DAYS'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    height: 48,
                    child: OutlinedButton(
                      key: const ValueKey('to-sort-one-day'),
                      onPressed: () => _scheduleAllUnscheduled(rows),
                      child: const Text('ALL ON ONE DAY'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Text(
                  'Sort into days spreads them over the trip by where they '
                  'are. Open a place to put it on a day yourself.',
                  style: LinesType.body(p.quiet, size: 13),
                ),
              ),
            ],
            const SizedBox(height: 16),
            for (var i = 0; i < n; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _buildLocationCard(rows[i], i, rows,
                  hasWriteAccess: hasWriteAccess),
            ],
            if (hasWriteAccess)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const ValueKey('to-sort-add-place'),
                  onPressed: _showAddLocationDialog,
                  icon: Icon(Icons.add_rounded, color: p.ink),
                  label: Text('ADD A PLACE',
                      style: LinesType.button(p.ink, size: 15)),
                ),
              ),
          ]),
        ),
        SliverPadding(padding: _bottomGap),
      ],
    );
  }

  /// "Find a place": the matches with their full cards, under their days.
  Widget _buildSearchResults(_TripGroups g, {required bool hasWriteAccess}) {
    final p = LinesPalette.of(context);
    final days = [
      for (final d in g.allDates)
        if ((g.byDay[d] ?? const <SavedLocation>[]).isNotEmpty) d,
    ];
    final nothing =
        days.isEmpty && g.unscheduled.isEmpty && g.unvisitedRows.isEmpty;
    Widget loose(String title, List<SavedLocation> rows) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: LinesType.eyebrow(p.quiet)),
              const SizedBox(height: 8),
              for (var i = 0; i < rows.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                _buildLocationCard(rows[i], i, rows,
                    hasWriteAccess: hasWriteAccess),
              ],
            ],
          ),
        );
    return CustomScrollView(
      key: _listViewportKey,
      controller: _listScrollController,
      slivers: [
        if (!_selectionMode) SliverToBoxAdapter(child: _buildPageHeader()),
        if (_searchQuery.isEmpty || nothing)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
              child: Text(
                _searchQuery.isEmpty
                    ? "Type a place's name."
                    : 'No place on this trip matches '
                        '"${_searchController.text.trim()}".',
                key: const ValueKey('trip-search-empty'),
                style: LinesType.body(p.quiet, size: 15),
              ),
            ),
          )
        else ...[
          if (g.unscheduled.isNotEmpty)
            SliverToBoxAdapter(child: loose('TO SORT', g.unscheduled)),
          if (g.unvisitedRows.isNotEmpty)
            SliverToBoxAdapter(child: loose('NOT VISITED', g.unvisitedRows)),
          for (final d in days)
            SliverToBoxAdapter(
              child: _buildDateSection(d, g.byDay[d]!,
                  hasWriteAccess: hasWriteAccess),
            ),
        ],
        SliverPadding(padding: _bottomGap),
      ],
    );
  }

  Widget _buildCopyEndorsement() {
    final theme = Theme.of(context);
    final count = widget.trip.copyCount;
    final isOwner =
        ref.watch(isTripOwnerProvider(widget.trip.id)).valueOrNull ?? false;
    if (!isOwner || count <= 0) return const SizedBox.shrink();

    const gold = Color(0xFFF5A623);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          gradient: LinearGradient(
            colors: [
              gold.withValues(alpha: 0.16),
              gold.withValues(alpha: 0.05),
            ],
          ),
          border: Border.all(color: gold.withValues(alpha: 0.45)),
        ),
        child: Row(
          children: [
            const Icon(Icons.favorite_rounded, color: gold, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '$count traveler${count == 1 ? '' : 's'} ',
                      style: const TextStyle(
                          color: gold, fontWeight: FontWeight.w800),
                    ),
                    TextSpan(
                      text: 'loved this trip and made it their own',
                    ),
                  ],
                ),
                style: theme.textTheme.bodyMedium
                    ?.copyWith(fontWeight: FontWeight.w500),
              ),
            ),
            const Icon(Icons.auto_awesome_rounded, color: gold, size: 16),
          ],
        ),
      ),
    );
  }

  /// Publish / unpublish from the trip page. Confirms first (publishing is
  /// privacy-affecting; unpublishing revokes every code holder). The server
  /// mints the code on first publish and keeps it across re-publishes.
  ///
  /// Returns whether the change was made. [announce] false skips the toast
  /// (the share button opens the share sheet instead).
  Future<bool> _setTripPublished(bool goPublic, {bool announce = true}) async {
    final trip = _trip;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(goPublic ? 'Make this trip public?' : 'Make it private?'),
        content: Text(
          goPublic
              ? 'You\'ll get a share link and code. Anyone with either '
                  'can copy "${trip.name}" as their own trip — they never see your '
                  'name, your edits, or your progress, and you can turn '
                  'this off any time.'
              : 'People who have your link or code will no longer be able '
                  'to copy this trip, and itinerary links sent with route '
                  'cards stop working. Making it public again restores the '
                  'same link and code.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(goPublic ? 'Publish' : 'Go private'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return false;
    try {
      final code = await ref
          .read(tripRepositoryProvider)
          .setTripPublic(trip.id, goPublic);
      ref.invalidate(userTripsProvider);
      if (!mounted) return false;
      setState(() {
        _tripOverride = trip.copyWith(
          isPublic: goPublic,
          shareCode: goPublic ? (code ?? trip.shareCode) : trip.shareCode,
        );
      });
      if (announce) {
        AppToast.success(
            context,
            goPublic
                ? 'Trip published — tap the code to copy it'
                : 'Trip is private again');
      }
      return true;
    } catch (e) {
      debugPrint('setTripPublic failed: $e');
      if (mounted) {
        AppToast.error(
            context, 'Could not update sharing. Check your connection.');
      }
      return false;
    }
  }

  Future<void> _removeLastTripDay(List<DateTime> allDates) async {
    final range = await TripDayService.removeLastDay(
      context,
      ref,
      trip: _trip,
      days: allDates,
    );
    if (range != null && mounted) {
      setState(() {
        _tripOverride =
            _trip.copyWith(startDate: range.start, endDate: range.end);
      });
    }
  }

  Future<void> _addTripDayAtEnd(List<DateTime> allDates) async {
    final range = await TripDayService.addDayAtEnd(
      context,
      ref,
      trip: _trip,
      days: allDates,
    );
    if (range != null && mounted) {
      setState(() {
        _tripOverride =
            _trip.copyWith(startDate: range.start, endDate: range.end);
      });
    }
  }

  /// Bulk "put all on one day": the user picks a day and every unscheduled
  /// place lands on it — however many that is (their call; the optimizer's
  /// over-cap dialog will speak up later if it's too many to route). Runs
  /// the shared same-day duplicate guard once for the whole batch and
  /// writes through the batch path (one Hive commit, one upsert).
  Future<void> _scheduleAllUnscheduled(List<SavedLocation> rows) async {
    if (rows.isEmpty) return;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final all =
        ref.read(savedLocationsProvider).valueOrNull ?? const <SavedLocation>[];
    final tripRows = all.where((l) => l.tripId == widget.trip.id);
    final highlighted = {
      for (final l in tripRows)
        if (l.scheduledDate != null) _dayKey(l.scheduledDate!)
    };
    final DateTime? picked;
    if (_labeler.tbd) {
      picked = await showTripDayPicker(
        context,
        days: _buildAllDates(tripRows.toList()),
        labeler: _labeler,
        marked: highlighted,
        title: 'Schedule on which day?',
      );
    } else {
      // Past days of the trip are pickable too (logging where you went).
      final tripStart = _trip.startDate;
      final earliest = tripStart != null && tripStart.isBefore(today)
          ? _dayKey(tripStart)
          : today;
      picked = await DatePickerUtils.showCustomDatePicker(
        context: context,
        initialDate:
            tripStart != null && !tripStart.isBefore(today) ? tripStart : today,
        firstDate: earliest,
        lastDate: DateTime(now.year + 5),
        highlightedDates: highlighted,
        title: 'Schedule on which day?',
        confirmLabel: 'Schedule on',
      );
    }
    if (picked == null || !mounted) return;
    final day = _dayKey(picked);

    final dup = filterSameDayDuplicates(
      moving: rows.map(placeKeyOfSaved),
      occupantsOnDay: tripRows
          .where((l) =>
              l.scheduledDate != null &&
              !rows.any((r) => r.id == l.id) &&
              l.isActiveOnDate(day))
          .map(placeKeyOfSaved),
    );
    final allowed = rows.where((r) => dup.allowedIds.contains(r.id)).toList();
    if (allowed.isEmpty) {
      AppToast.warning(
          context, 'All of these are already on ${_labeler(day)}.');
      return;
    }
    try {
      await ref.read(locationRepositoryProvider).updateLocationsBatch({
        for (final r in allowed)
          r.id: {
            'scheduled_date': day.toIso8601String(),
            'scheduled_end_date': null,
          },
      });
      if (!mounted) return;
      final skipped = rows.length - allowed.length;
      AppToast.success(
        context,
        '${allowed.length} ${allowed.length == 1 ? 'place' : 'places'} '
        'scheduled on ${_labeler(day)}'
        '${skipped > 0 ? ' · $skipped already there, skipped' : ''}.',
        duration: const Duration(seconds: 4),
      );
    } catch (e) {
      debugPrint('scheduleAllUnscheduled failed: $e');
      if (!mounted) return;
      AppToast.error(context, "Couldn't schedule them. Try again.");
    }
  }

  /// A day with its stops on the day's line. With [page] it is the whole
  /// of a day's own page (Lines App-06 / App-09): the big title, the note
  /// before the day is a route, "Add a place", then Optimize. Without, it
  /// is a day among the search results.
  Widget _buildDateSection(
    DateTime day,
    List<SavedLocation> locations, {
    required bool hasWriteAccess,
    bool page = false,
  }) {
    final labeler = _labeler;
    // Adding is allowed on any day, past ones included — the heading's
    // summary just switches to the past tense.
    final canAddHere = hasWriteAccess;
    final isPast = _isPastDay(day);
    final isToday = labeler.isToday(day);

    // [locations] arrives in the day's saved order (see _groupTrip), the
    // same order the map shows.
    final displayLocations = locations;
    // A routed day numbers its stops the way the map does; a day that is
    // not a route has no numbers.
    final plan = (ref.watch(dayPlansProvider(widget.trip.id)).valueOrNull ??
        const <String, DayPlan>{})[dayPlanKey(day)];
    final holds = holdsOf(plan);
    final numbers = plan != null && plan.routed
        ? routeNumbers([
            for (final l in displayLocations)
              if (!l.isDone && !l.isSkipped) l.id,
          ], plan.startRef)
        : null;
    final routeLine =
        _dayRouteLine(day, displayLocations, plan, isPast: isPast);
    final dayColor = _dayColor(day);

    return Padding(
      padding: const EdgeInsets.only(top: 16, left: 16, right: 16),
      // DragTarget around the whole day so users can drop on either the
      // header or anywhere inside the section (including the empty
      // placeholder for a day with no locations yet).
      child: DragTarget<SavedLocation>(
        onWillAcceptWithDetails: (details) {
          if (!hasWriteAccess) return false;
          // Reject re-drops onto the same day to keep highlight feedback
          // honest and avoid a no-op write. A row dragged out of the
          // Unscheduled bucket (null date) is welcome on ANY day.
          final src = details.data.scheduledDate;
          if (src == null) return true;
          return _dayKey(src) != day;
        },
        onAcceptWithDetails: (details) =>
            _moveLocationToDate(details.data, day),
        builder: (context, candidate, rejected) {
          final highlighted = candidate.isNotEmpty;
          return AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              // Unmistakable drop target, in the day's colour.
              color: highlighted
                  ? dayColor.withValues(alpha: 0.12)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: highlighted ? dayColor : Colors.transparent,
                width: 2,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (page)
                  _buildDayPageTitle(day, locations,
                      dayColor: dayColor,
                      routeLine: routeLine,
                      routed: numbers != null,
                      plan: plan,
                      isPast: isPast,
                      isToday: isToday)
                else
                  _buildDayHeading(
                    day,
                    locations,
                    dayColor: dayColor,
                    routeLine: routeLine,
                    routed: numbers != null,
                    isPast: isPast,
                    isToday: isToday,
                    canAdd: canAddHere,
                  ),
                // Lines up with the summary under the date (badge + gap).
                ReorderedByLine(
                  tripId: widget.trip.id,
                  ownerId: widget.trip.userId,
                  day: day,
                  plan: plan,
                  canEdit: hasWriteAccess,
                  padding: EdgeInsets.only(left: page ? 52 : 38),
                ),
                ..._buildDayTimeLines(day),
                if (page &&
                    numbers == null &&
                    hasWriteAccess &&
                    !isPast &&
                    locations
                            .where((l) =>
                                !l.isDone && !l.isSkipped && !l.isAccommodation)
                            .length >=
                        2) ...[
                  const SizedBox(height: 14),
                  NoRouteNote(color: dayColor),
                ],
                ...[
                  const SizedBox(height: 12),
                  if (locations.isEmpty && page)
                    Padding(
                      padding: const EdgeInsets.only(left: 4, bottom: 4),
                      child: Text(
                        isPast
                            ? 'Nothing was planned on this day.'
                            : 'No places on this day yet.',
                        style: LinesType.body(LinesPalette.of(context).quiet,
                            size: 15),
                      ),
                    )
                  else if (locations.isEmpty)
                    canAddHere
                        ? InkWell(
                            onTap: () => _showAddLocationForDate(day),
                            borderRadius: BorderRadius.circular(10),
                            child: _buildEmptyDayPlaceholder(
                                highlighted: highlighted, canAdd: true),
                          )
                        : _buildEmptyDayPlaceholder(highlighted: highlighted)
                  else
                    ListView.separated(
                      shrinkWrap: true,
                      // Zero, or the list adds the phone's bottom inset
                      // under the day's last stop.
                      padding: EdgeInsets.zero,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: displayLocations.length,
                      // Rows touch, so their pieces of line join up.
                      separatorBuilder: (context, index) =>
                          const SizedBox.shrink(),
                      // displayLocations everywhere (card, index, group) so
                      // the detail sheet's swipe-through order matches the
                      // screen.
                      itemBuilder: (context, index) =>
                          StopReorderTarget<SavedLocation>(
                        // Drag inside the day (flow plan, step 3). Off while
                        // searching: the list then hides stops.
                        enabled: hasWriteAccess &&
                            !_selectionMode &&
                            _searchQuery.isEmpty,
                        index: index,
                        indexOf: (d) =>
                            displayLocations.indexWhere((l) => l.id == d.id),
                        onMove: (d, {required after}) => _reorderInDay(
                          day,
                          displayLocations,
                          moved: d,
                          target: displayLocations[index],
                          after: after,
                        ),
                        child: _buildLocationCard(
                          displayLocations[index],
                          index,
                          displayLocations,
                          day: day,
                          hasWriteAccess: hasWriteAccess,
                          routeNumber: numbers?[displayLocations[index].id],
                          hold: holds[displayLocations[index].id],
                          line: StopLine(
                            color: dayColor,
                            routed: numbers != null,
                            first: index == 0,
                            last: index == displayLocations.length - 1,
                          ),
                        ),
                      ),
                    ),
                  if (page && canAddHere)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        key: const ValueKey('day-page-add-place'),
                        onPressed: () => _showAddLocationForDate(day),
                        icon: Icon(Icons.add_rounded,
                            color: LinesPalette.of(context).ink),
                        label: Text('ADD A PLACE',
                            style: LinesType.button(
                                LinesPalette.of(context).ink,
                                size: 15)),
                      ),
                    ),
                  if (locations.isNotEmpty && page)
                    ..._optimizeUnderDay(day, displayLocations, plan,
                        hasWriteAccess: hasWriteAccess,
                        isPast: isPast,
                        dayColor: dayColor),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  /// Under a day's stops: "Optimize Day 3", and after it the card that
  /// compares with the order the day had, with "See it on the map" (flow
  /// plan, step 3). While the card shows it stands in for the button. Not
  /// on a past day, and not for view-only members.
  List<Widget> _optimizeUnderDay(
    DateTime day,
    List<SavedLocation> stops,
    DayPlan? plan, {
    required bool hasWriteAccess,
    required bool isPast,
    required Color dayColor,
  }) {
    if (!hasWriteAccess || isPast) return const [];
    final remaining = [
      for (final l in stops)
        if (!l.isDone && !l.isSkipped) l,
    ];
    final tripId = widget.trip.id;
    final shown = OptimizeResultCard.showing(ref,
        tripId: tripId, day: day, screen: 'trip');
    if (shown != null) {
      final session = ref.watch(tripStartTimeOverrideProvider);
      final startMinute = dayStartMinute(
        planStart: plan?.startMinute,
        sessionStart:
            session == null ? null : session.hour * 60 + session.minute,
        now: DateTime.now(),
        day: day,
        arrivalStart: arrivalDayStart(_trip, day),
      );
      final summary =
          (ref.watch(dayRouteSummariesProvider(tripId)).valueOrNull ??
              const <String, DayRouteSummary>{})[dayPlanKey(day)];
      return [
        OptimizeResultCard(
          tripId: tripId,
          day: day,
          screen: 'trip',
          stays: _staysAndWaits(plan, remaining, startMinute, summary),
          startMinute: startMinute,
          onSeeOnMap: () => _seeDayOnMap(day),
          margin: const EdgeInsets.only(top: 12),
          color: dayColor,
        ),
      ];
    }
    return [
      OptimizeDayButton(
        day: day,
        dayLabel: 'Day ${_dayNumber(day)}',
        stopCount: remaining.where((l) => !l.isAccommodation).length,
        routed: plan?.routed ?? false,
        joinedSince:
            joinedSinceRouted(plan, [for (final l in remaining) l.id]).length,
        onPressed: () => _optimizeDay(day),
        color: dayColor,
      ),
    ];
  }

  /// Optimize from the trip page: the planner works on the map trip and
  /// the map's day, so this trip and this day become them first (the map
  /// then shows the same day when "See it on the map" is pressed). The
  /// list here reorders in place.
  Future<void> _optimizeDay(DateTime day) async {
    await _ensureMapTrip();
    if (!mounted) return;
    ref.read(allDaysModeProvider.notifier).state = false;
    ref.read(selectedDateProvider.notifier).state = day;
    showPlanSheet(context, initial: PlanScope.day, screen: 'trip');
  }

  /// The card's "See it on the map": this trip on the Map tab, on the day
  /// just optimized.
  Future<void> _seeDayOnMap(DateTime day) async {
    await openTripOnMap(ref, _trip);
    if (!mounted) return;
    ref.read(allDaysModeProvider.notifier).state = false;
    ref.read(selectedDateProvider.notifier).state = day;
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  /// "1h 12m travel · ends 4:30 PM" under a routed day's heading, the same
  /// line the map shows for it (flow plan, step 3). Null until this phone
  /// has drawn the day's route as it is now: a day nobody here has opened
  /// on the map, or one changed since, shows its place count only.
  String? _dayRouteLine(
    DateTime day,
    List<SavedLocation> stops,
    DayPlan? plan, {
    required bool isPast,
  }) {
    if (plan == null || !plan.routed) return null;
    final remaining = [
      for (final l in stops)
        if (!l.isDone && !l.isSkipped) l,
    ];
    if (remaining.isEmpty) return null;
    final summary =
        (ref.watch(dayRouteSummariesProvider(widget.trip.id)).valueOrNull ??
            const <String, DayRouteSummary>{})[dayPlanKey(day)];
    if (summary == null ||
        summary.key != dayRouteKey(plan, remaining.map((l) => l.id))) {
      return null;
    }
    final session = ref.watch(tripStartTimeOverrideProvider);
    final startMinute = dayStartMinute(
      planStart: plan.startMinute,
      sessionStart: session == null ? null : session.hour * 60 + session.minute,
      now: DateTime.now(),
      day: day,
      arrivalStart: arrivalDayStart(_trip, day),
    );
    return dayRouteLine(
      travel: summary.travel,
      stays: _staysAndWaits(plan, remaining, startMinute, summary),
      startMinute: startMinute,
      showEnd: !isPast,
      clock: (m) => formatMinuteOfDay(context, m),
    );
  }

  /// The stays at the places still to visit, and the time spent waiting
  /// for each first bus or train and for the places held at a set time
  /// (flow plan, step 4): what is added to the travel to say when the day
  /// ends.
  Duration _staysAndWaits(DayPlan? plan, List<SavedLocation> remaining,
      int startMinute, DayRouteSummary? summary) {
    Duration stay(SavedLocation l) =>
        l.isAccommodation ? Duration.zero : Duration(seconds: l.stayDuration);
    final stays =
        remaining.fold<Duration>(Duration.zero, (sum, l) => sum + stay(l));
    final setTimes = {
      for (final e in holdsOf(plan).entries)
        if (e.value.kind == HoldKind.time) e.key: e.value.minute!,
    };
    if (summary == null || plan == null) return stays;
    return stays +
        dayWaits(
          startMinute: startMinute,
          day: plan.day,
          legSeconds: summary.legSeconds,
          legArrives: summary.legArrives,
          legDeparts: summary.legDeparts,
          legWalkSeconds: summary.legWalkSeconds,
          stops: [
            for (final l in remaining)
              (id: l.id, stay: stay(l), setMinute: setTimes[l.id]),
          ],
        );
  }

  /// The day's colour, by its place in the trip (Day 1 red, Day 2 blue…),
  /// the same colour the map gives it.
  Color _dayColor(DateTime day) {
    final p = LinesPalette.of(context);
    final start = widget.trip.startDate;
    if (start == null) return p.day(0);
    final index = _dayKey(day).difference(_dayKey(start)).inDays;
    return p.day(index < 0 ? 0 : index);
  }

  /// The top of a day's own page: "DAY 3 · TUE 16 APR" and what the day
  /// holds ("5 places · in the order you added them").
  Widget _buildDayPageTitle(
    DateTime day,
    List<SavedLocation> locations, {
    required Color dayColor,
    required String? routeLine,
    required bool routed,
    required DayPlan? plan,
    required bool isPast,
    required bool isToday,
  }) {
    final number = _dayNumber(day);
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 2),
      child: DayPageTitle(
        number: number,
        color: dayColor,
        isToday: isToday,
        // Out to the page's edges (16 + the drop target's 6 padding and 2
        // border) and up to the tinted header (+ 4 above the title); 12
        // below the line.
        tint: LinesPalette.of(context).dayTint(number - 1),
        bandInsets: const EdgeInsets.fromLTRB(24, 28, 24, 12),
        title: dayPageTitle(
            number, _labeler.tbd ? null : DateFormat('EEE d MMM').format(day)),
        line: dayPageLine(
          places: locations.length,
          done: locations.where((l) => l.isDone).length,
          routed: routed,
          routeLine: routeLine,
          ownOrder: plan != null && plan.stopOrder.isNotEmpty,
          isPast: isPast,
        ),
      ),
    );
  }

  /// A day's heading (Lines): the day's number on its colour, the date in
  /// capitals, and one line saying what the day holds: "4 stops · 1h 1m
  /// travel · ends 12:01 PM" once it is a route, "5 places · not in order
  /// yet" before. Tapping the heading opens the day's page; + adds a place
  /// to it.
  Widget _buildDayHeading(
    DateTime day,
    List<SavedLocation> locations, {
    required Color dayColor,
    required String? routeLine,
    required bool routed,
    required bool isPast,
    required bool isToday,
    required bool canAdd,
  }) {
    final p = LinesPalette.of(context);
    final number = _dayNumber(day);
    final title = _dayName(day);

    final n = locations.length;
    final done = locations.where((l) => l.isDone).length;
    final String summary;
    if (n == 0) {
      summary = isPast ? 'Nothing was planned' : 'No places yet';
    } else {
      final parts = <String>[
        routed ? '$n stop${n == 1 ? '' : 's'}' : '$n place${n == 1 ? '' : 's'}',
        if (routeLine != null)
          ...routeLine.split(' · ')
        else if (!routed && n - done >= 2 && !isPast)
          'not in order yet',
        if (done > 0) done == n ? 'all done' : '$done done',
      ];
      // Wraps only between parts ("1 done" stays whole), as on the map.
      summary = parts.map((part) => part.replaceAll(' ', '\u00A0')).join(' · ');
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: InkWell(
            onTap: () => _openDay(day),
            borderRadius: BorderRadius.circular(4),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    margin: const EdgeInsets.only(top: 1),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: dayColor,
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: Text(
                      '$number',
                      style: LinesType.button(p.onDay(dayColor), size: 16)
                          .copyWith(height: 1),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                title.toUpperCase(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: LinesType.heading(p.ink, size: 20)
                                    .copyWith(height: 1.1),
                              ),
                            ),
                            if (isToday) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: p.action,
                                  borderRadius: BorderRadius.circular(3),
                                ),
                                child: Text('TODAY',
                                    style: LinesType.eyebrow(p.onAction,
                                        size: 11)),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          summary,
                          key: routeLine != null
                              ? const Key('day-route-line')
                              : null,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: LinesType.body(p.quiet, size: 13),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (canAdd)
          IconButton(
            onPressed: () => _showAddLocationForDate(day),
            icon: Icon(Icons.add_rounded, color: p.ink),
            iconSize: 24,
            visualDensity: VisualDensity.compact,
            tooltip: 'Add a place on this day',
          ),
      ],
    );
  }

  Widget _buildEmptyDayPlaceholder(
      {required bool highlighted, bool canAdd = false}) {
    final theme = Theme.of(context);
    final color = highlighted
        ? theme.colorScheme.primary
        : theme.dividerColor.withValues(alpha: 0.4);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color, width: 1.2),
      ),
      child: Row(
        children: [
          Icon(canAdd && !highlighted ? Icons.add : Icons.add_road_outlined,
              size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              highlighted
                  ? 'Release to move here'
                  : (canAdd
                      ? 'No places yet · tap to add or drag a card here'
                      : 'No locations · drag a card here'),
              style: theme.textTheme.bodySmall?.copyWith(
                color:
                    theme.textTheme.bodyMedium?.color?.withValues(alpha: 0.7),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Small floating chip rendered under the user's finger while dragging a
  /// location card. Lighter than re-rendering the whole card — keeps the
  /// drop targets visible underneath.
  /// Width of the card that rides under the finger while dragging.
  static const double _dragCardWidth = 260;

  /// The dragged location rendered as a miniature of its own card, so the
  /// user is visibly carrying the card rather than a generic chip. Centred
  /// under the finger (see the anchor strategy at the Draggable) and tilted
  /// a touch so it reads as "lifted off the page".
  Widget _buildDragFeedback(SavedLocation location) {
    final theme = Theme.of(context);
    final photoRefs = location.effectivePhotoReferences;
    return Material(
      color: Colors.transparent,
      child: Transform.rotate(
        angle: -0.02,
        child: Opacity(
          opacity: 0.95,
          child: Container(
            width: _dragCardWidth,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: theme.cardColor,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: theme.colorScheme.primary.withValues(alpha: 0.9),
                width: 1.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.45),
                  blurRadius: 20,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: photoRefs.isNotEmpty
                        ? LocationPhotoThumbnail(
                            photoRef: photoRefs.first,
                            size: 44,
                          )
                        : ColoredBox(
                            color: theme.colorScheme.primary
                                .withValues(alpha: 0.15),
                            child: Icon(Icons.location_on_rounded,
                                color: theme.colorScheme.primary, size: 22),
                          ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        location.name,
                        style: theme.textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Drop on a stop or a day',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── Auto-scroll while dragging ─────────────────────────────────────────
  // Draggable/DragTarget do NOT scroll the enclosing scroll view (unlike
  // ReorderableListView), so a card could never be moved to a day that was
  // off-screen. These drive the list from the drag's pointer position.

  final ScrollController _listScrollController = ScrollController();
  final GlobalKey _listViewportKey = GlobalKey();
  Timer? _autoScrollTimer;
  double? _dragPointerY;

  void _startDragAutoScroll() {
    _autoScrollTimer ??= Timer.periodic(
      const Duration(milliseconds: 16),
      (_) => _autoScrollTick(),
    );
  }

  void _stopDragAutoScroll() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
    _dragPointerY = null;
  }

  void _autoScrollTick() {
    final y = _dragPointerY;
    if (y == null || !_listScrollController.hasClients) return;
    final box =
        _listViewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;

    final top = box.localToGlobal(Offset.zero).dy;
    final bottom = top + box.size.height;
    // Hot zones at each end; speed ramps up the deeper the finger goes in.
    const zone = 130.0;
    const maxStep = 16.0;
    double delta = 0;
    if (y < top + zone) {
      delta = -maxStep * ((top + zone - y) / zone).clamp(0.0, 1.0);
    } else if (y > bottom - zone) {
      delta = maxStep * ((y - (bottom - zone)) / zone).clamp(0.0, 1.0);
    }
    if (delta == 0) return;

    final pos = _listScrollController.position;
    final target =
        (pos.pixels + delta).clamp(pos.minScrollExtent, pos.maxScrollExtent);
    if (target != pos.pixels) _listScrollController.jumpTo(target);
  }

  /// Reassigns [location] to [newDay]. Uses the repository directly (mirrors
  /// the bypass pattern in [_deleteSelected]) so the trip-details screen can
  /// edit any trip the user has write access to, not just the active one.
  /// Backend RLS still enforces auth.
  Future<void> _moveLocationToDate(
      SavedLocation location, DateTime newDay) async {
    try {
      // Captured before the write: dragging onto a previously-empty day
      // materializes a new trip day → ask about accommodation after.
      // (Active-trip data; the prompt self-skips for non-active trips.)
      final dayKey = DateTime(newDay.year, newDay.month, newDay.day);
      // Shared same-day duplicate rule: same place may repeat across days,
      // never within one day.
      final saved = ref.read(savedLocationsProvider).valueOrNull ??
          const <SavedLocation>[];
      final dup = filterSameDayDuplicates(
        moving: [placeKeyOfSaved(location)],
        occupantsOnDay: saved
            .where((l) =>
                l.tripId == widget.trip.id &&
                l.id != location.id &&
                l.scheduledDate != null &&
                l.isActiveOnDate(dayKey))
            .map(placeKeyOfSaved),
      );
      if (dup.allowedIds.isEmpty) {
        AppToast.warning(
            context, '"${location.name}" is already on ${_labeler(dayKey)}');
        return;
      }
      final dayWasEmpty = !ref
          .read(tripProvider)
          .pinnedLocations
          .any((l) => l.isActiveOnDate(dayKey));
      // Multi-day stays move WHOLE: shifting only the start left
      // start > end and the row disappeared from every day section.
      // Unscheduled rows have no span — oldStart is moot (delta zero).
      final newEnd = shiftedSpanEnd(
        oldStart: location.scheduledDate ?? newDay,
        oldEnd: location.scheduledEndDate,
        newStart: newDay,
      );
      await ref.read(locationRepositoryProvider).updateLocation(
        location.id,
        {
          'scheduled_date': newDay.toIso8601String(),
          'scheduled_end_date': newEnd?.toIso8601String(),
        },
      );
      if (!mounted) return;
      AppToast.success(
        context,
        'Moved ${location.name} to ${_labeler(newDay)}',
      );
      if (dayWasEmpty && mounted) {
        await maybePromptAccommodationForNewDays(
          context,
          ref,
          trip: widget.trip,
          newDays: [dayKey],
        );
      }
    } catch (e) {
      if (!mounted) return;
      AppToast.error(context, 'Could not move location: $e');
    }
  }

  Widget _buildLocationCard(
    SavedLocation location,
    int index,
    List<SavedLocation> dateGroup, {
    required bool hasWriteAccess,
    DateTime? day,
    int? routeNumber,
    StopLine? line,
    StopHold? hold,
  }) {
    String coordAddress(SavedLocation l) =>
        '${l.lat.toStringAsFixed(5)}, ${l.lng.toStringAsFixed(5)}';
    final card = OptimizedLocationCard(
      key: ValueKey('${day?.toIso8601String() ?? 'bucket'}_${location.id}'),
      location: location.toLocationModel(address: coordAddress(location)),
      number: routeNumber ?? index + 1,
      showNumber: routeNumber != null,
      scrollController: _listScrollController,
      sheetController: null,
      onLocationTap: null,
      tripId: widget.trip.id,
      day: day,
      labeler: _labeler,
      // On a day's line the strip starts folded: open, it made every row
      // taller than the screen. The chevron and the thumbnail open it.
      photosExpandedInitially: line == null,
      // NOTE: `locations` has no updated_at column, so this is the ADD
      // time — labelled honestly rather than passed off as a modification.
      footnote:
          'Added ${DateFormat('d MMM yyyy, h:mm a').format(location.createdAt.toLocal())}',
      siblings: [
        for (final l in dateGroup) l.toLocationModel(address: coordAddress(l)),
      ],
      beforeAction: _ensureMapTrip,
      onMapPressed: () => _showOnMap(location, day),
      // Only this page's own selection ticks rows (not the map's).
      selectable: _selectionMode,
      line: line,
      hold: hold,
      screen: 'trip_page',
      // Today's next stop leads with "Go" (flow plan, "Directions and legs").
      isNextStop: day != null &&
          nextStopIdOn(dateGroup,
                  day: day,
                  now: DateTime.now(),
                  id: (l) => l.id,
                  done: (l) => l.isDone,
                  skipped: (l) => l.isSkipped) ==
              location.id,
    );
    // Hold a stop to carry it to another place in its day or to another
    // day (Sam, 2026-12-16: no drag handles; selecting moved to the menu).
    return StopLongPressDrag<SavedLocation>(
      key:
          ValueKey('drag_${day?.toIso8601String() ?? 'bucket'}_${location.id}'),
      data: location,
      label: location.name,
      enabled: hasWriteAccess && !_selectionMode,
      feedback: _buildDragFeedback(location),
      // The card centred on the finger, the finger just below its top
      // edge, so it is carried rather than trailing off to one side.
      feedbackAnchor: const Offset(_dragCardWidth / 2, 26),
      onDragStarted: _startDragAutoScroll,
      onDragUpdate: (at) => _dragPointerY = at.dy,
      onDragEnded: _stopDragAutoScroll,
      child: card,
    );
  }

  /// A stop dropped on another stop of the same day: the day's order
  /// changes for everyone on the trip, and the map follows.
  Future<void> _reorderInDay(
    DateTime day,
    List<SavedLocation> shown, {
    required SavedLocation moved,
    required SavedLocation target,
    required bool after,
  }) async {
    final repo = ref.read(dayPlanRepositoryProvider);
    final tripId = widget.trip.id;
    final saved = await saveDayReorder(
      repo,
      tripId: tripId,
      day: day,
      shown: [for (final l in shown) l.id],
      movedId: moved.id,
      targetId: target.id,
      after: after,
      screen: 'trip_page',
    );
    if (saved == null || !mounted) return;
    AppToast.success(
      context,
      'Moved ${moved.name}',
      // Long enough to reach Undo (the 2 s default is gone first).
      duration: const Duration(seconds: 6),
      actionLabel: 'Undo',
      onAction: () {
        AppHaptics.light();
        undoDayOrder(repo, tripId: tripId, day: day, source: 'reorder_toast');
      },
    );
  }

  /// The card's map square: this trip on the Map tab, framed on this stop.
  Future<void> _showOnMap(SavedLocation location, DateTime? day) async {
    await openTripOnMap(ref, _trip);
    if (!mounted) return;
    if (day != null) {
      ref.read(selectedDateProvider.notifier).state = day;
    }
    ref.read(mapZoomToLocationRequestProvider.notifier).state =
        MapZoomToLocationRequest(LatLng(location.lat, location.lng));
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  /// The day a place added from the page's button lands on: Day 1 of an
  /// undated trip; the first day while today is before the trip; else
  /// today (today after the trip is left to the add flow's confirmation,
  /// which offers to extend the trip).
  DateTime _defaultAddDay() {
    final now = DateTime.now();
    final start = _trip.startDate;
    if (_trip.isUndated && start != null) {
      return DateTime(start.year, start.month, start.day);
    }
    if (start != null) {
      final today = DateTime(now.year, now.month, now.day);
      final startDay = DateTime(start.year, start.month, start.day);
      if (today.isBefore(startDay)) return startDay;
    }
    return now;
  }

  /// The page's "Add a place": started from the trip, places go to "To
  /// sort" (flow plan 4.3); the chip on the sheet can pick a day instead.
  void _showAddLocationDialog() => showAddPlaceSheet(context,
      trip: _trip, day: null, onSeeOnMap: _seeAddedOnMap);

  /// A day's "+" and the empty-day placeholder: the place lands on [day].
  void _showAddLocationForDate(DateTime day) => showAddPlaceSheet(context,
      trip: _trip, day: day, onSeeOnMap: _seeAddedOnMap);

  /// The add sheet's "See them on the map": the Map tab on the day the
  /// places went to. In the first session the map then offers Optimize.
  void _seeAddedOnMap(DateTime day) {
    final c = ref.read(checklistProvider);
    if (!c.skipped && !c.isDone(ChecklistStep.optimizeRoute)) {
      ref.read(checklistGuideRequestProvider.notifier).state =
          ChecklistGuide.suggestOptimize;
    }
    unawaited(_openOnMap(day: day));
  }
}

/// The trip's places, the way the pages show them (see
/// `_TripDetailsScreenState._groupTrip`).
class _TripGroups {
  final List<DateTime> allDates;
  final Map<DateTime, List<SavedLocation>> byDay;
  final List<SavedLocation> unscheduled;
  final List<LocationModel> unvisited;
  final List<SavedLocation> unvisitedRows;

  const _TripGroups({
    required this.allDates,
    required this.byDay,
    required this.unscheduled,
    required this.unvisited,
    required this.unvisitedRows,
  });
}
