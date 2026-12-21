import 'dart:async';

import 'package:flutter/foundation.dart'
    show listEquals, setEquals, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/models/location_model.dart';
import 'package:voyza/models/transit_fare.dart';
import 'package:voyza/providers/all_days_route_provider.dart';
import 'package:voyza/providers/map_ui_state_provider.dart';
import 'package:voyza/providers/trip_day_labeler_provider.dart';
import 'package:voyza/widgets/trip_day_picker.dart';
import '../utils/next_stop.dart';
import '../models/day_plan.dart';
import '../models/stop_hold.dart';
import '../models/day_route_summary.dart';
import '../providers/pin_clock_provider.dart';
import '../utils/trip_times.dart';
import '../providers/day_plan_provider.dart';
import '../providers/trip_collaborator_provider.dart';
import '../services/day_order_actions.dart';
import 'app_toast.dart';
import 'stop_reorder_target.dart';
import '../providers/trip_listener_provider.dart';
import '../providers/trip_provider.dart';
import '../providers/trip_simulation_provider.dart';
import '../services/timing_simulation.dart'
    show StopTiming, walkBeforeFirstRide;
import '../utils/date_picker_utils.dart';
import '../screens/trip_details_screen.dart';
import 'plan_sheet.dart';
import '../providers/day_distribution_provider.dart';
import 'add_place_sheet.dart';
import 'optimize_wait_panel.dart';
import 'timing_warnings_sheet.dart';
import 'warning_diamond.dart';
import '../core/lines.dart';
import '../core/haptics.dart';
import '../core/theme.dart';
import 'leg_rail.dart';
import 'unvisited_places_sheet.dart';
import 'map_selection_bar.dart';
import 'optimized_location_card.dart';
import 'place_selection_actions.dart';
import 'stop_line.dart';
import 'reordered_by_line.dart';
import 'optimize_day_button.dart';
import 'optimize_result_card.dart';
import 'all_days_to_sort_panel.dart';
import 'day_strip.dart';
import 'location_detail_sheet.dart';
import 'trip_page_parts.dart';
import '../services/missed_places.dart';
import '../models/trip.dart';
import '../utils/trip_dates.dart' show dayKey;
import '../providers/maps_app_provider.dart';
import '../services/analytics_service.dart';
import '../utils/external_app_links.dart';
import '../utils/search_text.dart';

class TripBottomSheet extends ConsumerStatefulWidget {
  final DraggableScrollableController? sheetController;
  final Function(LatLng)? onLocationTap;
  final int? highlightedLocationIndex;

  /// Called with the resting size once a drag or a handle tap has brought
  /// the sheet to rest, so the map can re-frame what it shows for the room
  /// it now has. Not called when code moves the sheet.
  final ValueChanged<double>? onUserSettle;

  const TripBottomSheet({
    super.key,
    this.sheetController,
    this.onLocationTap,
    this.highlightedLocationIndex,
    this.onUserSettle,
  });

  /// Places needed before route optimization is worth offering (the "aha").
  /// Single source of truth for the goal-gradient nudges below — the
  /// onboarding checklist's "add places" step mirrors this number by hand
  /// (onboarding_checklist_provider / onboarding_checklist), keep them in
  /// step.
  /// Lowered from 3 → 2 (owner call, 2026-08-15): even a two-stop day has a
  /// real best order + travel times worth showing.
  static const int ahaThreshold = 2;

  /// What the collapsed sheet shows above the tab bar (board App-19: the
  /// day, its line of stops, GO TO STOP and LIST), in logical pixels.
  static const double collapsedVisibleHeight = 254;

  /// Collapsed-state height as a fraction of the screen: the visible part
  /// plus what the tab bar covers (the map runs under it). PUBLIC because
  /// the map's zoom-to-fit window must know exactly where the sheet's top
  /// edge sits — a stale copy there put fitted stops behind the sheet.
  ///
  /// What the lowest resting sheet shows: the handle and the day's title
  /// bar, so the map gets the most room (Sam, 2026-12-16).
  static const double peekVisibleHeight = 106;

  /// Lowest resting size as a fraction of the screen. Taken from the
  /// collapsed size so it shares its keyboard handling (below).
  static double peekSizeFor(BuildContext context) {
    final h = MediaQuery.of(context).size.height;
    final collapsed = collapsedSizeFor(context);
    if (h <= 0) return collapsed;
    final peek = collapsed - (collapsedVisibleHeight - peekVisibleHeight) / h;
    return peek.clamp(0.08, collapsed).toDouble();
  }

  /// Where a drag that ended at [size] with [velocityPxPerSec] (negative =
  /// upward) comes to rest among [rests] (lowest first): a flick goes one
  /// rest further that way, a slow release goes to the nearest.
  @visibleForTesting
  static double restAfterDrag(
      double size, double velocityPxPerSec, List<double> rests) {
    if (velocityPxPerSec.abs() > 300) {
      return velocityPxPerSec < 0
          ? rests.firstWhere((r) => r > size + 0.01, orElse: () => rests.last)
          : rests.lastWhere((r) => r < size - 0.01, orElse: () => rests.first);
    }
    return rests.reduce((a, b) => (size - a).abs() <= (size - b).abs() ? a : b);
  }

  /// Under the tab shell (extendBody) padding.bottom is the tab bar's
  /// height, safe area included. While a keyboard is up (Add a place over
  /// the map) the shell drops that to 0, which re-seeded the sheet
  /// mid-build (setState-during-build errors) and squeezed it under its
  /// fixed header. So the last resting height is kept until the keyboard
  /// is gone; whole pixels so float noise can't re-seed it either.
  static double collapsedSizeFor(BuildContext context) {
    final mq = MediaQuery.of(context);
    final h = mq.size.height;
    if (h <= 0) return 0.3;
    final keyboardUp = View.of(context).viewInsets.bottom > 0;
    final kept = _restingVisible;
    final visible = keyboardUp && kept != null
        ? kept
        : (collapsedVisibleHeight + mq.padding.bottom).roundToDouble();
    if (!keyboardUp) _restingVisible = visible;
    return (visible / h).clamp(0.22, 0.5).toDouble();
  }

  /// The resting height last seen without a keyboard (see above).
  static double? _restingVisible;

  // A simple provider to signal when the "View Route" button is tapped for a historical trip.
  static final viewHistoricalRouteProvider =
      StateProvider<bool>((ref) => false);

  @override
  ConsumerState<TripBottomSheet> createState() => _TripBottomSheetState();
}

class _TripBottomSheetState extends ConsumerState<TripBottomSheet> {
  /// The map trip's id, one narrow select for every card on the sheet.
  String? get _mapTripId =>
      ref.watch(realtimeActiveTripProvider.select((a) => a.valueOrNull?.id));

  /// Flips to true when the inner list is scrolled past the top, and back
  /// to false when it's at the top again. Used to swap the Route Summary
  /// between its full and compact layouts via [AnimatedCrossFade]. A
  /// notifier (rather than setState) keeps the rebuild scope tight — only
  /// the summary block rebuilds on each scroll-state flip, not the whole
  /// sheet.
  final ValueNotifier<bool> _summaryCompact = ValueNotifier<bool>(false);

  /// Private scroll controller for the inner ListView. NOT the one that
  /// [DraggableScrollableSheet.builder] hands us — that one couples list
  /// scroll to sheet drag, which means scrolling the list down to its
  /// top would continue into collapsing the sheet. With this private
  /// controller, the list is fully independent: scrolling stops at the
  /// boundaries and the sheet is only moved by gestures on the drag
  /// handle or the sticky region (header + route summary).
  final ScrollController _listScrollController = ScrollController();

  /// Plan search: filters the location cards by name/address.
  ///
  /// Two notifiers on purpose. [_searchQuery] follows every keystroke and
  /// drives only the field itself (its clear button). [_listQuery] is what
  /// the list bodies listen to: it changes after a short typing pause, and
  /// only when the set of matching stops actually changed. Every card in
  /// the trip is built under that listener, so with a few dozen stops a
  /// rebuild per keystroke is what made typing lag.
  final TextEditingController _searchController = TextEditingController();
  final ValueNotifier<String> _searchQuery = ValueNotifier<String>('');
  final ValueNotifier<String> _listQuery = ValueNotifier<String>('');
  Timer? _searchSettleTimer;

  // Auto-scroll while a stop is carried near the top or bottom of the
  // list, as on the trip page: the finger's y on screen, and the ticker.
  double? _dragPointerY;
  Timer? _dragScrollTimer;
  Set<String>? _lastListMatchIds;
  static const _searchSettle = Duration(milliseconds: 150);

  /// Keeps the field's element (focus, IME session) when the body switches
  /// between its list and its centred empty/no-match layout mid-typing —
  /// without it the keyboard closed the moment a query matched nothing.
  final GlobalKey _searchFieldKey = GlobalKey();

  // normalizeSearchText once per query and once per stop, not once per
  // (stop × keystroke).
  String? _memoQuery;
  String _memoNormalizedQuery = '';
  final Map<String, ({String name, String address, String folded})>
      _foldedHaystacks = {};

  // Provider to clear the optimized route when the date changes.
  // This prevents showing an old route on a new day's location list.
  final routeClearerProvider = Provider<void>((ref) {
    ref.listen<DateTime>(selectedDateProvider, (previous, next) {
      // When the date changes, clear the old route from the state. A write
      // of the same day (opening the map again) keeps it.
      if (previous != null && dayPlanKey(previous) == dayPlanKey(next)) {
        return;
      }
      ref.read(tripProvider.notifier).clearOptimizedRoute();
    });
  });

  DraggableScrollableController? get sheetController => widget.sheetController;

  Function(LatLng)? get onLocationTap => widget.onLocationTap;

  @override
  void initState() {
    super.initState();
  }

  @override
  void dispose() {
    _summaryCompact.dispose();
    _dragScrollTimer?.cancel();
    _listScrollController.dispose();
    _searchSettleTimer?.cancel();
    _searchController.dispose();
    _searchQuery.dispose();
    _listQuery.dispose();
    super.dispose();
  }

  /// Forgiving match over the fields a traveller would search by: case-
  /// and diacritic-insensitive, any word order (see [matchesSearchQuery]),
  /// so "ben thanh" finds "Chợ Bến Thành".
  bool _matchesQuery(LocationModel loc, String query) {
    final q = _normalizedQuery(query);
    if (q.isEmpty) return true;
    return matchesNormalizedQuery(_foldedHaystack(loc), q);
  }

  String _normalizedQuery(String query) {
    if (query != _memoQuery) {
      _memoQuery = query;
      _memoNormalizedQuery = normalizeSearchText(query);
    }
    return _memoNormalizedQuery;
  }

  String _foldedHaystack(LocationModel loc) {
    final hit = _foldedHaystacks[loc.id];
    if (hit != null && hit.name == loc.name && hit.address == loc.address) {
      return hit.folded;
    }
    final folded = normalizeSearchText('${loc.name} ${loc.address}');
    _foldedHaystacks[loc.id] =
        (name: loc.name, address: loc.address, folded: folded);
    return folded;
  }

  /// Field input: the field updates at once; the list bodies after a pause
  /// (clearing is immediate).
  void _onSearchChanged(String value) {
    _searchQuery.value = value;
    _searchSettleTimer?.cancel();
    if (value.trim().isEmpty) {
      _pushListQuery(value);
      return;
    }
    _searchSettleTimer = Timer(_searchSettle, () => _pushListQuery(value));
  }

  /// Hands [value] to the list bodies unless they would rebuild into the
  /// very same cards: same matching stops, still searching. An empty match
  /// set always goes through — the no-match body prints the query.
  void _pushListQuery(String value) {
    if (!mounted) return;
    final ids = <String>{
      for (final l in ref.read(tripProvider).pinnedLocations)
        if (_matchesQuery(l, value)) l.id,
    };
    final wasSearching = _listQuery.value.trim().isNotEmpty;
    final searching = value.trim().isNotEmpty;
    if (ids.isNotEmpty &&
        searching == wasSearching &&
        setEquals(ids, _lastListMatchIds)) {
      return;
    }
    _lastListMatchIds = ids;
    _listQuery.value = value;
  }

  /// Picking places on this list (its SELECT button) rather than on a
  /// trip page: rows then toggle on a tap and show their tick box.
  bool _selecting(WidgetRef ref) =>
      ref.watch(isSelectionModeProvider) && ref.watch(mapListSelectingProvider);

  /// SELECT: the search goes (ALL then means every place on the list) and
  /// the bar takes the search field's place.
  void _startSelecting() {
    AppHaptics.light();
    _searchSettleTimer?.cancel();
    _searchController.clear();
    _searchQuery.value = '';
    _lastListMatchIds = null;
    _listQuery.value = '';
    FocusScope.of(context).unfocus();
    startMapSelection(ref);
  }

  /// SELECT beside the STOPS heading, for members who can change places.
  Widget? _selectButton(WidgetRef ref) {
    if (_selecting(ref)) return null;
    if (!(ref.watch(hasActiveTripWriteAccessProvider).valueOrNull ?? false)) {
      return null;
    }
    final p = LinesPalette.of(context);
    return TextButton(
      key: const ValueKey('sheet-select'),
      onPressed: _startSelecting,
      style: TextButton.styleFrom(
        foregroundColor: p.ink,
        minimumSize: const Size(44, 36),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        tapTargetSize: MaterialTapTargetSize.padded,
      ),
      child: Text('SELECT', style: LinesType.button(p.ink, size: 14)),
    );
  }

  /// The bar that stands in for the search field while selecting.
  Widget _buildSelectionBar(BuildContext context, WidgetRef ref) {
    final allDays = ref.watch(allDaysModeProvider);
    final day = ref.watch(selectedDateProvider);
    final now = DateTime.now();
    final pastDay =
        !allDays && day.isBefore(DateTime(now.year, now.month, now.day));
    final write =
        ref.watch(hasActiveTripWriteAccessProvider).valueOrNull ?? false;
    final ids = allDays
        ? <String>{
            for (final stops in ref.watch(allDayStopsProvider).values)
              for (final l in stops) l.id,
          }.toList()
        : [for (final l in ref.watch(locationsForSelectedDateProvider)) l.id];
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: MapSelectionBar(
        allIds: ids,
        day: allDays ? null : day,
        hasWriteAccess: write,
        canEdit: write && !pastDay,
        promptContext: this.context,
        actionsRef: this.ref,
      ),
    );
  }

  /// Snap targets shared between the drag-handle tap and the sticky-region
  /// drag forwarder below. Mirrors the [DraggableScrollableSheet.snapSizes]
  /// passed to the sheet's builder.
  double get _snapPeek => TripBottomSheet.peekSizeFor(context);
  double get _snapCollapsed => TripBottomSheet.collapsedSizeFor(context);
  static const double _snapExpanded = 0.85;

  /// The three rests as ONE list while they stay the same. The sheet
  /// compares snapSizes by identity: a fresh list on every rebuild made it
  /// schedule a snap that cancelled a running settle animation, leaving
  /// the sheet stuck between two rests.
  List<double>? _restsCache;
  List<double> get _rests {
    final next = [_snapPeek, _snapCollapsed, _snapExpanded];
    final cached = _restsCache;
    if (cached != null && listEquals(cached, next)) return cached;
    return _restsCache = next;
  }

  /// Moves the sheet to [target] and, once it is there, tells the map.
  Future<void> _settleAt(double target) async {
    final ctrl = sheetController;
    if (ctrl == null || !ctrl.isAttached) return;
    await ctrl.animateTo(
      target,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
    if (mounted) widget.onUserSettle?.call(target);
  }

  /// The sheet rests at (or near) its collapsed size: the header shows the
  /// day's strip and buttons, and the pulled-up-only rows stay hidden so
  /// the fixed header never outgrows the collapsed sheet.
  bool get _nearCollapsed {
    final ctrl = sheetController;
    if (ctrl == null || !ctrl.isAttached) return true;
    return ctrl.size < _snapCollapsed + 0.06;
  }

  /// Forwards a vertical drag delta from the sticky region / drag handle
  /// / drag overlay into the sheet controller. Without this, dragging on
  /// those areas wouldn't expand or collapse the sheet — they bypass the
  /// inner ListView that DraggableScrollableSheet otherwise listens to.
  ///
  /// Guards against the controller being unattached: `ctrl.size` asserts
  /// `isAttached`, and accessing it before the sheet has fully mounted
  /// would silently throw (caught by the framework) — making the whole
  /// drag chain appear unresponsive. The isAttached check makes that
  /// failure mode safe.
  void _dragSheetBy(double dy) {
    final ctrl = sheetController;
    if (ctrl == null || !ctrl.isAttached) return;
    final screenH = MediaQuery.of(context).size.height;
    if (screenH <= 0) return;
    // Drag up (negative dy) → sheet grows; drag down → sheet shrinks.
    final newSize = (ctrl.size - dy / screenH).clamp(_snapPeek, _snapExpanded);
    ctrl.jumpTo(newSize);
  }

  /// Snaps the sheet to the nearest snap point on drag end. Uses fling
  /// velocity to bias toward the direction the user was moving, so a
  /// quick upward flick from near-collapsed still snaps open.
  void _snapSheet(double velocityPxPerSec) {
    final ctrl = sheetController;
    if (ctrl == null || !ctrl.isAttached) return;
    final cur = ctrl.size;
    final target = TripBottomSheet.restAfterDrag(cur, velocityPxPerSec, _rests);
    _settleAt(target);
  }

  /// The tab shell shrinks the map for the keyboard of a sheet above it
  /// (Add a place), squeezing this sheet below its resting height and its
  /// fixed header into a bottom overflow. Then lay it out at the resting
  /// height and clip what the keyboard hides anyway.
  ///
  /// The same widgets at every height: switching between the plain child
  /// and the clipped one as the sheet crossed its strip height rebuilt the
  /// drag handle under the finger, and the drag was dropped without an end
  /// (the sheet stuck between two rests, the map never re-framed).
  Widget _squeezeSafe(Widget child) => LayoutBuilder(builder: (context, c) {
        final floor = TripBottomSheet.collapsedSizeFor(context) *
                MediaQuery.of(context).size.height -
            2; // the sheet's border
        final height =
            c.hasBoundedHeight && c.maxHeight >= floor ? c.maxHeight : floor;
        return ClipRect(
          child: OverflowBox(
            alignment: Alignment.topCenter,
            minHeight: height,
            maxHeight: height,
            child: child,
          ),
        );
      });

  @override
  Widget build(BuildContext context) {
    // Activates the date-change → clear-stale-route listener. It rode the
    // (now removed) day-chip strip; the sheet's root build is the one spot
    // guaranteed alive for every day-switch source (map day picker, Whole
    // trip date headers, external focus requests).
    ref.watch(routeClearerProvider);
    // A selection is of one list: another day, All days or another trip
    // ends it.
    void endSelection(Object? _, Object? __) {
      if (ref.read(mapListSelectingProvider)) clearPlaceSelection(ref);
    }

    ref.listen(selectedDateProvider, endSelection);
    ref.listen(allDaysModeProvider, endSelection);
    ref.listen<String?>(
        realtimeActiveTripProvider.select((t) => t.valueOrNull?.id),
        endSelection);
    // Narrow: only flips when the board goes from empty to not (and back).
    final hasPinnedLocations =
        ref.watch(tripProvider.select((s) => s.pinnedLocations.isNotEmpty));
    // NOTE (owner request 2026-08-11): the warnings sheet no longer
    // auto-pops after optimize — the route was already committed, so the
    // modal was a verdict without a verb (dismissing changed nothing).
    // Timing issues now surface as the amber chip in the Route Summary
    // ("N timing issues — tap to review"), which opens the same sheet ON
    // DEMAND — now with per-kind practical fixes inside.

    return DraggableScrollableSheet(
      controller: sheetController,
      // Define snap points for a magnetic feel
      snap: true,
      // Must match _snapCollapsed/_snapExpanded and stay within
      // [minChildSize, maxChildSize] or DraggableScrollableSheet asserts.
      snapSizes: _rests,
      initialChildSize: _snapCollapsed, // Start collapsed
      minChildSize: _snapPeek, // Lowest: just the day's title bar
      maxChildSize: 0.85, // Expanded state leaves search bar visible
      builder: (context, frameworkScrollController) {
        // Use a private controller for the visible ListView so list
        // scroll is fully independent from sheet drag (scrolling to
        // the top of the list no longer collapses the sheet).
        //
        // BUT we still have to "consume" the framework's scrollController
        // somewhere: DraggableScrollableController.jumpTo/animateTo —
        // which our drag handle and sticky-region forwarders call —
        // internally do `_attachedController.position.context...`,
        // and `position` ASSERTS the controller has a scroll position.
        // If no scrollable uses the controller, every drag silently
        // throws "No element" (caught by the gesture binding) and the
        // sheet appears frozen. The hidden 0×0 SingleChildScrollView
        // below gives the framework's controller a position to point
        // at without participating in layout or gestures.
        final scrollController = _listScrollController;
        // Glass sheet — same blur/fill as the Search for Location and
        // Collaborators sheets (AppTheme.sheet* is the one source of truth).
        // The old "buttons ghosting through the glass" confusion is solved
        // at the SOURCE: map_screen fades its FAB column out as this sheet
        // expands over it, so nothing interactive-looking sits behind the
        // blur (the globe experiment is reverted — it was composed for full
        // screens and cropped badly in a sheet).
        // NOTE (thermal, 2026-08-10): an extent-based glass→solid swap was
        // tried here and REVERTED — changing the wrapper's widget type at
        // the 55–60% mark re-inflated the whole sheet subtree mid-drag, a
        // visible hitch in both directions. If the blur's map-redraw cost
        // needs killing again, the structure-stable variant (GlobalKey'd
        // content reparented across a persistent wrapper) is the way.
        // SOLID since 2026-10-12 (owner call: "no transparency"). The glass
        // version blurred the map behind the sheet on every frame, which
        // was also the thermal hot path; the other sheets keep their glass
        // (AppTheme.sheet*). The ClipRRect/BackdropFilter pair is replaced
        // by a plain clipped container — same shape, same border, same
        // shadow — so nothing else in the sheet changes.
        // Colour B: a line in the open day's colour along the sheet's top
        // edge (none on All days). Painted over the content, so the sheet's
        // heights don't move.
        final sheetDay = ref.watch(selectedDateProvider);
        final sheetDayIndex = ref.watch(activeTripDayAxisProvider).indexWhere(
            (d) =>
                d.year == sheetDay.year &&
                d.month == sheetDay.month &&
                d.day == sheetDay.day);
        final onADay = !ref.watch(allDaysModeProvider) && sheetDayIndex >= 0;
        // The handle strip shares the header's tint (see the header).
        final handleTint = onADay
            ? LinesPalette.of(context).dayTint(sheetDayIndex)
            : Colors.transparent;
        return ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          child: Container(
            foregroundDecoration: onADay
                ? BoxDecoration(
                    border: Border(
                      top: BorderSide(
                          color: _dayColor(context, ref, sheetDay), width: 3),
                    ),
                  )
                : null,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
              ),
              border: Border.all(
                color: AppTheme.sheetBorderColor(context),
                width: 0.8,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.3),
                  blurRadius: 20,
                  offset: const Offset(0, -5),
                ),
              ],
            ),
            child: _squeezeSafe(Column(
              children: [
                // Hidden, 0-sized scrollable that consumes the framework's
                // scrollController so DraggableScrollableController's
                // jumpTo/animateTo (called by _dragSheetBy / _snapSheet)
                // can resolve `controller.position` without throwing.
                // NeverScrollableScrollPhysics keeps it from intercepting
                // any gestures; SizedBox.shrink keeps it from taking
                // layout space.
                SizedBox(
                  height: 0,
                  width: 0,
                  child: SingleChildScrollView(
                    controller: frameworkScrollController,
                    physics: const NeverScrollableScrollPhysics(),
                    child: const SizedBox.shrink(),
                  ),
                ),
                // Drag handle — taps toggle between snap points; vertical
                // drags forward to the sheet controller (via the same
                // helpers the sticky region uses) so users can drag the
                // handle itself, not just tap it. Wrapped in a wider
                // transparent hit area because the visible pill is only
                // 4 × 50 px — too small to catch a drag reliably.
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (sheetController != null) {
                      final currentSize = sheetController!.size;
                      // Lowest → the day's strip; strip → pulled up;
                      // pulled up → the strip.
                      final targetSize = currentSize < _snapCollapsed - 0.01
                          ? _snapCollapsed
                          : currentSize < 0.5
                              ? _snapExpanded
                              : _snapCollapsed;
                      _settleAt(targetSize);
                      // When expanding, scroll to the top.
                      scrollController.animateTo(
                        0,
                        duration: const Duration(milliseconds: 300),
                        curve: Curves.easeInOut,
                      );
                    }
                  },
                  onVerticalDragUpdate: (details) =>
                      _dragSheetBy(details.primaryDelta ?? 0),
                  onVerticalDragEnd: (details) =>
                      _snapSheet(details.velocity.pixelsPerSecond.dy),
                  child: Container(
                    width: double.infinity,
                    height: 28,
                    color: handleTint,
                    child: Center(
                      child: Container(
                        margin: const EdgeInsets.only(top: 4),
                        height: 4,
                        width: 50,
                        decoration: BoxDecoration(
                          color: Colors.grey[400],
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ),
                ),

                // Fixed sticky region — header, history banner (when on a
                // past date) and route/trip summary stay pinned at the top
                // of the sheet while everything below scrolls. Outside the
                // Expanded(ListView) below, so the scrollController only
                // governs the rest of the content (date picker, day chips,
                // tabs, list, optimize buttons).
                //
                // The wrapping GestureDetector forwards vertical drag deltas
                // to the sheet controller — without it, dragging on the
                // sticky region wouldn't expand/collapse the sheet (since
                // those gestures bypass the inner ListView that
                // DraggableScrollableSheet normally coordinates with). Tap
                // gestures on buttons inside the sticky region still win
                // the arena (taps don't accumulate the movement needed for
                // a drag recognizer to claim).
                GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onVerticalDragUpdate: (details) =>
                      _dragSheetBy(details.primaryDelta ?? 0),
                  onVerticalDragEnd: (details) =>
                      _snapSheet(details.velocity.pixelsPerSecond.dy),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 2, 20, 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildDefaultHeader(context, ref),
                        Consumer(builder: (context, ref, _) {
                          final selectedDate = ref.watch(selectedDateProvider);
                          final now = DateTime.now();
                          final today = DateTime(now.year, now.month, now.day);
                          final isPastDate = selectedDate.isBefore(today);
                          if (!isPastDate) return const SizedBox.shrink();
                          // The banner lives in the FIXED sticky region. At
                          // collapsed sheet heights it pushes the column past
                          // the sheet's height (RenderFlex overflow on small
                          // screens) — same guard as the route summary below:
                          // hide it until the sheet is tall enough.
                          return ListenableBuilder(
                            listenable: Listenable.merge([sheetController]),
                            builder: (context, _) {
                              if (_nearCollapsed) {
                                return const SizedBox.shrink();
                              }
                              return _buildHistoryBanner(context);
                            },
                          );
                        }),
                        // Collapsed: the day as a line of stops with GO TO
                        // STOP and LIST (board App-19). Pulled up: the
                        // day's notes (timing issues, estimates), and the
                        // list below carries the stops.
                        if (hasPinnedLocations)
                          Consumer(builder: (context, ref, _) {
                            final notes = _buildDayNotes(context, ref);
                            final collapsed = _buildCollapsedDay(context, ref);
                            return ListenableBuilder(
                              listenable: Listenable.merge([sheetController]),
                              builder: (context, _) => AnimatedCrossFade(
                                duration: const Duration(milliseconds: 200),
                                sizeCurve: Curves.easeOut,
                                firstCurve: Curves.easeOut,
                                secondCurve: Curves.easeOut,
                                crossFadeState: _nearCollapsed
                                    ? CrossFadeState.showSecond
                                    : CrossFadeState.showFirst,
                                firstChild: notes,
                                secondChild: collapsed,
                              ),
                            );
                          }),
                        // "Search places in this trip" stays put above the
                        // list (owner call 2026-10-12: easier to find than
                        // scrolling back up for it). Hidden while the sheet
                        // is too short to hold it, like the banner above;
                        // tapping it expands the sheet anyway.
                        if (hasPinnedLocations)
                          ListenableBuilder(
                            listenable: Listenable.merge([sheetController]),
                            builder: (context, _) {
                              if (_nearCollapsed) {
                                return const SizedBox.shrink();
                              }
                              return Consumer(builder: (context, ref, _) {
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: _selecting(ref)
                                      ? _buildSelectionBar(context, ref)
                                      : _buildPlanSearchField(context),
                                );
                              });
                            },
                          ),
                      ],
                    ),
                  ),
                ),

                // Scrollable region below the fixed sticky header.
                //
                // NotificationListener watches the inner list's scroll
                // position to flip the route summary between its full and
                // compact layouts. A small threshold (8px) keeps a tiny
                // over-scroll bounce from toggling the state mid-flick.
                Expanded(
                  child: NotificationListener<ScrollNotification>(
                    onNotification: (notification) {
                      // ONLY this list's own VERTICAL scrolling may compact the
                      // summary. Notifications bubble up from nested
                      // scrollables too — rolling the horizontal day-chip strip
                      // was reporting its horizontal offset here and collapsing
                      // the Route Summary card mid-swipe.
                      if (notification.metrics.axis != Axis.vertical) {
                        return false;
                      }
                      if (notification.depth != 0) return false;
                      final pixels = notification.metrics.pixels;
                      final compact = pixels > 8;
                      if (_summaryCompact.value != compact) {
                        _summaryCompact.value = compact;
                      }
                      return false;
                    },
                    // Framework's scrollController is attached to the
                    // ListView — drags on the list area expand/collapse
                    // the sheet via the built-in DraggableScrollableSheet
                    // coordination.
                    child: ValueListenableBuilder<String>(
                      valueListenable: _listQuery,
                      builder: (context, query, _) {
                        // Query is resolved OUTSIDE the Consumer so every
                        // ref.watch below runs in the Consumer's own build.
                        return Consumer(builder: (context, ref, _) {
                          // All days lists every day's stops, by day (not
                          // the day that was open before).
                          if (ref.watch(allDaysModeProvider)) {
                            return _buildAllDaysList(
                                context, ref, scrollController, query);
                          }
                          final searching = query.trim().isNotEmpty;
                          // .select keeps the common path rebuilding only
                          // when emptiness actually flips. An ended trip's
                          // leftovers row still renders on an emptied day.
                          final selectedDateEmpty = ref.watch(
                                  locationsForSelectedDateProvider
                                      .select((l) => l.isEmpty)) &&
                              ref.watch(endedTripUnvisitedProvider
                                  .select((l) => l.isEmpty)) &&
                              _missedSlot(ref) == null;
                          var noMatches = false;
                          if (searching && !selectedDateEmpty) {
                            final scope =
                                ref.watch(locationsForSelectedDateProvider);
                            noMatches = scope.isNotEmpty &&
                                !scope.any((l) => _matchesQuery(l, query));
                          }

                          if (selectedDateEmpty || noMatches) {
                            return CustomScrollView(
                              controller: scrollController,
                              physics: const AlwaysScrollableScrollPhysics(),
                              slivers: [
                                // Fills the space under the day row so the
                                // message lands in the middle of it.
                                SliverFillRemaining(
                                  hasScrollBody: false,
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                        32, 8, 32, 32),
                                    child: Center(
                                      child: searching
                                          ? _buildNoSearchMatches(
                                              context, ref, query)
                                          : _buildEmptyDateState(context),
                                    ),
                                  ),
                                ),
                              ],
                            );
                          }
                          return ListView(
                            controller: scrollController,
                            shrinkWrap: false,
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                            children: [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: _buildLocationsListWidgets(
                                    context,
                                    ref,
                                    ref.watch(locationsForSelectedDateProvider),
                                    scrollController,
                                    query: query),
                              ),
                              const SizedBox(height: 130),
                            ],
                          );
                        });
                      },
                    ),
                  ),
                ),
              ],
            )),
          ),
        );
      },
    );
  }

  /// The list while All days is on: every day that has stops, in trip
  /// order, each under its own header ("[2] DAY 2 · SATURDAY   3 STOPS ›",
  /// a tap opens that day) with its stops on a line in the day's colour, in
  /// the day's saved order. No visit numbers: the map numbers only the day
  /// that is open. The search filters every day.
  Widget _buildAllDaysList(BuildContext context, WidgetRef ref,
      ScrollController scrollController, String query) {
    final p = LinesPalette.of(context);
    final axis = ref.watch(activeTripDayAxisProvider);
    final byDay = ref.watch(allDayStopsProvider);
    final plans = ref.watch(mapTripDayPlansProvider);
    final colors = ref.watch(tripDayColorsProvider);
    final tbd = ref.watch(activeTripDayLabelerProvider).tbd;
    final searching = query.trim().isNotEmpty;

    final days = <({int index, DateTime day, List<LocationModel> stops})>[];
    for (var i = 0; i < axis.length; i++) {
      final stops = byDay[axis[i]];
      if (stops == null || stops.isEmpty) continue;
      final ordered = orderByPlan(stops,
          id: (l) => l.id,
          addedAt: (l) => l.addedAt,
          plan: plans[dayPlanKey(axis[i])]);
      final shown = searching
          ? ordered.where((l) => _matchesQuery(l, query)).toList()
          : ordered;
      if (shown.isNotEmpty) days.add((index: i, day: axis[i], stops: shown));
    }

    if (days.isEmpty) {
      return CustomScrollView(
        controller: scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(32, 8, 32, 32),
              child: Center(
                child: searching
                    ? _buildNoSearchMatches(context, ref, query)
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.map_outlined, size: 48, color: p.quiet),
                          const SizedBox(height: 14),
                          Text('NO PLACES ON A DAY YET',
                              key: const ValueKey('sheet-all-days-empty'),
                              style: LinesType.heading(p.ink, size: 20),
                              textAlign: TextAlign.center),
                          const SizedBox(height: 6),
                          Text(
                            'Add a place from the search above, then put '
                            'it on a day.',
                            style: LinesType.body(p.quiet, size: 14),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ],
      );
    }

    final total = {
      for (final d in days)
        for (final l in d.stops) l.id
    }.length;
    final widgets = <Widget>[
      Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 4, left: 4, right: 4),
        child: Row(
          children: [
            Flexible(
              child: Text('STOPS · $total',
                  key: const ValueKey('sheet-stops-heading'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: LinesType.eyebrow(p.ink, size: 13)),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text('BY DAY',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: LinesType.eyebrow(p.quiet, size: 12)),
            ),
            if (_selectButton(ref) case final select?) ...[
              const SizedBox(width: 6),
              select,
            ],
            if (_canShareRoute(ref)) ...[
              const SizedBox(width: 6),
              TextButton.icon(
                key: const ValueKey('sheet-share-route'),
                onPressed: () =>
                    ref.read(mapShareRouteRequestProvider.notifier).state++,
                style: TextButton.styleFrom(
                  foregroundColor: p.ink,
                  minimumSize: const Size(44, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  tapTargetSize: MaterialTapTargetSize.padded,
                ),
                icon: const Icon(Icons.ios_share_rounded, size: 16),
                label: Text('SHARE', style: LinesType.button(p.ink, size: 14)),
              ),
            ],
          ],
        ),
      ),
    ];

    for (final (:index, :day, :stops) in days) {
      final color = colors[day] ?? p.day(index);
      final plan = plans[dayPlanKey(day)];
      final routed = plan?.routed ?? false;
      final holds = holdsOf(plan);
      final title = tbd
          ? 'DAY ${index + 1}'
          : 'DAY ${index + 1} · ${DateFormat('EEEE').format(day).toUpperCase()}';
      widgets.add(Semantics(
        button: true,
        label: 'Open day ${index + 1}',
        child: InkWell(
          key: ValueKey('all-days-day-${index + 1}'),
          borderRadius: BorderRadius.circular(4),
          onTap: () {
            AppHaptics.tick();
            ref.read(allDaysModeProvider.notifier).state = false;
            ref.read(selectedDateProvider.notifier).state =
                DateTime(day.year, day.month, day.day);
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 14, 0, 8),
            child: Row(
              children: [
                DayNumberSquare(number: index + 1, color: color),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: LinesType.heading(p.ink, size: 18)),
                ),
                Text('${stops.length} ${stops.length == 1 ? 'STOP' : 'STOPS'}',
                    style: LinesType.eyebrow(p.quiet, size: 12)),
                Icon(Icons.chevron_right_rounded, size: 22, color: p.quiet),
              ],
            ),
          ),
        ),
      ));
      for (var k = 0; k < stops.length; k++) {
        final l = stops[k];
        widgets.add(OptimizedLocationCard(
          key: ValueKey('all_${dayPlanKey(day)}_${l.id}'),
          location: l,
          number: l.isDone ? -2 : k + 1,
          showNumber: false,
          scrollController: scrollController,
          sheetController: sheetController,
          onLocationTap: onLocationTap,
          tripId: _mapTripId,
          day: day,
          selectable: _selecting(ref),
          siblings: stops,
          hold: holds[l.id],
          line: StopLine(
            color: color,
            routed: routed,
            first: k == 0,
            last: k == stops.length - 1,
            pastAbove: k > 0 && stops[k - 1].isDone,
            pastBelow: l.isDone,
          ),
        ));
      }
    }

    return ListView(
      controller: scrollController,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: widgets,
        ),
        const SizedBox(height: 130),
      ],
    );
  }

  Widget _buildDefaultHeader(BuildContext context, WidgetRef ref) {
    final p = LinesPalette.of(context);
    final hasOptimizedRoute =
        ref.watch(tripProvider.select((s) => s.optimizedRoute.isNotEmpty));

    // The day's vitals under its title, as the trip page heads the day.
    final allDays = ref.watch(allDaysModeProvider);
    // Places waiting for a day: the board's "3 PLACES TO SORT" instead.
    if (allDays &&
        ref.watch(unscheduledPlacesProvider).isNotEmpty &&
        (ref.watch(hasActiveTripWriteAccessProvider).valueOrNull ?? false)) {
      return const AllDaysToSortPanel();
    }
    final axis = ref.watch(activeTripDayAxisProvider);
    final placesAll =
        ref.watch(tripProvider.select((s) => s.pinnedLocations.length));
    final dayStops = ref.watch(locationsForSelectedDateProvider).length;
    final distanceKm =
        ref.watch(tripProvider.select((s) => s.totalDistance)) / 1000.0;
    final travelTime = ref.watch(tripProvider.select((s) => s.totalTravelTime));
    final fareLabel = ref.watch(
        tripProvider.select((s) => TransitFare.totalLabel(s.legDetails)));
    final times = _dayTimes(ref);
    final day = ref.watch(selectedDateProvider);
    final now = DateTime.now();
    final isPastDate = day.isBefore(DateTime(now.year, now.month, now.day));
    final String statLine;
    if (allDays) {
      statLine = '${axis.length} ${axis.length == 1 ? 'day' : 'days'} · '
          '$placesAll ${placesAll == 1 ? 'place' : 'places'}';
    } else if (hasOptimizedRoute && times != null) {
      // Wraps between its parts only: "5 stops · 1h 1m travel ·" then
      // "ends 2:24 PM", never inside "2:24 PM".
      statLine = [
        '$dayStops ${dayStops == 1 ? 'stop' : 'stops'}',
        ...dayRouteParts(
          travel: times.travel,
          stays: times.stays,
          startMinute: times.startMinute,
          showEnd: !isPastDate,
          clock: (m) => formatMinuteOfDay(context, m),
        ),
        if (fareLabel != null) 'fares $fareLabel',
      ].map((part) => part.replaceAll(' ', ' ')).join(' · ');
    } else if (hasOptimizedRoute) {
      statLine = '$dayStops ${dayStops == 1 ? 'stop' : 'stops'}'
          ' · ${distanceKm.toStringAsFixed(1)} km'
          '${travelTime > Duration.zero ? ' · ${_formatDuration(travelTime)}' : ''}';
    } else if (dayStops > 0) {
      statLine = '$dayStops ${dayStops == 1 ? 'stop' : 'stops'} · not '
          'optimized yet';
    } else {
      statLine = 'Add places to plan this day';
    }

    // "DAY 2 · MONDAY" (board App-19); an undated trip's day is its number.
    final index = axis.indexWhere(
        (d) => d.year == day.year && d.month == day.month && d.day == day.day);
    final String title;
    if (allDays) {
      title = 'ALL DAYS';
    } else if (ref.watch(activeTripDayLabelerProvider).tbd) {
      title = index >= 0 ? 'DAY ${index + 1}' : 'OFF PLAN';
    } else if (index >= 0) {
      title = 'DAY ${index + 1} · '
          '${DateFormat('EEEE').format(day).toUpperCase()}';
    } else {
      title = DateFormat('EEE d MMM y').format(day).toUpperCase();
    }

    // Right of the vitals: what the day has no other place for. A past
    // day's route to see again, "Sort into days" while All days is on,
    // else the time Optimize saved.
    Widget? trailing;
    if (isPastDate && hasOptimizedRoute && !allDays) {
      trailing = _viewRouteButton(context, ref);
    } else if (allDays) {
      trailing = _sortIntoDaysButton(context, ref);
    } else {
      final saved = ref.watch(tripProvider.select((s) => s.timeSaved));
      if (saved >= const Duration(minutes: 5)) {
        // In the day's colour (colour B), as on the day's page.
        final savedFill = index >= 0 ? _dayColor(context, ref, day) : p.action;
        trailing = Container(
          key: const ValueKey('sheet-time-saved'),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: savedFill,
            borderRadius: BorderRadius.circular(3),
          ),
          child: Text('${_linesDuration(saved)} SAVED',
              style: LinesType.button(
                  index >= 0 ? p.onDay(savedFill) : p.onAction,
                  size: 13)),
        );
      }
    }

    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (!allDays) ...[
              LinesSquareButton(
                key: const ValueKey('sheet-prev-day'),
                icon: Icons.chevron_left_rounded,
                tooltip: 'Previous day',
                size: 40,
                onTap: _isFirstDay(ref) ? null : () => _stepDay(ref, -1),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: InkWell(
                key: const ValueKey('sheet-day-title'),
                borderRadius: BorderRadius.circular(4),
                onTap: allDays ? null : () => _pickDate(context, ref),
                child: SizedBox(
                  height: 40,
                  child: Row(
                    children: [
                      if (!allDays && index >= 0) ...[
                        DayNumberSquare(
                            number: index + 1,
                            color: _dayColor(context, ref, day)),
                        const SizedBox(width: 10),
                      ],
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: LinesType.heading(p.ink, size: 22),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (!allDays) ...[
              const SizedBox(width: 10),
              LinesSquareButton(
                key: const ValueKey('sheet-next-day'),
                icon: Icons.chevron_right_rounded,
                tooltip: 'Next day',
                size: 40,
                onTap: () => _stepDay(ref, 1),
              ),
            ],
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Text(
                statLine,
                key: const ValueKey('sheet-stat-line'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: LinesType.body(p.quiet, size: 15),
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 10), trailing],
          ],
        ),
        // Places in the trip but on NO day (the map shows one day, so they
        // can't appear on it): their one trace here, to the trip page to
        // sort them. Pulled-up sheet only, so the collapsed sheet keeps
        // its fixed height.
        Consumer(builder: (context, ref, _) {
          final n = ref.watch(unscheduledCountProvider);
          if (n == 0) return const SizedBox.shrink();
          return ListenableBuilder(
            listenable: Listenable.merge([sheetController]),
            builder: (context, _) {
              if (_nearCollapsed) return const SizedBox.shrink();
              return Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Material(
                    color: p.action,
                    borderRadius: BorderRadius.circular(3),
                    child: InkWell(
                      key: const ValueKey('sheet-to-sort'),
                      borderRadius: BorderRadius.circular(3),
                      onTap: () {
                        final trip =
                            ref.read(realtimeActiveTripProvider).valueOrNull;
                        if (trip == null) return;
                        Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => TripDetailsScreen(trip: trip)));
                      },
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('TO SORT · $n',
                                style: LinesType.button(p.onAction, size: 13)),
                            Icon(Icons.chevron_right_rounded,
                                size: 18, color: p.onAction),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          );
        }),
      ],
    );
    // Colour B: the open day's header sits on a pale band in its colour,
    // edge to edge of the sheet (board Colour-B-MapDay).
    if (allDays || index < 0) return header;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: -20,
          right: -20,
          top: -2,
          bottom: -4,
          child: ColoredBox(
              key: const ValueKey('sheet-day-band'), color: p.dayTint(index)),
        ),
        header,
      ],
    );
  }

  /// "25 MIN", "1 H 05": a duration in the Lines labels' words.
  static String _linesDuration(Duration d) {
    final m = d.inMinutes;
    if (m < 60) return '$m MIN';
    final rest = m % 60;
    return rest == 0
        ? '${m ~/ 60} H'
        : '${m ~/ 60} H ${rest.toString().padLeft(2, '0')}';
  }

  /// "Sort into days" while All days is on: every place onto a day.
  /// A route on the map to share as a picture: the day's, or in All days
  /// any day's. Not while a route is being worked out.
  bool _canShareRoute(WidgetRef ref) {
    if (ref.watch(isGeneratingRouteProvider)) return false;
    if (ref.watch(allDaysModeProvider)) {
      return ref.watch(allDayRoutesProvider).valueOrNull?.isNotEmpty ?? false;
    }
    return ref.watch(tripProvider.select((s) => s.optimizedRoute.isNotEmpty));
  }

  Widget _sortIntoDaysButton(BuildContext context, WidgetRef ref) {
    final p = LinesPalette.of(context);
    final isGenerating = ref.watch(isGeneratingRouteProvider);
    final needsAttention = ref.watch(tripNeedsPlanAttentionProvider);
    final canTap = !isGenerating;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        FilledButton(
          key: const ValueKey('sheet-sort-into-days'),
          onPressed: canTap
              ? () => showPlanSheet(context, initial: PlanScope.trip)
              : null,
          style: FilledButton.styleFrom(
            backgroundColor: p.action,
            foregroundColor: p.onAction,
            minimumSize: const Size(0, 40),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          ),
          child: Text(isGenerating ? 'SORTING…' : 'SORT INTO DAYS',
              style: LinesType.button(p.onAction, size: 14)),
        ),
        // The trip plainly needs planning (places to sort, a full day).
        if (needsAttention && canTap)
          Positioned(
            right: -3,
            top: -3,
            child: Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: p.closingFill,
                shape: BoxShape.circle,
                border: Border.all(color: p.ink, width: 1.5),
              ),
            ),
          ),
      ],
    );
  }

  /// The earliest date with a place: the previous-day arrow stops there.
  bool _isFirstDay(WidgetRef ref) {
    final dates = ref.watch(datesWithLocationsProvider);
    if (dates.isEmpty) return false;
    final first = dates.reduce((a, b) => a.isBefore(b) ? a : b);
    return !ref.watch(selectedDateProvider).isAfter(first);
  }

  void _stepDay(WidgetRef ref, int by) {
    AppHaptics.tick();
    final day = ref.read(selectedDateProvider);
    ref.read(selectedDateProvider.notifier).state =
        DateTime(day.year, day.month, day.day + by);
  }

  /// The day's title: any date, as the old calendar row did (the trip's
  /// days marked; an undated trip lists its days).
  Future<void> _pickDate(BuildContext context, WidgetRef ref) async {
    final selectedDate = ref.read(selectedDateProvider);
    final highlightedDates = ref.read(datesWithLocationsProvider);
    final firstDate = highlightedDates.isNotEmpty
        ? highlightedDates.reduce((a, b) => a.isBefore(b) ? a : b)
        : DateTime.now();
    final initialDateForPicker =
        selectedDate.isBefore(firstDate) ? firstDate : selectedDate;
    final labeler = ref.read(activeTripDayLabelerProvider);
    final DateTime? newDate;
    if (labeler.tbd) {
      newDate = await showTripDayPicker(
        context,
        days: ref.read(activeTripDayAxisProvider),
        labeler: labeler,
        selected: selectedDate,
        marked: highlightedDates,
      );
    } else {
      newDate = await DatePickerUtils.showCustomDatePicker(
        context: context,
        initialDate: initialDateForPicker,
        firstDate: firstDate,
        lastDate: DateTime.now().add(const Duration(days: 365 * 5)),
        highlightedDates: highlightedDates,
        highlightRange: activeTripDateRange(ref),
        eyebrow: 'Plan',
        title: 'Show which day?',
        confirmLabel: 'Show',
      );
    }
    if (newDate != null) {
      AppHaptics.tick();
      ref.read(selectedDateProvider.notifier).state = newDate;
    }
  }

  /// A past day, said plainly: its order stays as it was (no Optimize,
  /// no moving or skipping its places). Places can still be marked done.
  Widget _buildHistoryBanner(BuildContext context) {
    final p = LinesPalette.of(context);
    return Container(
      key: const ValueKey('sheet-past-day'),
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
      decoration: BoxDecoration(
        color: p.pale,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        children: [
          Icon(Icons.history_rounded, size: 20, color: p.ink),
          const SizedBox(width: 10),
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(
                    text: 'PAST DAY  ',
                    style: LinesType.eyebrow(p.ink, size: 13)),
                TextSpan(
                    text: 'Kept as it was: no moving or optimizing.',
                    style: LinesType.body(p.quiet, size: 13)),
              ]),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  /// Slimmed-down route summary shown when the list is scrolled. Keeps
  /// the same brand chrome (border, primary tint, route icon) so it reads
  /// as the same component, but folds Stops / Distance / Travel time /
  /// ETA into a single inline strip. Falls back to a clipped ellipsis on
  /// very narrow screens — the full summary is one tap (scroll-to-top)
  /// away.
  /// The collapsed sheet under the day's title (board App-19): the day as
  /// one line of stops, then GO TO STOP n (OPTIMIZE DAY before a route)
  /// and LIST, which pulls the sheet up.
  Widget _buildCollapsedDay(BuildContext context, WidgetRef ref) {
    const none = SizedBox(width: double.infinity);
    if (ref.watch(allDaysModeProvider)) return none;
    final locations = ref.watch(locationsForSelectedDateProvider);
    if (locations.isEmpty) return none;
    final p = LinesPalette.of(context);
    final order = _orderDay(ref, locations);
    final day = ref.watch(selectedDateProvider);
    final color = _dayColor(context, ref, day);
    final now = DateTime.now();
    final isPast = day.isBefore(DateTime(now.year, now.month, now.day));
    final routed = order.routeActive && !order.redrawing;
    final active = order.allNormal;

    // Travel minutes over a gap only when the route's legs line up with
    // the stops (the list's rule) and no done stop sits in between.
    final expectedLegs =
        order.startIsCurrent ? active.length : active.length - 1;
    final legsAlign = routed &&
        order.legs.isNotEmpty &&
        (order.legs.length == expectedLegs ||
            order.legs.length == expectedLegs + 1);
    final stops = <DayStripStop>[];
    String? previousId;
    for (final l in order.rows) {
      Duration? before;
      final pos = l.isDone ? -1 : active.indexWhere((a) => a.id == l.id);
      if (legsAlign && pos > 0 && active[pos - 1].id == previousId) {
        final legIndex = order.startIsCurrent ? pos : pos - 1;
        if (legIndex >= 0 && legIndex < order.legs.length) {
          before = order.legs[legIndex]['duration'] as Duration?;
        }
      }
      stops.add(DayStripStop(
        id: l.id,
        name: l.name,
        number: routed && !l.isDone ? order.numberOf[l.id] : null,
        done: l.isDone,
        travelBefore: before,
      ));
      previousId = l.id;
    }

    final canWrite =
        ref.watch(hasActiveTripWriteAccessProvider).valueOrNull ?? false;
    final next = active.isEmpty ? null : active.first;
    final buttonShape =
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(4));
    Widget? primary;
    if (!isPast && routed && next != null) {
      final n = order.numberOf[next.id];
      primary = FilledButton.icon(
        key: const ValueKey('sheet-go-to-stop'),
        onPressed: () => _goToStop(ref, next),
        icon: const Icon(Icons.navigation_outlined, size: 20),
        label: Text(n == 0 ? 'GO TO THE START' : 'GO TO STOP ${n ?? 1}',
            maxLines: 1, overflow: TextOverflow.ellipsis),
        style: FilledButton.styleFrom(
          backgroundColor: color,
          foregroundColor: p.onDay(color),
          minimumSize: const Size(0, 48),
          shape: buttonShape,
          textStyle: LinesType.button(p.onDay(color)),
        ),
      );
    } else if (!isPast &&
        !order.routeActive &&
        canWrite &&
        active.where((l) => !l.isAccommodation).length >= 2) {
      primary = FilledButton.icon(
        key: const ValueKey('sheet-optimize'),
        onPressed: () => showPlanSheet(context, initial: PlanScope.day),
        icon: const Icon(Icons.route_rounded, size: 20),
        label: const Text('OPTIMIZE DAY'),
        style: FilledButton.styleFrom(
          backgroundColor: p.action,
          foregroundColor: p.onAction,
          minimumSize: const Size(0, 48),
          shape: buttonShape,
          textStyle: LinesType.button(p.onAction),
        ),
      );
    }
    final list = OutlinedButton.icon(
      key: const ValueKey('sheet-list'),
      onPressed: () => sheetController?.animateTo(
        _snapExpanded,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      ),
      icon: const Icon(Icons.format_list_bulleted_rounded, size: 20),
      label: const Text('LIST'),
      style: OutlinedButton.styleFrom(
        foregroundColor: p.ink,
        minimumSize: const Size(0, 48),
        side: BorderSide(color: p.ink, width: 2),
        shape: buttonShape,
        textStyle: LinesType.button(p.ink),
      ),
    );

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        children: [
          DayStrip(
            stops: stops,
            color: color,
            routed: routed,
            onStopTap: (id) {
              final loc = locations.where((l) => l.id == id).firstOrNull;
              if (loc != null) {
                _openStop(
                    context,
                    loc,
                    order.numberOf[id] ??
                        stops.indexWhere((s) => s.id == id) + 1);
              }
            },
            // The line ends in "+": add to this day where the thumb is
            // (boards UX-6b, UX-6c). Not on a day already past.
            onAdd: canWrite && !isPast
                ? () {
                    AppHaptics.tick();
                    showAddPlaceSheet(
                      context,
                      trip: ref.read(realtimeActiveTripProvider).valueOrNull,
                      day: day,
                      fromDayLine: true,
                    );
                  }
                : null,
          ),
          const SizedBox(height: 12),
          // While this day is optimized past a blink, the row says which
          // step it is on (board UX-7b), at the buttons' own height.
          OptimizeWaitPanel(
            day: day,
            color: color,
            compact: true,
            fallback: Row(
              children: [
                if (primary != null) ...[
                  Expanded(child: primary),
                  const SizedBox(width: 10),
                  list,
                ] else
                  Expanded(child: list),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// GO TO STOP n: turn-by-turn from where the phone is, in the maps app
  /// "Go" uses (the last one picked; Google Maps until then).
  void _goToStop(WidgetRef ref, LocationModel stop) {
    final app = ref.read(mapsAppProvider);
    AnalyticsService.instance
        .directionsOpened(source: 'map_sheet', app: app.name, from: 'me');
    openDirections(app: app, destination: stop, navigate: true);
  }

  /// A circle on the strip: that stop's place sheet, as its row opens it.
  void _openStop(BuildContext context, LocationModel loc, int number) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => LocationDetailSheet(
        location: loc,
        number: number,
        parentScrollController: _listScrollController,
        parentSheetController: sheetController,
        onLocationTap: onLocationTap,
        tripId: _mapTripId,
      ),
    );
  }

  /// Under the day's title in the pulled-up sheet: Optimize at work, the
  /// day's timing issues (they open the sheet that explains each) and the
  /// note that times are estimates.
  Widget _buildDayNotes(BuildContext context, WidgetRef ref) {
    final p = LinesPalette.of(context);
    final hasRoute =
        ref.watch(tripProvider.select((s) => s.optimizedRoute.isNotEmpty));
    final isGenerating = ref.watch(isGeneratingRouteProvider);
    // Respects "Go anyway": accepted issues stop counting.
    final sim = ref.watch(tripSimulationProvider);
    final acked = ref.watch(acknowledgedTimingWarningsProvider);
    final issueCount = sim == null
        ? 0
        : sim.stops
            .where(
                (s) => s.warnings.isNotEmpty && !acked.contains(s.locationId))
            .length;
    final notes = <Widget>[
      if (isGenerating)
        Row(
          children: [
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: p.action),
            ),
            const SizedBox(width: 10),
            Text('OPTIMIZING…', style: LinesType.button(p.ink, size: 14)),
          ],
        ),
      // White with an ink edge and the yellow diamond (board UX-4d): a
      // yellow band read as a day's colour on Day 4.
      if (hasRoute && issueCount > 0)
        Material(
          color: p.surface,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: p.ink, width: 2),
            borderRadius: BorderRadius.circular(4),
          ),
          child: InkWell(
            key: const ValueKey('sheet-timing-issues'),
            borderRadius: BorderRadius.circular(4),
            onTap: () => TimingWarningsSheet.show(context),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 9, 6, 9),
              child: Row(
                children: [
                  const WarningDiamond(WarningDiamondKind.closing, size: 11),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '$issueCount TIMING '
                      '${issueCount == 1 ? 'ISSUE' : 'ISSUES'}',
                      style: LinesType.button(p.ink, size: 14),
                    ),
                  ),
                  Text('REVIEW', style: LinesType.button(p.ink, size: 14)),
                  Icon(Icons.chevron_right_rounded, size: 20, color: p.ink),
                ],
              ),
            ),
          ),
        ),
      if (hasRoute)
        Text(
          'Times are estimates: traffic and how long you stay change them.',
          style: LinesType.body(p.quiet, size: 13),
        ),
    ];
    if (notes.isEmpty) return const SizedBox(width: double.infinity);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < notes.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            notes[i],
          ],
        ],
      ),
    );
  }

  /// A day with no places yet: what to do about it, in Lines.
  Widget _buildEmptyDateState(BuildContext context) {
    final p = LinesPalette.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.map_outlined, size: 48, color: p.quiet),
        const SizedBox(height: 14),
        Text(
          'NOTHING ON THIS DAY YET',
          key: const ValueKey('sheet-empty-day'),
          style: LinesType.heading(p.ink, size: 20),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 6),
        Text(
          'Add a place from the search above, or move one here from '
          'another day.',
          style: LinesType.body(p.quiet, size: 15),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }

  /// The top of the day's list, when something there wants an answer:
  /// an ended trip's places nobody got to (the way to the review sheet:
  /// delete or move), or, while the trip runs and today is shown,
  /// yesterday's missed places with Add to today (flow A, board A6) and,
  /// right after that move, the "each morning by itself" offer (A7).
  List<Widget> _buildUnvisitedRow(BuildContext context, WidgetRef ref) {
    final count = ref.watch(endedTripUnvisitedProvider.select((l) => l.length));
    if (count > 0) {
      return [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
          child: NotVisitedRow(
            count: count,
            canEdit: ref.watch(hasActiveTripWriteAccessProvider).valueOrNull ??
                false,
            onReview: () {
              final trip = ref.read(realtimeActiveTripProvider).valueOrNull;
              if (trip == null) return;
              showUnvisitedPlacesSheet(context,
                  trip: trip, places: ref.read(endedTripUnvisitedProvider));
            },
          ),
        ),
      ];
    }
    final missed = _missedSlot(ref);
    if (missed == null) return const [];
    return [
      MissedPlacesSlot(
          trip: missed.trip, canEdit: true, isOwner: missed.isOwner),
    ];
  }

  /// Today's missed-places slot, when it shows (null otherwise).
  ({Trip trip, bool isOwner})? _missedSlot(WidgetRef ref) {
    final trip = ref.watch(realtimeActiveTripProvider).valueOrNull;
    if (trip == null) return null;
    final selected = ref.watch(selectedDateProvider);
    if (dayKey(selected) != dayKey(DateTime.now())) return null;
    final canEdit =
        ref.watch(hasActiveTripWriteAccessProvider).valueOrNull ?? false;
    final isOwner =
        ref.watch(isTripOwnerProvider(trip.id)).valueOrNull ?? false;
    if (!missedSlotShows(ref, trip, canEdit: canEdit, isOwner: isOwner)) {
      return null;
    }
    return (trip: trip, isOwner: isOwner);
  }

  void _startDragScroll() {
    _dragScrollTimer ??= Timer.periodic(
        const Duration(milliseconds: 16), (_) => _dragScrollTick());
  }

  void _stopDragScroll() {
    _dragScrollTimer?.cancel();
    _dragScrollTimer = null;
    _dragPointerY = null;
  }

  /// Scrolls the list while the carried stop is in a hot zone at either
  /// end, faster the deeper the finger goes.
  void _dragScrollTick() {
    final y = _dragPointerY;
    if (y == null || !_listScrollController.hasClients) return;
    final pos = _listScrollController.position;
    final box = pos.context.notificationContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final top = box.localToGlobal(Offset.zero).dy;
    // A smaller zone than the trip page's: the sheet's list is short.
    final delta =
        dragScrollStep(y, top: top, bottom: top + box.size.height, zone: 90);
    if (delta == 0) return;
    final target =
        (pos.pixels + delta).clamp(pos.minScrollExtent, pos.maxScrollExtent);
    if (target != pos.pixels) _listScrollController.jumpTo(target);
  }

  /// The day's stops in the order the list and the strip show them: the
  /// route's order once optimized, the saved (or added) order before; done
  /// stops keep their place. [numberOf] holds the numbers the map shows
  /// (0 = the route starts at that stop).
  ({
    List<LocationModel> allNormal,
    List<LocationModel> rows,
    Map<String, int> numberOf,
    DayPlan? dayPlan,
    Map<String, StopHold> holds,
    bool redrawing,
    bool routeActive,
    bool startIsCurrent,
    List<Map<String, dynamic>> legs,
  }) _orderDay(WidgetRef ref, List<LocationModel> locations) {
    var allNormal = locations.where((l) => !l.isSkipped && !l.isDone).toList();

    // Route facts consumed by BOTH the numbering and the timeline rails.
    // Narrow selects: they only change on (re-)optimize, never on GPS ticks.
    final railLegDetails = ref.watch(tripProvider.select((s) => s.legDetails));
    final railRouteActive =
        ref.watch(tripProvider.select((s) => s.optimizedRoute.isNotEmpty));
    final railStartId =
        ref.watch(tripProvider.select((s) => s.startLocationId));
    final railStartIsCurrent = railStartId == 'current_location';

    // Unoptimized day: the active list is in the order the places were
    // ADDED, oldest first, so a new place appends at the bottom and the
    // list never reflows under the thumb. Once a route exists the list
    // follows the route order — sorting would break the map ↔ list
    // numbering.
    // A saved order (flow plan, step 2) wins over the added order. A routed
    // day whose saved order just changed (a drag, a buddy's change) lists
    // the new order at once; the line and the times follow once the route
    // is fetched again, and the times stay hidden until then.
    final dayPlan = ref.watch(selectedDayPlanProvider);
    final holds = holdsOf(dayPlan);
    final planOrdered = orderByPlan(allNormal,
        id: (l) => l.id, addedAt: (l) => l.addedAt, plan: dayPlan);
    final redrawing = railRouteActive &&
        dayPlan != null &&
        dayPlan.routed &&
        !listEquals([for (final l in allNormal) l.id],
            [for (final l in planOrdered) l.id]);
    if (!railRouteActive || redrawing) allNormal = planOrdered;

    // When the route starts AT a stop, that stop is the anchor, not stop #1
    // — the map numbers the remaining stops 1…n-1 and flags the start. The
    // list must match: start card gets number 0 (rendered as the start
    // flag), the rest shift down so map "1" == list "1".
    final startStopLeadsList = railRouteActive &&
        !redrawing &&
        !railStartIsCurrent &&
        allNormal.isNotEmpty &&
        allNormal.first.id == railStartId;

    // Number BEFORE filtering: a card surfaced by a search must still show
    // its real stop number, not its position within the results.
    final numberOf = redrawing
        ? routeNumbers([for (final l in allNormal) l.id], dayPlan.startRef)
        : <String, int>{
            for (var i = 0; i < allNormal.length; i++)
              allNormal[i].id: startStopLeadsList ? i : i + 1,
          };

    // Done stops keep their place in the day, with a tick and no number
    // (flow plan, step 3); the route skips them.
    final placed = orderByPlan(
        [...allNormal, ...locations.where((l) => l.isDone)],
        id: (l) => l.id, addedAt: (l) => l.addedAt, plan: dayPlan);
    final rows = <LocationModel>[];
    var nextNormal = 0;
    for (final l in placed) {
      rows.add(l.isDone ? l : allNormal[nextNormal++]);
    }
    return (
      allNormal: allNormal,
      rows: rows,
      numberOf: numberOf,
      dayPlan: dayPlan,
      holds: holds,
      redrawing: redrawing,
      routeActive: railRouteActive,
      startIsCurrent: railStartIsCurrent,
      legs: railLegDetails,
    );
  }

  List<Widget> _buildLocationsListWidgets(BuildContext context, WidgetRef ref,
      List<LocationModel> locations, ScrollController scrollController,
      {String query = ''}) {
    final leftovers = _buildUnvisitedRow(context, ref);
    if (locations.isEmpty) {
      // The ended trip's leftovers still render on a day they emptied;
      // otherwise this is a defensive fallback (the selected-date tab routes
      // empty dates through the centered SliverFillRemaining body in build()).
      return [
        ...leftovers,
        if (leftovers.isEmpty)
          Padding(
            padding:
                const EdgeInsets.only(left: 32, right: 32, bottom: 32, top: 16),
            child: _buildEmptyDateState(context),
          ),
      ];
    }

    final order = _orderDay(ref, locations);
    final allNormal = order.allNormal;
    final railLegDetails = order.legs;
    final railRouteActive = order.routeActive;
    final railStartIsCurrent = order.startIsCurrent;
    final dayPlan = order.dayPlan;
    final holds = order.holds;
    final redrawing = order.redrawing;
    final numberOf = order.numberOf;
    final rows = order.rows;
    final visibleRows = rows.where((l) => _matchesQuery(l, query)).toList();
    final skippedLocations =
        locations.where((l) => l.isSkipped && _matchesQuery(l, query)).toList();

    // No "no matches" branch here: build() detects an empty result set for
    // the active scope and renders the centered empty body instead, so this
    // builder is only reached when something matches.

    final widgets = <Widget>[...leftovers];

    // ── Multi-modal timeline rails ─────────────────────────────────────
    // Between consecutive stop cards, the travel segment that connects
    // them (walk dashes / transit bar in the line's color / drive). Rails
    // render only when the leg list actually aligns with the visible cards
    // — searching or a stale route hides them rather than mislabel.
    final expectedLegs =
        railStartIsCurrent ? allNormal.length : allNormal.length - 1;
    // One extra leg beyond the stop count = the loop-home return to the
    // accommodation the day started from.
    final hasReturnLeg = railLegDetails.length == expectedLegs + 1;
    final railsOn = railRouteActive &&
        !redrawing &&
        query.isEmpty &&
        railLegDetails.isNotEmpty &&
        (railLegDetails.length == expectedLegs || hasReturnLeg);

    LocationModel railOrigin() => LocationModel(
          id: 'current_location',
          name: 'Current location',
          address: '',
          coordinates: ref.read(tripProvider).currentLocation ??
              allNormal.first.coordinates,
          addedAt: DateTime.fromMillisecondsSinceEpoch(0),
        );

    // ── "STOPS · 3" and which order the list is in (route, saved, added).
    if (visibleRows.isNotEmpty) {
      final p = LinesPalette.of(context);
      final orderWord = railRouteActive
          ? 'ROUTE ORDER'
          : (dayPlan != null && dayPlan.stopOrder.isNotEmpty)
              ? 'SAVED ORDER'
              : 'ADDED ORDER';
      widgets.add(Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 8, left: 4, right: 4),
        child: Row(
          children: [
            Flexible(
              child: Text('STOPS · ${allNormal.length}',
                  key: const ValueKey('sheet-stops-heading'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: LinesType.eyebrow(p.ink, size: 13)),
            ),
            const SizedBox(width: 8),
            // Gives way (ellipsis) before SELECT and SHARE do.
            Expanded(
              child: Text(orderWord,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: LinesType.eyebrow(p.quiet, size: 12)),
            ),
            if (_selectButton(ref) case final select?) ...[
              const SizedBox(width: 6),
              select,
            ],
            // The route as a picture, on the day's line while there is a
            // route to share (flow A; it left the layers sheet).
            if (_canShareRoute(ref)) ...[
              const SizedBox(width: 6),
              TextButton.icon(
                key: const ValueKey('sheet-share-route'),
                onPressed: () =>
                    ref.read(mapShareRouteRequestProvider.notifier).state++,
                style: TextButton.styleFrom(
                  foregroundColor: p.ink,
                  minimumSize: const Size(44, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  tapTargetSize: MaterialTapTargetSize.padded,
                ),
                icon: const Icon(Icons.ios_share_rounded, size: 16),
                label: Text('SHARE', style: LinesType.button(p.ink, size: 14)),
              ),
            ],
          ],
        ),
      ));
      final trip = ref.watch(realtimeActiveTripProvider).valueOrNull;
      if (trip != null) {
        widgets.add(ReorderedByLine(
          tripId: trip.id,
          ownerId: trip.userId,
          day: ref.watch(selectedDateProvider),
          plan: dayPlan,
          canEdit:
              ref.watch(hasActiveTripWriteAccessProvider).valueOrNull ?? false,
          padding: const EdgeInsets.only(left: 4, right: 4, bottom: 6),
        ));
      }
    }

    // Drag to reorder inside the day (flow plan, step 3), for members who
    // can edit; off while searching (the list then hides stops).
    final selecting = _selecting(ref);
    final canReorder = query.isEmpty &&
        !selecting &&
        (ref.watch(hasActiveTripWriteAccessProvider).valueOrNull ?? false);
    final selectedDay = ref.watch(selectedDateProvider);
    // The day's line (Lines), in the colour the map gives the day.
    final dayColor = _dayColor(context, ref, selectedDay);
    final lastRow = visibleRows.length - 1;
    // The day's times (board App-09): when the plan reaches and leaves each
    // stop, from the same timing check as the map's closing warnings. With
    // times the line moves right to make room for them on every row.
    final timings = railRouteActive && !ref.watch(allDaysModeProvider)
        ? {
            for (final t in ref.watch(tripSimulationProvider)?.stops ??
                const <StopTiming>[])
              t.locationId: t,
          }
        : const <String, StopTiming>{};
    final inset = timings.isEmpty ? 0.0 : kStopTimeColumn;
    // Behind the places already done the line is grey (board App-11).
    bool doneBefore(int idx) => idx > 0 && visibleRows[idx - 1].isDone;
    StopLine lineAt(int idx) => StopLine(
          color: dayColor,
          routed: railRouteActive,
          first: idx == 0,
          // The loop-home travel row carries the line on below the last stop.
          last: idx == lastRow && !(railsOn && hasReturnLeg),
          inset: inset,
          pastAbove: doneBefore(idx),
          pastBelow: visibleRows[idx].isDone,
        );
    StopLine railLineAt(int idx) => StopLine(
        color: dayColor,
        routed: true,
        inset: inset,
        pastAbove: doneBefore(idx));
    final railLine = railLineAt(0);
    final shownOrder = [
      for (final l in rows) l.id,
      for (final l in locations)
        if (l.isSkipped) l.id,
    ];

    // Today's next stop leads with "Go" (flow plan, "Directions and legs").
    final nextStopId = nextStopIdOn(visibleRows,
        day: selectedDay,
        now: DateTime.now(),
        id: (l) => l.id,
        done: (l) => l.isDone,
        skipped: (l) => l.isSkipped);

    // The day's stops, done ones in place. Rails key off the POSITION in
    // the unfiltered list (numbering shifts when the start stop leads it,
    // so `number` no longer equals position).
    for (var idx = 0; idx < visibleRows.length; idx++) {
      final location = visibleRows[idx];
      final Widget card;
      if (location.isDone) {
        card = OptimizedLocationCard(
          key: ValueKey('done_${location.id}'),
          location: location,
          number: -2,
          scrollController: scrollController,
          sheetController: sheetController,
          onLocationTap: onLocationTap,
          tripId: _mapTripId,
          day: selectedDay,
          // SELECT on the list picks rows; otherwise holding one carries it.
          selectable: selecting,
          line: lineAt(idx),
        );
      } else {
        final pos = allNormal.indexWhere((l) => l.id == location.id);
        String? incomingMode;
        if (railsOn) {
          final legIndex = railStartIsCurrent ? pos : pos - 1;
          if (legIndex >= 0 && legIndex < railLegDetails.length) {
            incomingMode = railLegDetails[legIndex]['mode'] as String?;
          }
          if (legIndex >= 0 && legIndex < railLegDetails.length) {
            final from = pos == 0
                ? (railStartIsCurrent ? railOrigin() : null)
                : allNormal[pos - 1];
            if (from != null) {
              widgets.add(LegRail(
                key: ValueKey('rail_${from.id}_${location.id}'),
                legIndex: legIndex,
                legData: railLegDetails[legIndex],
                from: from,
                to: location,
                line: railLineAt(idx),
                leaveAt: timings[from.id]?.departure,
              ));
            }
          }
        }
        card = OptimizedLocationCard(
          key: ValueKey(location.id),
          location: location,
          number: numberOf[location.id] ?? pos + 1,
          // A visit order only exists once the day is optimized.
          showNumber: railRouteActive,
          scrollController: scrollController,
          sheetController: sheetController,
          onLocationTap: onLocationTap,
          tripId: _mapTripId,
          day: selectedDay,
          selectable: selecting,
          line: lineAt(idx),
          hold: holds[location.id],
          isNextStop: location.id == nextStopId,
          goMode: incomingMode,
          timing: timings[location.id],
        );
      }
      widgets.add(StopReorderTarget<LocationModel>(
        key: ValueKey('reorder_${location.id}'),
        enabled: canReorder,
        index: idx,
        indexOf: (d) => visibleRows.indexWhere((l) => l.id == d.id),
        onMove: (d, {required after}) => _reorderOnMap(shownOrder, d, location,
            after: after, day: selectedDay),
        // Hold a stop to carry it (Sam, 2026-12-16: no drag handles).
        child: StopLongPressDrag<LocationModel>(
          data: location,
          label: location.name,
          enabled: canReorder,
          onDragStarted: _startDragScroll,
          onDragUpdate: (at) => _dragPointerY = at.dy,
          onDragEnded: _stopDragScroll,
          child: card,
        ),
      ));
    }

    // The loop-home rail + a quiet terminal row: the day ends where it
    // began. The accommodation is the day's first card (it's the start),
    // so it resolves locally by the leg's toId.
    if (railsOn && hasReturnLeg && allNormal.isNotEmpty) {
      final returnData = railLegDetails.last;
      final returnToId = returnData['toId'] as String?;
      LocationModel? home;
      for (final l in locations) {
        if (l.id == returnToId) {
          home = l;
          break;
        }
      }
      if (home != null) {
        widgets.add(LegRail(
          key: ValueKey('rail_return_${home.id}'),
          legIndex: railLegDetails.length - 1,
          legData: returnData,
          from: allNormal.last,
          to: home,
          line: railLine,
          leaveAt: timings[allNormal.last.id]?.departure,
        ));
        widgets.add(Padding(
          // Generous bottom clearance — this terminal row sat too close
          // to the Re-optimize button below the list.
          padding: EdgeInsets.fromLTRB(inset + kStopLineColumn + 8, 2, 0, 20),
          child: Row(children: [
            Icon(Icons.hotel_outlined,
                size: 15, color: LinesPalette.of(context).quiet),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                'Back at ${home.name}',
                style: LinesType.body(LinesPalette.of(context).quiet,
                    size: 13, weight: FontWeight.w600),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ]),
        ));
      }
    }

    // Under the day's stops: "Optimize Day 3", and after it the card that
    // compares with the order the day had (flow plan, step 3). The card
    // hides itself unless the last Optimize was pressed here, for this
    // day, and the day still has that order; while it shows it stands in
    // for the button.
    widgets.addAll(_optimizeUnderStops(context, ref,
        stops: allNormal, searching: query.isNotEmpty));

    // The skipped places, under the day's line: off the route, each on
    // its own short piece of line (Sam, 2026-12-19: the old cards went).
    if (skippedLocations.isNotEmpty) {
      final p = LinesPalette.of(context);
      widgets.add(Padding(
        padding: const EdgeInsets.only(top: 22, bottom: 4, left: 4, right: 4),
        child: Row(
          children: [
            Text('SKIPPED · ${skippedLocations.length}',
                key: const ValueKey('sheet-skipped-heading'),
                style: LinesType.eyebrow(p.ink, size: 13)),
            const SizedBox(width: 8),
            Expanded(
              child: Text('NOT ON THE ROUTE',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: LinesType.eyebrow(p.quiet, size: 12)),
            ),
          ],
        ),
      ));
      for (final location in skippedLocations) {
        widgets.add(OptimizedLocationCard(
          key: ValueKey('skipped_${location.id}'),
          location: location,
          number: -1,
          scrollController: scrollController,
          sheetController: sheetController,
          onLocationTap: onLocationTap,
          tripId: _mapTripId,
          day: selectedDay,
          selectable: selecting,
          line:
              StopLine(color: dayColor, routed: false, first: true, last: true),
        ));
      }
    }

    return widgets;
  }

  /// The colour the map gives [day] (Day 1 red, Day 2 blue…).
  Color _dayColor(BuildContext context, WidgetRef ref, DateTime day) =>
      ref.watch(
          tripDayColorsProvider)[DateTime(day.year, day.month, day.day)] ??
      LinesPalette.of(context).day(0);

  List<Widget> _optimizeUnderStops(BuildContext context, WidgetRef ref,
      {required List<LocationModel> stops, required bool searching}) {
    // Not while picking places: the bar holds what can be done then.
    if (searching || ref.watch(allDaysModeProvider) || _selecting(ref)) {
      return const [];
    }
    final tripId =
        ref.watch(realtimeActiveTripProvider.select((t) => t.valueOrNull?.id));
    final day = ref.watch(selectedDateProvider);
    final now = DateTime.now();
    // A past day keeps its order; seeing its route again is in the header.
    if (day.isBefore(DateTime(now.year, now.month, now.day))) return const [];
    // View-only members cannot change the order (flow plan, step 3).
    if (!(ref.watch(hasActiveTripWriteAccessProvider).valueOrNull ?? false)) {
      return const [];
    }
    final out = <Widget>[];
    final times = _dayTimes(ref);
    var cardShown = false;
    if (tripId != null && times != null) {
      cardShown = OptimizeResultCard.showing(ref,
              tripId: tripId, day: day, screen: 'map') !=
          null;
      out.add(OptimizeResultCard(
        tripId: tripId,
        day: day,
        screen: 'map',
        stays: times.stays,
        startMinute: times.startMinute,
        margin: const EdgeInsets.fromLTRB(4, 14, 4, 0),
        color: _dayColor(context, ref, day),
        onShare: () => ref.read(mapShareRouteRequestProvider.notifier).state++,
      ));
    }
    if (!cardShown) {
      final plan = ref.watch(selectedDayPlanProvider);
      out.add(OptimizeDayButton(
        day: day,
        dayLabel: ref.watch(activeTripDayLabelerProvider)(day),
        stopCount: stops.where((l) => !l.isAccommodation).length,
        routed: plan?.routed ?? false,
        joinedSince:
            joinedSinceRouted(plan, [for (final l in stops) l.id]).length,
        margin: const EdgeInsets.fromLTRB(4, 16, 4, 0),
        onPressed: () => showPlanSheet(context, initial: PlanScope.day),
        // The day's own route on the map can be taken off here (it left
        // the layers sheet; a preview has its own Clear route on the map).
        onClear: ref.watch(tripProvider.select(
                (s) => s.optimizedRoute.isNotEmpty && !s.isRoutePreview))
            ? () {
                AnalyticsService.instance.routeCleared(preview: false);
                ref.read(tripProvider.notifier).clearRouteByUser();
              }
            : null,
        color: _dayColor(context, ref, day),
      ));
    }
    return out;
  }

  /// A stop dropped on another stop of the day in the map's list: the
  /// day's order changes for everyone on the trip, and a routed day is
  /// drawn again along it.
  Future<void> _reorderOnMap(
    List<String> shown,
    LocationModel moved,
    LocationModel target, {
    required bool after,
    required DateTime day,
  }) async {
    final tripId = ref.read(realtimeActiveTripProvider).valueOrNull?.id;
    if (tripId == null) return;
    final repo = ref.read(dayPlanRepositoryProvider);
    final saved = await saveDayReorder(
      repo,
      tripId: tripId,
      day: day,
      shown: shown,
      movedId: moved.id,
      targetId: target.id,
      after: after,
      screen: 'map',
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

  /// Filter field for the plan list. Scope follows the active tab: the
  /// selected day's stops, or every stop in the trip.
  Widget _buildPlanSearchField(BuildContext context) {
    final p = LinesPalette.of(context);
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(4),
      borderSide: BorderSide(color: p.rule, width: 1.5),
    );

    return Padding(
      key: _searchFieldKey,
      padding: const EdgeInsets.only(top: 10),
      child: ValueListenableBuilder<String>(
        valueListenable: _searchQuery,
        builder: (context, query, _) {
          return TextField(
            cursorOpacityAnimates: false,
            controller: _searchController,
            onChanged: _onSearchChanged,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => FocusScope.of(context).unfocus(),
            onTap: () {
              // Expand the sheet first — otherwise the keyboard buries the
              // very results the user is typing to find.
              final ctrl = sheetController;
              if (ctrl != null &&
                  ctrl.isAttached &&
                  ctrl.size < _snapExpanded - 0.01) {
                ctrl.animateTo(
                  _snapExpanded,
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeOut,
                );
              }
            },
            style: LinesType.body(p.ink, size: 15),
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Search places in this trip',
              hintStyle: LinesType.body(p.quiet, size: 15),
              prefixIcon: Icon(Icons.search_rounded, size: 20, color: p.ink),
              prefixIconConstraints:
                  const BoxConstraints(minWidth: 40, minHeight: 40),
              suffixIcon: query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear search',
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () {
                        _searchController.clear();
                        _onSearchChanged('');
                        FocusScope.of(context).unfocus();
                      },
                    ),
              filled: true,
              fillColor: p.surface,
              contentPadding:
                  const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
              border: border,
              enabledBorder: border,
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(4),
                borderSide: BorderSide(color: p.actionLine, width: 2),
              ),
            ),
          );
        },
      ),
    );
  }

  /// Shown when a search returns nothing in the current scope. On the
  /// selected-day tab it also reports matches sitting on OTHER days —
  /// otherwise searching a 10-day trip from one day looks broken.
  /// Nothing on this day matches the query: the matches on other days,
  /// each a tap away (the day switches and the query stays), and the trip
  /// page for everything else.
  Widget _buildNoSearchMatches(
    BuildContext context,
    WidgetRef ref,
    String query,
  ) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.color?.withValues(alpha: 0.7);
    // Only in this branch: the whole-trip select is paid for by a search
    // that found nothing on the day, never by the common path.
    final all = ref.watch(tripProvider.select((s) => s.pinnedLocations));
    final hits = all.where((l) => _matchesQuery(l, query)).take(8).toList();
    final labeler = ref.read(activeTripDayLabelerProvider);
    final trip = ref.read(realtimeActiveTripProvider).valueOrNull;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
      child: Column(
        // Without this the Column expands to the full height its parent
        // offers, so the enclosing Center has nothing to center and the
        // message sticks to the top.
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.search_off_rounded, size: 44, color: muted),
          const SizedBox(height: 12),
          Text(
            'No places match "${query.trim()}" on this day',
            style: theme.textTheme.titleSmall,
            textAlign: TextAlign.center,
          ),
          if (hits.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (final l in hits)
              ListTile(
                dense: true,
                leading: const Icon(Icons.place_outlined),
                title:
                    Text(l.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(l.scheduledDate == null
                    ? 'To sort'
                    : labeler(l.scheduledDate!)),
                onTap: () {
                  final day = l.scheduledDate;
                  if (day == null) {
                    if (trip != null) {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => TripDetailsScreen(trip: trip)),
                      );
                    }
                    return;
                  }
                  AppHaptics.tick();
                  ref.read(allDaysModeProvider.notifier).state = false;
                  ref.read(selectedDateProvider.notifier).state =
                      DateTime(day.year, day.month, day.day);
                },
              ),
          ],
          if (trip != null) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => TripDetailsScreen(trip: trip)),
              ),
              icon: const Icon(Icons.list_alt_rounded, size: 18),
              label: const Text('Open trip page'),
            ),
          ],
        ],
      ),
    );
  }

  /// A past day's route, seen again: collapses the sheet onto the map and
  /// draws the day as it was optimized.
  Widget _viewRouteButton(BuildContext context, WidgetRef ref) {
    final p = LinesPalette.of(context);
    return OutlinedButton.icon(
      key: const ValueKey('sheet-view-route'),
      onPressed: () {
        ref.read(TripBottomSheet.viewHistoricalRouteProvider.notifier).state =
            true;
        final collapse = sheetController?.animateTo(
          _snapCollapsed,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
        );
        // Reset the list to the top after the sheet finishes
        // collapsing; animating during collapse fights the shrinking
        // viewport.
        void resetScroll() {
          if (_listScrollController.hasClients) {
            _listScrollController.jumpTo(0);
          }
        }

        if (collapse != null) {
          collapse.then((_) => resetScroll());
        } else {
          WidgetsBinding.instance.addPostFrameCallback((_) => resetScroll());
        }
      },
      icon: const Icon(Icons.visibility_outlined, size: 18),
      label: const Text('VIEW ROUTE'),
      style: OutlinedButton.styleFrom(
        foregroundColor: p.ink,
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        side: BorderSide(color: p.ink, width: 2),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        textStyle: LinesType.button(p.ink, size: 14),
      ),
    );
  }

  /// The map day's times (flow plan, step 3), the same the trip page
  /// heads the day with: the travel between the stops, the stay at each
  /// place still to visit, and the start. Null for a point-to-point preview
  /// and before a route is drawn.
  ({Duration travel, Duration stays, int startMinute})? _dayTimes(
      WidgetRef ref) {
    final preview = ref.watch(tripProvider.select((s) => s.isRoutePreview));
    final legs = ref.watch(tripProvider.select((s) => s.legDetails));
    final drawn = ref
        .watch(tripProvider.select((s) => s.optimizedLocationsForSelectedDate));
    if (preview || legs.isEmpty) return null;
    var travel = Duration.zero;
    for (final leg in legs) {
      final d = leg['duration'];
      if (d is Duration) travel += d;
    }
    final remaining = drawn.where((l) => !l.isDone && !l.isSkipped).toList();
    Duration stay(LocationModel l) =>
        l.isAccommodation ? Duration.zero : l.stayDuration;
    var stays =
        remaining.fold<Duration>(Duration.zero, (sum, l) => sum + stay(l));
    final plan = ref.watch(selectedDayPlanProvider);
    final session = ref.watch(tripStartTimeOverrideProvider);
    // Rebuilt by the pins' minute clock; the time itself is read fresh, the
    // same the trip page reads.
    ref.watch(pinClockProvider);
    final day = ref.watch(selectedDateProvider);
    final startMinute = dayStartMinute(
      planStart: plan?.startMinute,
      sessionStart: session == null ? null : session.hour * 60 + session.minute,
      now: DateTime.now(),
      day: day,
      arrivalStart: arrivalDayStart(
          ref.watch(realtimeActiveTripProvider).valueOrNull, day),
    );
    // Waiting for each first bus or train, and for stops held at a set
    // time (flow plan, step 4), counts as part of the day, as on the list
    // and the trip page.
    final setTimes = ref.watch(daySetTimesProvider);
    stays += dayWaits(
      startMinute: startMinute,
      day: day,
      legSeconds: [
        for (final leg in legs)
          leg['duration'] is Duration
              ? (leg['duration'] as Duration).inSeconds
              : 0,
      ],
      legArrives: [for (final leg in legs) leg['toId'] as String?],
      legDeparts: [for (final leg in legs) leg['departureTime'] as String?],
      legWalkSeconds: [
        for (final leg in legs)
          walkBeforeFirstRide(leg['transitSteps'] as List?)
      ],
      stops: [
        for (final l in remaining)
          (id: l.id, stay: stay(l), setMinute: setTimes[l.id]),
      ],
    );
    return (travel: travel, stays: stays, startMinute: startMinute);
  }

  String _formatDuration(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes % 60;

    if (hours > 0) {
      return '${hours}h ${minutes}m';
    } else {
      return '${minutes}m';
    }
  }
}
