import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/models/location_model.dart';
import 'package:voyza/models/saved_location.dart' show OpeningPeriod;
import 'package:voyza/providers/all_days_route_provider.dart';
import 'package:voyza/providers/map_ui_state_provider.dart';
import 'package:voyza/providers/trip_day_labeler_provider.dart';
import 'package:voyza/widgets/trip_day_picker.dart';
import 'package:voyza/utils/trip_day_labels.dart';
import 'package:voyza/providers/place_photo_refresh_provider.dart';
import 'package:voyza/providers/trip_listener_provider.dart';
import 'package:voyza/providers/trip_provider.dart';
import 'package:voyza/providers/trip_collaborator_provider.dart';
import 'package:voyza/services/place_photo_refresh_service.dart';
import 'package:voyza/widgets/accommodation_prompts.dart';
import 'package:voyza/widgets/location_detail_sheet.dart';
import 'package:voyza/widgets/location_photo_gallery.dart';
import 'package:voyza/widgets/move_to_trip_sheet.dart';
import 'package:voyza/widgets/photo_gallery_viewer.dart';
import 'package:voyza/widgets/stay_duration_dialog.dart';
import 'package:voyza/utils/date_picker_utils.dart';
import 'package:voyza/utils/same_day_place_guard.dart';
import 'package:voyza/utils/trip_date_validator.dart';
import 'package:voyza/widgets/app_toast.dart';
import 'stamp_sheet.dart';
import '../utils/next_stop.dart';
import '../services/analytics_service.dart';
import '../utils/external_app_links.dart';
import '../providers/maps_app_provider.dart';
import '../core/haptics.dart';
import '../services/subscription_limit_service.dart';
import 'package:voyza/core/lines.dart';
import 'package:voyza/core/theme.dart';
import 'package:voyza/widgets/stop_line.dart';
import 'package:voyza/models/stop_hold.dart';
import 'package:voyza/utils/trip_times.dart';
import 'package:voyza/widgets/stop_hold_sheet.dart';
import 'package:voyza/widgets/lines_action_sheet.dart';
import 'package:voyza/utils/place_tags.dart';
import 'package:voyza/services/timing_simulation.dart' show StopTiming;
import 'package:voyza/utils/stop_times_text.dart';

/// The place card — one widget for the map's plan sheet and the trip page.
///
/// Visual structure (collapsed):
///   [cover thumb] [index-led title + hours + "Stay" text button + actions row]
/// When expanded a horizontal photo strip is revealed below. The action row
/// is Done · Options · Map; the Options menu holds what the row lacks.
class OptimizedLocationCard extends ConsumerStatefulWidget {
  final LocationModel location;
  final int number;
  final ScrollController scrollController;
  final DraggableScrollableController? sheetController;
  final Function(LatLng)? onLocationTap;

  /// false = the day has no optimized route yet, so the "N." prefix (a
  /// visit order) is withheld; the start flag and done/skipped glyphs
  /// still show.
  final bool showNumber;

  /// The trip this row belongs to; gating reads THAT trip's write access.
  /// Null = the map's loose places (the map trip's access, as before).
  final String? tripId;

  /// The day the row is shown under; past days are read-only. Null with a
  /// [tripId] = a bucket row (Unscheduled, Not visited): never past.
  final DateTime? day;

  /// Day labels; defaults to the map trip's.
  final DayLabeler? labeler;

  /// Long-press and the checkbox take part in multi-select.
  final bool selectable;

  /// Inline gallery open from the start (the trip page's habit).
  final bool photosExpandedInitially;

  /// One quiet line under the hours ("Added 5 Nov 2026, 3:12 PM").
  final String? footnote;

  /// Trailing slot in the header row (the trip page's drag handle).
  final Widget? trailing;

  /// The other stops of the same day, for the detail sheet's From / To.
  final List<LocationModel>? siblings;

  /// Replaces the map button's default (zoom the map to this stop).
  final VoidCallback? onMapPressed;

  /// Awaited before any action (opening the sheet, Done, a menu item): the
  /// trip page makes its trip the map trip here.
  final Future<void> Function()? beforeAction;

  /// The Lines look: the stop is a row on its day's line, the number in
  /// the circle (Lines mockups, flow plan step 3). Null keeps the card.
  final StopLine? line;

  /// The stop is held in place for Optimize (flow plan, step 4): a small
  /// mark under its name, and "Hold in place" in Options shows the choice.
  final StopHold? hold;

  /// Where the card is, for the hold's analytics: 'map' or 'trip_page'.
  final String screen;

  /// Today's next stop (flow plan, "Directions and legs"): the card leads
  /// with "Go", which hands directions from where the phone is to a maps
  /// app in one tap.
  final bool isNextStop;

  /// The travel mode of the planned leg into this stop, for "Go"; null
  /// leaves it to the maps app.
  final String? goMode;

  /// When the day's plan reaches and leaves this stop (the map's timing
  /// check), for the time column left of the line and the closing chip
  /// (board App-09). Null: no times (a done stop, a day not yet a route).
  final StopTiming? timing;

  const OptimizedLocationCard({
    super.key,
    required this.location,
    required this.number,
    required this.scrollController,
    required this.sheetController,
    required this.onLocationTap,
    this.showNumber = true,
    this.tripId,
    this.day,
    this.labeler,
    this.selectable = true,
    this.photosExpandedInitially = false,
    this.footnote,
    this.trailing,
    this.siblings,
    this.onMapPressed,
    this.beforeAction,
    this.line,
    this.hold,
    this.screen = 'map',
    this.isNextStop = false,
    this.goMode,
    this.timing,
  });

  @override
  ConsumerState<OptimizedLocationCard> createState() =>
      _OptimizedLocationCardState();
}

class _OptimizedLocationCardState extends ConsumerState<OptimizedLocationCard> {
  late bool _isExpanded = widget.photosExpandedInitially;

  LocationModel get location => widget.location;
  int get number => widget.number;

  @override
  Widget build(BuildContext context) {
    final isHighlighted = ref
        .watch(highlightedLocationIdProvider.select((id) => id == location.id));
    final selectable = widget.selectable;
    final isSelectionMode = selectable && ref.watch(isSelectionModeProvider);
    final isSelected = selectable &&
        ref.watch(
            selectedLocationsProvider.select((s) => s.contains(location.id)));
    final hasWriteAccess = _watchWriteAccess();
    final canEdit = hasWriteAccess && !_isPastDay();

    final photoRefs = location.photoReferences;
    final hasPhotos = photoRefs.isNotEmpty;
    // Photos on screen: renew the Google references when they're old (that
    // is how photos added on Google Maps arrive) — failed tiles report
    // through _onPhotoLoadFailed.
    // (A stop on its day's line shows no photo; its place sheet does.)
    if (hasPhotos && widget.line == null) {
      ref.read(placePhotoRefreshProvider).noteShown(_photoRefreshTarget);
    }

    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    final accent = _accentColor(primary);

    if (widget.line != null) {
      return _buildLineRow(
        context,
        line: widget.line!,
        photoRefs: photoRefs,
        isHighlighted: isHighlighted,
        isSelectionMode: isSelectionMode,
        isSelected: isSelected,
        hasWriteAccess: hasWriteAccess,
        canEdit: canEdit,
      );
    }

    // A quiet solid tint: the trip-plan sheet is opaque (2026-10-12), so
    // the card needs its own contrast against the sheet's surface.
    final cardColor = isSelected
        ? primary.withValues(alpha: 0.18)
        : (isHighlighted
            ? primary.withValues(alpha: 0.10)
            : AppTheme.planSheetCardColor(context));

    return RepaintBoundary(
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        margin: const EdgeInsets.symmetric(vertical: 6),
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isHighlighted
                ? primary
                : theme.dividerColor.withValues(alpha: 0.08),
            width: isHighlighted ? 1.5 : 1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.06),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () =>
                  _handleTap(context, ref, isSelectionMode, isSelected),
              onLongPress: selectable
                  ? () => _handleLongPress(ref, isSelectionMode)
                  : null,
              // Stack instead of IntrinsicHeight: the bar is positioned to
              // fill the card vertically, so it naturally extends with the
              // photo gallery. IntrinsicHeight here would query the new
              // (collapsed) child's height while AnimatedSize is still
              // rendering at the old size, causing a transient overflow.
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: _buildHeaderRow(
                      context,
                      hasPhotos: hasPhotos,
                      photoRefs: photoRefs,
                      isSelectionMode: isSelectionMode,
                      isSelected: isSelected,
                      accent: accent,
                      hasWriteAccess: hasWriteAccess,
                      canEdit: canEdit,
                    ),
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOut,
                    alignment: Alignment.topCenter,
                    child: hasPhotos && _isExpanded
                        ? LocationPhotoGallery(
                            photoRefs: photoRefs,
                            heroTagPrefix: '${location.id}_photo',
                            title: location.name,
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                            onLoadFailed: _onPhotoLoadFailed,
                          )
                        : const SizedBox(width: double.infinity, height: 0),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The stop as a row on its day's line: the line and the circle in the
  /// left column, the name, hours, stay and actions beside them, the photo
  /// small on the right. Highlight and selection tint the row.
  Widget _buildLineRow(
    BuildContext context, {
    required StopLine line,
    required List<String> photoRefs,
    required bool isHighlighted,
    required bool isSelectionMode,
    required bool isSelected,
    required bool hasWriteAccess,
    required bool canEdit,
  }) {
    final p = LinesPalette.of(context);
    final rowColor = isSelected
        ? p.paleStrong
        : (isHighlighted ? p.pale : Colors.transparent);
    return RepaintBoundary(
      child: Material(
        color: rowColor,
        borderRadius: BorderRadius.circular(4),
        child: InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: () => _handleTap(context, ref, isSelectionMode, isSelected),
          onLongPress: widget.selectable
              ? () => _handleLongPress(ref, isSelectionMode)
              : null,
          child: Stack(
            children: [
              if (line.inset > 0 && widget.timing != null)
                Positioned(
                  left: 0,
                  top: kStopCircleTop - 1,
                  width: line.inset - 6,
                  child: _buildTimeColumn(context, p, widget.timing!),
                ),
              Positioned(
                left: line.inset,
                top: 0,
                bottom: 0,
                width: kStopLineColumn,
                child: CustomPaint(painter: StopLinePainter(line)),
              ),
              Positioned(
                left: line.inset + (kStopLineColumn - kStopCircleSize) / 2,
                top: kStopCircleTop,
                child: StopCircle(
                  line: line,
                  number: number == 0 ? 0 : (widget.showNumber ? number : null),
                  done: location.isDone,
                  skipped: location.isSkipped,
                ),
              ),
              Padding(
                padding: EdgeInsets.only(
                    left: line.inset + kStopLineColumn + 8,
                    top: 11,
                    bottom: 14,
                    right: 2),
                child: _nextStopFrame(
                  context,
                  line,
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: _buildLeanTitle(context, p, line)),
                          if (widget.trailing != null) ...[
                            const SizedBox(width: 2),
                            widget.trailing!,
                          ],
                          if (isSelectionMode) ...[
                            const SizedBox(width: 4),
                            _buildCheckbox(ref, isSelected),
                          ],
                        ],
                      ),
                      // Only today's next stop keeps buttons on the line
                      // (I'M HERE and GO, board App-11); every other action
                      // is in the place sheet's ⋯ list.
                      if (!isSelectionMode && _nextUp) ...[
                        const SizedBox(height: 8),
                        _buildActions(context, hasWriteAccess, canEdit,
                            line: line),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The time column left of the line (board App-09): when the plan gets
  /// here, bold, and "to 14:40" when it leaves. Today's next stop and a
  /// stay (no visit to time) show the arrival only.
  Widget _buildTimeColumn(
      BuildContext context, LinesPalette p, StopTiming timing) {
    String clock(DateTime t) =>
        formatMinuteOfDay(context, t.hour * 60 + t.minute);
    final showLeave = !_nextUp &&
        !location.isAccommodation &&
        timing.departure.isAfter(timing.arrival);
    return Column(
      key: ValueKey('stop-time-${location.id}'),
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerRight,
          child: Text(clock(timing.arrival),
              maxLines: 1, style: LinesType.button(p.ink, size: 15)),
        ),
        if (showLeave)
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text('to ${clock(timing.departure)}',
                maxLines: 1, style: LinesType.body(p.quiet, size: 11)),
          ),
      ],
    );
  }

  /// The stop on its line as on boards App-06 / App-09: the name, what it
  /// is and how long you stay ("Temple · 1 h 30"), and chips for what needs
  /// an eye (held, might be closed, a stay over several days). Hours,
  /// photos and the rest are in the place sheet, a tap away.
  Widget _buildLeanTitle(BuildContext context, LinesPalette p, StopLine line) {
    final muted = location.isSkipped || location.isDone;
    final tag = placeTagFromKey(location.tag);
    final stay = _leanStay(location.stayDuration);
    final parts = [
      if (location.isSkipped) 'Not visited' else if (location.isDone) 'Done',
      if (tag != null) placeTagLabel(tag, location.placeTypes),
      if (stay != null && !location.isAccommodation) stay,
    ];
    final mightBeClosed = !location.isDone &&
        !location.isSkipped &&
        _hoursSubtitle() == kMightBeClosedLabel;
    final timing = widget.timing;
    final timeChip = timing == null || location.isDone || location.isSkipped
        ? null
        : stopTimingChip(
            stop: location,
            timing: timing,
            clock: (t) => formatMinuteOfDay(context, t.hour * 60 + t.minute),
            closedAllDayShown: mightBeClosed,
          );
    final chips = <Widget>[
      if (widget.hold != null) HoldMark(hold: widget.hold!, color: line.color),
      if (timeChip != null)
        _LeanChip(
          key: ValueKey('stop-time-chip-${location.id}'),
          icon: Icons.schedule_rounded,
          label: timeChip.label,
          fill: timeChip.tone == StopChipTone.alert ? p.error : p.closingFill,
          ink: timeChip.tone == StopChipTone.alert
              ? p.onDay(p.error)
              : p.closingText,
        ),
      if (mightBeClosed)
        _LeanChip(
          key: ValueKey('might-be-closed-${location.id}'),
          icon: Icons.schedule_rounded,
          label: 'Might be closed',
          fill: p.closingFill,
          ink: p.closingText,
        ),
      if (location.isMultiDay) _buildStayChip(context),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          location.name.toUpperCase(),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: LinesType.heading(muted ? p.quiet : p.ink, size: 18).copyWith(
            height: 1.15,
            decoration: location.isSkipped ? TextDecoration.lineThrough : null,
          ),
        ),
        if (parts.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            parts.join(' · '),
            key: ValueKey('stop-line-${location.id}'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: LinesType.body(p.quiet, size: 13),
          ),
        ],
        if (chips.isNotEmpty) ...[
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 4, children: chips),
        ],
      ],
    );
  }

  /// "1 h 30", "45 min", "2 h"; null for no stay set.
  static String? _leanStay(Duration d) {
    final minutes = d.inMinutes;
    if (minutes <= 0) return null;
    final h = minutes ~/ 60, m = minutes % 60;
    if (h == 0) return '$m min';
    if (m == 0) return '$h h';
    return '$h h ${m.toString().padLeft(2, '0')}';
  }

  /// This trip's write access, read once (outside build).
  bool _readWriteAccess() {
    final tripId = widget.tripId;
    if (tripId != null) {
      return ref.read(hasWriteAccessProvider(tripId)).valueOrNull ?? false;
    }
    return ref.read(hasActiveTripWriteAccessProvider).valueOrNull ?? false;
  }

  void _markDone(String source) => _run(() => _isToday()
      ? markHere(context, ref, location,
          source: source, dayStops: widget.siblings)
      : ref
          .read(tripProvider.notifier)
          .markLocationsAsDone({location.id}, source: source));

  /// Flies the map to this stop (the trip page hands in its own).
  void _showOnMap() {
    final own = widget.onMapPressed;
    if (own != null) {
      own();
      return;
    }
    // The camera must land on a day where this stop's pin exists. If the
    // selected day doesn't include it (and we're not in All-days view,
    // which shows everything), jump the day strip to the stop's day first.
    final sched = widget.location.scheduledDate;
    if (sched != null &&
        !ref.read(allDaysModeProvider) &&
        !widget.location.isActiveOnDate(ref.read(selectedDateProvider))) {
      ref.read(selectedDateProvider.notifier).state =
          DateTime(sched.year, sched.month, sched.day);
    }
    ref.read(mapZoomToLocationRequestProvider.notifier).state =
        MapZoomToLocationRequest(widget.location.coordinates);
  }

  /// Everything you can do with the stop, as one Lines list: the place
  /// sheet's ⋯ (what the row's Done · Options · Map buttons held before).
  Future<void> _openStopOptions(BuildContext context) async {
    if (!mounted) return;
    final hasWriteAccess = _readWriteAccess();
    final canEdit = hasWriteAccess && !_isPastDay();
    final tripId = widget.tripId;
    final inTrip = tripId != null && hasWriteAccess;
    final canHold = tripId != null &&
        widget.day != null &&
        !location.isDone &&
        !location.isSkipped;
    final hold = widget.hold;
    final value = await showLinesActions<String>(
      context,
      eyebrow: 'STOP',
      title: location.name,
      actions: [
        if (hasWriteAccess && !location.isSkipped)
          location.isDone
              ? const LinesAction('undone',
                  icon: Icons.undo_rounded, label: 'Not done yet')
              : const LinesAction('done',
                  icon: Icons.check_rounded, label: 'Mark as done'),
        if (canEdit)
          location.isSkipped
              ? const LinesAction('unskip',
                  icon: Icons.add_circle_outline, label: 'Un-skip')
              : const LinesAction('skip',
                  icon: Icons.remove_circle_outline,
                  label: 'Skip',
                  subtitle: "It stays on the day as not visited"),
        if (canEdit)
          const LinesAction('move',
              icon: Icons.calendar_today_outlined,
              label: 'Move to another day'),
        if (canEdit && canHold)
          LinesAction('hold',
              icon: Icons.push_pin_outlined,
              label: hold == null
                  ? 'Hold in place'
                  : 'Held: ${hold.label((m) => formatMinuteOfDay(context, m))}',
              subtitle:
                  hold == null ? 'Optimize keeps it where you put it' : null),
        if (inTrip)
          const LinesAction('move_trip',
              icon: Icons.luggage_outlined, label: 'Move to another trip'),
        const LinesAction('copy',
            icon: Icons.copy_rounded, label: 'Copy to another day'),
        const LinesAction('map',
            icon: Icons.map_outlined, label: 'Show on the map'),
        if (inTrip)
          const LinesAction('remove_from_trip',
              icon: Icons.link_off, label: 'Remove from trip'),
        if (hasWriteAccess)
          const LinesAction('delete',
              icon: Icons.delete_outline, label: 'Delete', destructive: true),
      ],
    );
    if (value == null || !mounted || !context.mounted) return;
    switch (value) {
      case 'done':
        _markDone('card');
      case 'undone':
        await _run(() => ref
            .read(tripProvider.notifier)
            .unmarkLocationsAsDone({location.id}));
      case 'map':
        _showOnMap();
      default:
        await _run(() => _handleMenuSelection(context, value, ref, tripId));
    }
  }

  /// Today's next stop on the line (Lines "Today" mockup): framed in the
  /// day's colour under "NEXT STOP", with how far it is from the phone.
  /// Other rows pass through.
  Widget _nextStopFrame(BuildContext context, StopLine line, Widget child) {
    if (!_nextUp) return child;
    final p = LinesPalette.of(context);
    final device = ref.watch(tripProvider.select((s) => s.currentLocation));
    return Container(
      key: ValueKey('next_stop_${location.id}'),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border.all(color: line.color, width: 2),
        borderRadius: BorderRadius.circular(4),
      ),
      padding: const EdgeInsets.fromLTRB(10, 8, 8, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('NEXT STOP', style: LinesType.eyebrow(line.color, size: 11)),
              const Spacer(),
              if (device != null)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  color: line.color,
                  child: Text(
                    awayLabel(device, location.coordinates).toUpperCase(),
                    key: ValueKey('away_${location.id}'),
                    style: LinesType.eyebrow(Colors.white, size: 11),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          child,
        ],
      ),
    );
  }

  /// One bool select: this trip's write access, or the map trip's for a
  /// loose place. Retained through reloads (`valueOrNull`), so a refresh
  /// never blinks the controls.
  bool _watchWriteAccess() {
    final tripId = widget.tripId;
    if (tripId != null) {
      return ref.watch(
          hasWriteAccessProvider(tripId).select((a) => a.valueOrNull ?? false));
    }
    return ref.watch(
        hasActiveTripWriteAccessProvider.select((a) => a.valueOrNull ?? false));
  }

  /// The gating day: the row's own; the map's selected day for a loose
  /// place; none (never past) for a trip's bucket row.
  DateTime? _gateDay() {
    if (widget.day != null) return widget.day;
    if (widget.tripId != null) return null;
    return ref.watch(selectedDateProvider);
  }

  /// The row's day is today.
  bool _isToday() {
    final day = _gateDay() ?? location.scheduledDate;
    return day != null && _sameDay(day, DateTime.now());
  }

  /// Today's next stop, not yet done or skipped.
  bool get _nextUp =>
      widget.isNextStop && !location.isDone && !location.isSkipped;

  bool _isPastDay() {
    final day = _gateDay();
    if (day == null) return false;
    final now = DateTime.now();
    return day.isBefore(DateTime(now.year, now.month, now.day));
  }

  /// Every action first waits for [OptimizedLocationCard.beforeAction].
  Future<void> _run(FutureOr<void> Function() action) async {
    final before = widget.beforeAction;
    if (before != null) await before();
    if (!mounted) return;
    await action();
  }

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  /// Hours-line text for a weekday Google lists no opening period on.
  static const String kMightBeClosedLabel = 'Might be closed on this date';

  /// Opening–closing hours for the day this stop is planned on. Falls back
  /// to an explicit "not found" line rather than an empty subtitle, so the
  /// card always reads the same shape.
  String _hoursSubtitle() {
    const notFound = 'Opening and closing time not found';
    final hours = location.googleOpeningHours;
    if (hours == null || hours.isEmpty) return notFound;
    if (hours.length == 1 && hours.first.isAlwaysOpen) return 'Open 24 hours';

    // A trip without dates has no weekday to look up: show the hours when
    // they're the same every day, otherwise say they vary.
    if (_labeler.tbd) return _undatedHoursSubtitle(hours);

    // Google's weekday numbering: Sunday = 0 … Saturday = 6 (Dart's
    // DateTime.weekday is Monday = 1 … Sunday = 7).
    final day = location.scheduledDate ?? DateTime.now();
    final googleDay = day.weekday % 7;

    final periods = hours.where((p) => p.openDay == googleDay).toList();
    // A "might": Google's hours are often stale or incomplete, so this is
    // a prompt to double-check, never a verdict. Rendered in amber.
    if (periods.isEmpty) return kMightBeClosedLabel;
    return periods.map((p) {
      final open = _formatClockMinutes(p.openMinutes);
      final close = p.closeMinutes;
      if (close == null) return 'Opens $open';
      return '$open – ${_formatClockMinutes(close)}';
    }).join(', ');
  }

  String _formatClockMinutes(int minutes) {
    final h = (minutes ~/ 60) % 24;
    final m = minutes % 60;
    return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
  }

  Color _accentColor(Color primary) {
    if (location.isDone) return Colors.green.shade500;
    if (location.isSkipped) return Colors.grey.shade500;
    return primary;
  }

  PhotoRefreshTarget get _photoRefreshTarget =>
      PhotoRefreshTarget.fromModel(location);

  void _onPhotoLoadFailed() =>
      ref.read(placePhotoRefreshProvider).noteLoadFailed(_photoRefreshTarget);

  Widget _buildHeaderRow(
    BuildContext context, {
    required bool hasPhotos,
    required List<String> photoRefs,
    required bool isSelectionMode,
    required bool isSelected,
    required Color accent,
    required bool hasWriteAccess,
    required bool canEdit,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (hasPhotos) ...[
          LocationPhotoThumbnail(
            photoRef: photoRefs.first,
            size: 108,
            extraCount: photoRefs.length > 1 ? photoRefs.length - 1 : null,
            onLoadFailed: _onPhotoLoadFailed,
            // The image IS the photos affordance: tapping it opens the
            // full-screen carousel. The rest of the card still opens the
            // location detail modal (selection mode keeps its toggle).
            onTap: () => isSelectionMode
                ? _handleTap(context, ref, isSelectionMode, isSelected)
                : showPhotoGalleryViewer(
                    context: context,
                    photoUrls: photoRefs.map(resolveLocationPhotoUrl).toList(),
                    initialIndex: 0,
                    title: location.name,
                  ),
          ),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildTitleBlock(context, accent, hasPhotos: hasPhotos),
              if (!isSelectionMode) ...[
                const SizedBox(height: 2),
                _buildStayButton(context, canEdit),
                const SizedBox(height: 6),
                _buildActions(context, hasWriteAccess, canEdit),
              ],
            ],
          ),
        ),
        if (widget.trailing != null) ...[
          const SizedBox(width: 2),
          widget.trailing!,
        ],
        if (isSelectionMode) ...[
          const SizedBox(width: 4),
          _buildCheckbox(ref, isSelected),
        ],
      ],
    );
  }

  /// Done · Options · Map. Done is the one-tap action on the road; the
  /// menu holds the rest; the square flies the map to this stop.
  Widget _buildActions(BuildContext context, bool hasWriteAccess, bool canEdit,
      {StopLine? line}) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    final p = line == null ? null : LinesPalette.of(context);

    ButtonStyle style(Color bg) => FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          // Lines: one pale fill for all three, square corners.
          backgroundColor: p?.pale ?? bg,
          foregroundColor: theme.colorScheme.onSurface,
          minimumSize: Size(0, p == null ? 40 : 36),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(p == null ? 12 : 4)),
          textStyle:
              theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
        );

    final done = location.isDone;
    final nextUp = _nextUp;
    final onToday = _isToday();
    void markDone(String source) => _run(() => onToday
        ? markHere(context, ref, location,
            source: source, dayStops: widget.siblings)
        : ref
            .read(tripProvider.notifier)
            .markLocationsAsDone({location.id}, source: source));
    final shape = RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(p == null ? 12 : 4));
    final strong =
        theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700);
    return Row(
      children: [
        if (nextUp) ...[
          // Today's next stop (flow plan, "On the trip"): "I'm here" marks
          // it and stamps it; "Go" hands directions to a maps app.
          Expanded(
            child: FilledButton.icon(
              key: ValueKey('here_${location.id}'),
              onPressed: !hasWriteAccess
                  ? null
                  : () {
                      AppHaptics.medium();
                      markDone('here');
                    },
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                backgroundColor: line?.color ?? primary,
                foregroundColor: Colors.white,
                minimumSize: Size(0, p == null ? 40 : 44),
                shape: shape,
                textStyle: strong,
              ),
              icon: const Icon(Icons.check_rounded, size: 18),
              // In capitals on the day's line (board App-11).
              label: Text(p == null ? "I'm here" : "I'M HERE",
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: p == null
                      ? null
                      : LinesType.button(Colors.white, size: 16)),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              key: ValueKey('go_${location.id}'),
              onPressed: () {
                AppHaptics.light();
                final app = ref.read(mapsAppProvider);
                AnalyticsService.instance
                    .directionsOpened(source: 'go', app: app.name, from: 'me');
                openDirections(
                  app: app,
                  destination: location,
                  mode: widget.goMode,
                  navigate: true,
                );
              },
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                foregroundColor: p?.ink ?? primary,
                side: BorderSide(color: p?.ink ?? primary, width: 1.5),
                minimumSize: Size(0, p == null ? 40 : 44),
                shape: shape,
                textStyle: strong,
              ),
              icon: const Icon(Icons.navigation_outlined, size: 18),
              label: Text(p == null ? 'Go' : 'GO',
                  maxLines: 1,
                  style: p == null ? null : LinesType.button(p.ink, size: 16)),
            ),
          ),
          const SizedBox(width: 8),
        ] else ...[
          Expanded(
            child: FilledButton.icon(
              onPressed: !hasWriteAccess
                  ? null
                  : () => done
                      ? _run(() => ref
                          .read(tripProvider.notifier)
                          .unmarkLocationsAsDone({location.id}))
                      : markDone('card'),
              style: style(done
                  ? theme.colorScheme.onSurface.withValues(alpha: 0.10)
                  : Colors.green.withValues(alpha: 0.22)),
              icon: Icon(done ? Icons.undo_rounded : Icons.check_rounded,
                  size: 18,
                  color: done
                      ? theme.colorScheme.onSurface
                      : (line?.color ?? Colors.green)),
              label: Text(done ? 'Undo' : 'Done',
                  maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
          const SizedBox(width: 10),
        ],
        if (nextUp && line == null)
          // The next stop's two buttons get the width; Options shrinks to
          // a square (flow plan: Skip and the rest stay in Options). On
          // the line the place sheet's ⋯ has them instead.
          SizedBox(
            width: 44,
            child: _buildOptionsButton(
              context,
              ref,
              style(theme.colorScheme.onSurface.withValues(alpha: 0.10))
                  .copyWith(
                      padding: const WidgetStatePropertyAll(EdgeInsets.zero)),
              hasWriteAccess: hasWriteAccess,
              canEdit: canEdit,
              compact: true,
            ),
          )
        else if (!nextUp)
          Expanded(
            child: _buildOptionsButton(
              context,
              ref,
              style(theme.colorScheme.onSurface.withValues(alpha: 0.10)),
              hasWriteAccess: hasWriteAccess,
              canEdit: canEdit,
            ),
          ),
        // Square map button: collapses the plan sheet and flies the camera
        // to this stop (request consumed by MapScreen); the trip page
        // hands in its own. The next stop's card keeps to its two buttons.
        if (!nextUp) ...[
          const SizedBox(width: 10),
          SizedBox(
            width: 44,
            child: FilledButton(
              onPressed: widget.onMapPressed ??
                  () {
                    // The camera must land on a day where this stop's pin exists.
                    // If the selected day doesn't include it (and we're not in
                    // All-days view, which shows everything), jump the day strip
                    // to the stop's scheduled day first.
                    final sched = widget.location.scheduledDate;
                    if (sched != null &&
                        !ref.read(allDaysModeProvider) &&
                        !widget.location
                            .isActiveOnDate(ref.read(selectedDateProvider))) {
                      ref.read(selectedDateProvider.notifier).state =
                          DateTime(sched.year, sched.month, sched.day);
                    }
                    ref.read(mapZoomToLocationRequestProvider.notifier).state =
                        MapZoomToLocationRequest(widget.location.coordinates);
                  },
              style: style(primary.withValues(alpha: 0.18)).copyWith(
                padding: const WidgetStatePropertyAll(EdgeInsets.zero),
              ),
              child: Icon(Icons.map_rounded,
                  size: 20, color: p == null ? primary : p.ink),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildTitleBlock(BuildContext context, Color accent,
      {required bool hasPhotos, StopLine? line}) {
    final theme = Theme.of(context);
    final p = line == null ? null : LinesPalette.of(context);
    final mutedColor =
        p?.quiet ?? theme.textTheme.bodyMedium?.color?.withValues(alpha: 0.7);
    final titleStyle = (p == null
            ? theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)
            : LinesType.heading(p.ink, size: 18).copyWith(height: 1.15))
        ?.copyWith(
      decoration: location.isSkipped ? TextDecoration.lineThrough : null,
      color: location.isSkipped ? mutedColor : null,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              // "1. A Symphony of Lights" — the index leads the name (it
              // used to live in a separate accent bar). Done/skipped stops
              // swap the number for their status glyph, keeping the
              // information the bar carried.
              child: Text.rich(
                TextSpan(
                  children: [
                    if (line != null)
                      const TextSpan()
                    else if (location.isDone)
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: Icon(Icons.check_circle_rounded,
                              size: 18, color: accent),
                        ),
                      )
                    else if (location.isSkipped)
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: Icon(Icons.remove_circle_outline_rounded,
                              size: 18, color: accent),
                        ),
                      )
                    else if (number == 0)
                      // Number 0 = this stop is the route's START anchor —
                      // mirror the map's flag pin instead of a misleading
                      // "0." (map stop 1 == list stop 1 from here on).
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child:
                              Icon(Icons.flag_rounded, size: 18, color: accent),
                        ),
                      )
                    else if (widget.showNumber)
                      TextSpan(
                        text: '$number. ',
                        style: titleStyle?.copyWith(color: accent),
                      ),
                    TextSpan(
                        text: line == null
                            ? location.name
                            : location.name.toUpperCase()),
                  ],
                ),
                style: titleStyle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (location.isMultiDay) ...[
              const SizedBox(width: 6),
              _buildStayChip(context),
            ],
            if (hasPhotos) ...[
              const SizedBox(width: 2),
              SizedBox(
                width: 28,
                height: 28,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                  tooltip: _isExpanded ? 'Hide photos' : 'Show photos',
                  icon: AnimatedRotation(
                    turns: _isExpanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: const Icon(Icons.expand_more, size: 20),
                  ),
                  onPressed: () => setState(() => _isExpanded = !_isExpanded),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 4),
        if (widget.hold != null) ...[
          HoldMark(
            hold: widget.hold!,
            color: line?.color ?? theme.colorScheme.primary,
          ),
          const SizedBox(height: 3),
        ],
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Builder(builder: (context) {
              final hoursText = _hoursSubtitle();
              final caution = hoursText == kMightBeClosedLabel;
              // Lines: the closing badge's dark amber reads on white.
              final amber = p?.closingText ?? const Color(0xFFFFB300);
              return Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                        caution
                            ? Icons.warning_amber_rounded
                            : Icons.access_time_rounded,
                        size: 13,
                        color: caution ? amber : mutedColor),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        hoursText,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: caution ? amber : mutedColor,
                          fontWeight: caution ? FontWeight.w600 : null,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
        if (widget.footnote != null) ...[
          const SizedBox(height: 2),
          Text(
            widget.footnote!,
            style: theme.textTheme.labelSmall?.copyWith(color: mutedColor),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ],
    );
  }

  /// "Stay: 1h 30m" — borderless text button in the primary color, the
  /// affordance for editing how long the user plans to spend at this stop
  /// (the detail modal's old "Set Stay" button now lives here, visible at a
  /// glance in the plan list).
  Widget _buildStayButton(BuildContext context, bool canEdit) {
    final theme = Theme.of(context);

    return TextButton.icon(
      onPressed: canEdit
          ? () => _run(() => showStayDurationDialog(context, ref, location))
          : null,
      icon: const Icon(Icons.timer_outlined, size: 14),
      label: Text('Stay: ${_formatDuration(location.stayDuration)}'),
      style: TextButton.styleFrom(
        foregroundColor: theme.colorScheme.primary,
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        minimumSize: const Size(0, 28),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle:
            theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
      ),
    );
  }

  /// Day labels for this row's trip ("Day N" while it has no dates).
  DayLabeler get _labeler =>
      widget.labeler ?? ref.read(activeTripDayLabelerProvider);

  /// Hours line when the trip has no weekday to look up: one line when
  /// every weekday shares the same periods, otherwise a nudge to set dates.
  String _undatedHoursSubtitle(List<OpeningPeriod> hours) {
    String? common;
    for (var day = 0; day < 7; day++) {
      final periods = hours.where((p) => p.openDay == day).map((p) {
        final open = _formatClockMinutes(p.openMinutes);
        final close = p.closeMinutes;
        return close == null
            ? 'Opens $open'
            : '$open – ${_formatClockMinutes(close)}';
      }).join(', ');
      if (periods.isEmpty) return 'Hours vary by day — set trip dates to check';
      if (common == null) {
        common = periods;
      } else if (common != periods) {
        return 'Hours vary by day — set trip dates to check';
      }
    }
    return common ?? 'Opening and closing time not found';
  }

  /// Compact hotel chip surfaced next to the title when this location is a
  /// multi-day stay. Reads `scheduledDate`/`scheduledEndDate` directly —
  /// guarded by [LocationModel.isMultiDay] at the call site, so both are
  /// non-null here.
  Widget _buildStayChip(BuildContext context) {
    final theme = Theme.of(context);
    final start = location.scheduledDate!;
    final end = location.scheduledEndDate!;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: theme.colorScheme.primary.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: theme.colorScheme.primary.withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.hotel_rounded, size: 12, color: theme.colorScheme.primary),
          const SizedBox(width: 4),
          Text(
            _labeler.range(start, end),
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _handleTap(BuildContext context, WidgetRef ref,
      bool isSelectionMode, bool isSelected) async {
    if (isSelectionMode) {
      final selectedNotifier = ref.read(selectedLocationsProvider.notifier);
      if (isSelected) {
        selectedNotifier.update((state) => state.difference({location.id}));
      } else {
        selectedNotifier.update((state) => state.union({location.id}));
      }
      return;
    }
    await _run(() {
      if (!context.mounted) return;
      showModalBottomSheet(
        context: context,
        backgroundColor: Colors.transparent,
        isScrollControlled: true,
        // Keep a full-height sheet (photos + hours + multi-day on small
        // screens) from rendering its header under the status bar/notch.
        useSafeArea: true,
        builder: (modalContext) => LocationDetailSheet(
          location: location,
          number: number,
          parentScrollController: widget.scrollController,
          parentSheetController: widget.sheetController,
          onLocationTap: widget.onLocationTap,
          locationsForDate: widget.siblings,
          tripId: widget.tripId,
          onOptions: () => _openStopOptions(this.context),
        ),
      );
    });
  }

  void _handleLongPress(WidgetRef ref, bool isSelectionMode) {
    if (!isSelectionMode) {
      ref.read(isSelectionModeProvider.notifier).state = true;
      ref
          .read(selectedLocationsProvider.notifier)
          .update((state) => state.union({location.id}));
    }
  }

  Widget _buildCheckbox(WidgetRef ref, bool isSelected) {
    return Checkbox(
      value: isSelected,
      onChanged: (bool? value) {
        final selectedNotifier = ref.read(selectedLocationsProvider.notifier);
        if (value == true) {
          selectedNotifier.update((state) => state.union({location.id}));
        } else {
          selectedNotifier.update((state) => state.difference({location.id}));
        }
      },
    );
  }

  /// "Options" — the SAME menu the three-dot icon used to open, presented
  /// as the mockup's labeled button. [style] comes from the actions row so
  /// both buttons share one shape.
  Widget _buildOptionsButton(
    BuildContext context,
    WidgetRef ref,
    ButtonStyle style, {
    required bool hasWriteAccess,
    required bool canEdit,
    bool compact = false,
  }) {
    return _buildPopupMenu(
      context,
      ref,
      hasWriteAccess: hasWriteAccess,
      canEdit: canEdit,
      child: FilledButton(
        // The PopupMenuButton wrapper owns the gesture; this button just
        // draws and forwards the tap to it.
        onPressed: null,
        style: style.copyWith(
          backgroundColor: WidgetStateProperty.resolveWith(
              (_) => style.backgroundColor?.resolve({}) ?? Colors.transparent),
          foregroundColor: WidgetStateProperty.resolveWith((_) =>
              style.foregroundColor?.resolve({}) ??
              Theme.of(context).colorScheme.onSurface),
        ),
        child: compact
            ? const Icon(Icons.more_horiz_rounded,
                size: 22, semanticLabel: 'Options')
            : const Text('Options', maxLines: 1),
      ),
    );
  }

  Widget _buildPopupMenu(
    BuildContext context,
    WidgetRef ref, {
    required bool hasWriteAccess,
    required bool canEdit,
    Widget? child,
  }) {
    // "Move to another trip" and "Remove from trip" only make sense for a
    // place that is IN a trip; loose places on the map use the detail
    // sheet's "Add to trip" instead.
    final tripId = widget.tripId;
    final canRemoveFromTrip = tripId != null && hasWriteAccess;
    // Holding is about the day's route: a stop still to visit, on a day.
    final canHold = tripId != null &&
        widget.day != null &&
        !location.isDone &&
        !location.isSkipped;

    return PopupMenuButton<String>(
      padding: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      // Rounded corners must clip the ListTile ink of the first/last items.
      clipBehavior: Clip.antiAlias,
      // With [child] the button renders as the labeled "Options" control;
      // without it, the classic three-dot icon (other call sites).
      icon: child == null ? const Icon(Icons.more_vert, size: 22) : null,
      child: child,
      onSelected: (value) {
        if (!hasWriteAccess && value != 'copy') {
          AppToast.warning(
            context,
            'You don\'t have permission to modify locations in this trip.',
          );
          return;
        }
        _run(() => _handleMenuSelection(context, value, ref, tripId));
      },
      itemBuilder: (context) {
        return [
          if (location.isSkipped)
            PopupMenuItem<String>(
              value: 'unskip',
              enabled: canEdit,
              child: ListTile(
                  leading: Icon(Icons.add_circle_outline,
                      color: canEdit ? null : Colors.grey),
                  title: Text('Un-skip',
                      style: TextStyle(color: canEdit ? null : Colors.grey))),
            )
          else
            PopupMenuItem<String>(
              value: 'skip',
              enabled: canEdit,
              child: ListTile(
                  leading: Icon(Icons.remove_circle_outline,
                      color: canEdit ? null : Colors.grey),
                  title: Text('Skip',
                      style: TextStyle(color: canEdit ? null : Colors.grey))),
            ),
          PopupMenuItem<String>(
            value: 'move',
            enabled: canEdit,
            child: ListTile(
                leading: Icon(Icons.calendar_today_outlined,
                    color: canEdit ? null : Colors.grey),
                title: Text('Move to another day',
                    style: TextStyle(color: canEdit ? null : Colors.grey))),
          ),
          if (canHold)
            PopupMenuItem<String>(
              value: 'hold',
              enabled: canEdit,
              child: ListTile(
                  leading: Icon(Icons.push_pin_outlined,
                      color: canEdit ? null : Colors.grey),
                  title: Text(
                      widget.hold == null
                          ? 'Hold in place'
                          : 'Held: ${widget.hold!.label((m) => formatMinuteOfDay(context, m))}',
                      style: TextStyle(color: canEdit ? null : Colors.grey))),
            ),
          // Only a place that is IN a trip can move to another one; loose
          // places use "Add to trip" from the detail sheet instead.
          if (tripId != null)
            PopupMenuItem<String>(
              value: 'move_trip',
              enabled: hasWriteAccess,
              child: ListTile(
                  leading: Icon(Icons.luggage_outlined,
                      color: hasWriteAccess ? null : Colors.grey),
                  title: Text('Move to another trip',
                      style: TextStyle(
                          color: hasWriteAccess ? null : Colors.grey))),
            ),
          const PopupMenuItem<String>(
            value: 'copy',
            child: ListTile(
                leading: Icon(Icons.copy), title: Text('Copy to another day')),
          ),
          if (canRemoveFromTrip)
            PopupMenuItem<String>(
              value: 'remove_from_trip',
              child: ListTile(
                leading: Icon(Icons.link_off,
                    color: Theme.of(context).colorScheme.primary),
                title: const Text('Remove from trip'),
              ),
            ),
          const PopupMenuDivider(),
          PopupMenuItem<String>(
              value: 'delete',
              enabled: hasWriteAccess,
              child: ListTile(
                  leading: Icon(Icons.delete_outline,
                      color: hasWriteAccess ? Colors.red : Colors.grey),
                  title: Text('Delete',
                      style: TextStyle(
                          color: hasWriteAccess ? Colors.red : Colors.grey)))),
        ];
      },
    );
  }

  void _handleMenuSelection(
      BuildContext context, String value, WidgetRef ref, String? activeTripId) {
    final selectedIds = {location.id};

    if (value == 'delete') {
      _showDeleteConfirmationDialog(context, ref);
    } else if (value == 'skip') {
      ref.read(tripProvider.notifier).skipMultipleLocations(selectedIds);
    } else if (value == 'unskip') {
      ref.read(tripProvider.notifier).unskipMultipleLocations(selectedIds);
    } else if (value == 'move') {
      _showMoveCopyDialog(context, ref, isCopy: false);
    } else if (value == 'move_trip') {
      showMoveToTripSheet(context, ref, [location]);
    } else if (value == 'copy') {
      _showMoveCopyDialog(context, ref, isCopy: true);
    } else if (value == 'remove_from_trip') {
      _showRemoveFromTripDialog(context, ref, activeTripId);
    } else if (value == 'hold') {
      final tripId = widget.tripId;
      final day = widget.day;
      if (tripId == null || day == null) return;
      showStopHoldSheet(
        context,
        ref,
        tripId: tripId,
        day: day,
        locationId: location.id,
        placeName: location.name,
        current: widget.hold,
        routed: widget.line?.routed ?? false,
        screen: widget.screen,
      );
    }
  }

  /// Confirms and detaches this location from its current trip — the
  /// location itself is preserved, only its `trip_id` is cleared, after
  /// which it waits under "No trip" on the map (switch the map's trip),
  /// where its sheet can add it to a trip again. The Undo snackbar action
  /// re-attaches it to the trip it just left.
  void _showRemoveFromTripDialog(
      BuildContext context, WidgetRef ref, String? activeTripId) {
    if (activeTripId == null) return;
    showDialog(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: Theme.of(context).cardColor,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text('Remove from trip'),
          content: Text(
              'Remove "${location.name}" from this trip? The location will '
              'stay saved without a trip: pick "No trip" in the map\'s trip '
              'switcher to find it and add it to a trip again.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text('Cancel',
                  style: TextStyle(
                      color: Theme.of(context).textTheme.bodyMedium?.color)),
            ),
            FilledButton(
              onPressed: () async {
                Navigator.of(dialogContext).pop();
                await ref
                    .read(tripProvider.notifier)
                    .removeLocationsFromTrip([location.id]);
                if (!context.mounted) return;
                AppToast.success(context, 'Removed ${location.name} from trip');
              },
              child: const Text('Remove'),
            ),
          ],
        );
      },
    );
  }

  void _showMoveCopyDialog(BuildContext context, WidgetRef ref,
      {required bool isCopy}) async {
    // A copy creates a new place row: an add like any other, so it counts
    // against the free places.
    if (isCopy &&
        !await SubscriptionLimitService(ref)
            .canAddPlace(context, tripId: location.tripId)) {
      return;
    }
    if (!context.mounted) return;
    final highlightedDates = ref.read(datesWithLocationsProvider);
    final earliestDate = highlightedDates.isNotEmpty
        ? highlightedDates.reduce((a, b) => a.isBefore(b) ? a : b)
        : DateTime.now();

    final labeler = ref.read(activeTripDayLabelerProvider);
    final DateTime? newDate;
    if (labeler.tbd) {
      newDate = await showTripDayPicker(
        context,
        days: ref.read(activeTripDayAxisProvider),
        labeler: labeler,
        selected: widget.day ?? ref.read(selectedDateProvider),
        marked: highlightedDates,
      );
    } else {
      newDate = await DatePickerUtils.showCustomDatePicker(
        context: context,
        initialDate: widget.day ?? ref.read(selectedDateProvider),
        firstDate: earliestDate,
        lastDate: DateTime.now().add(const Duration(days: 365 * 5)),
        highlightedDates: highlightedDates,
        highlightRange: activeTripDateRange(ref),
      );
    }

    if (newDate != null) {
      final activeTrip = ref.read(realtimeActiveTripProvider).valueOrNull;
      if (!context.mounted) return;
      final allowed = await ensureScheduledDateAllowed(
        context,
        activeTrip,
        newDate,
        actionLabel: isCopy ? 'Copy anyway' : 'Move anyway',
      );
      if (!allowed) return;

      // Moving/copying onto a previously-empty day materializes a new trip
      // day → ask about accommodation. Asked BEFORE the write on this
      // surface: a MOVE removes this card from the current date's list and
      // unmounts it, so its context/ref wouldn't survive to prompt after.
      // The notifiers are captured up-front for the same reason — the
      // prompt's "add a different place" branch switches the selected date,
      // which can unmount this card mid-flow, and the user's move/copy must
      // still complete.
      final tripNotifier = ref.read(tripProvider.notifier);
      final dateNotifier = ref.read(selectedDateProvider.notifier);
      // The plan sheet follows the move to its new day; the trip page shows
      // every day and never yanks the map's day. Decided now: the card may
      // be gone by the time the write lands.
      final followsDay = widget.day == null ||
          _sameDay(widget.day!, ref.read(selectedDateProvider));
      final dayKey = DateTime(newDate.year, newDate.month, newDate.day);
      // Shared same-day duplicate rule: the place may repeat across days,
      // never within one day. COPY keeps the source row as an occupant
      // (copying onto its own day duplicates); MOVE excludes it (no-op).
      final occupants = ref
          .read(tripProvider)
          .pinnedLocations
          .where((l) =>
              (isCopy || l.id != location.id) &&
              l.scheduledDate != null &&
              l.isActiveOnDate(dayKey))
          .map(placeKeyOfModel);
      final dup = filterSameDayDuplicates(
        moving: [placeKeyOfModel(location)],
        occupantsOnDay: occupants,
      );
      if (dup.allowedIds.isEmpty) {
        if (context.mounted) {
          AppToast.warning(
              context, '"${location.name}" is already on ${_labeler(dayKey)}');
        }
        return;
      }
      final dayWasEmpty = !ref
          .read(tripProvider)
          .pinnedLocations
          .any((l) => l.isActiveOnDate(dayKey));
      if (dayWasEmpty && activeTrip != null && context.mounted) {
        await maybePromptAccommodationForNewDays(
          context,
          ref,
          trip: activeTrip,
          newDays: [dayKey],
        );
      }

      final selectedIds = {location.id};
      if (isCopy) {
        await tripNotifier.copyMultipleLocationsToDate(selectedIds, newDate);
      } else {
        await tripNotifier.updateMultipleLocationsScheduledDate(
            selectedIds, newDate);
      }
      if (followsDay) dateNotifier.state = newDate;
    }
  }

  void _showDeleteConfirmationDialog(BuildContext context, WidgetRef ref) {
    // A multi-day row (e.g. an accommodation spanning the trip) viewed on
    // one of its days: deleting must NOT wipe the whole span. Offer
    // "remove from this day" (shrinks/splits the range) as the primary
    // action, with delete-everywhere as the explicit destructive choice.
    final DateTime selectedDate = widget.day ?? ref.read(selectedDateProvider);
    final day =
        DateTime(selectedDate.year, selectedDate.month, selectedDate.day);
    // Unscheduled rows have no span; a plain delete is the only option.
    final startRaw = location.scheduledDate;
    final start = startRaw == null
        ? null
        : DateTime(startRaw.year, startRaw.month, startRaw.day);
    final endRaw = location.scheduledEndDate ?? startRaw;
    final end =
        endRaw == null ? null : DateTime(endRaw.year, endRaw.month, endRaw.day);
    final spansHere = start != null &&
        end != null &&
        end.isAfter(start) &&
        !day.isBefore(start) &&
        !day.isAfter(end);

    showDialog(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: Theme.of(context).cardColor,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(spansHere ? 'Remove Location' : 'Delete Location'),
          content: Text(spansHere
              ? '"${location.name}" spans '
                  '${_labeler.range(start, end)}. '
                  'Remove it from this day only, or delete it from every day?'
              : 'Are you sure you want to delete "${location.name}"? This action cannot be undone.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text('Cancel',
                  style: TextStyle(
                      color: Theme.of(context).textTheme.bodyMedium?.color)),
            ),
            if (spansHere) ...[
              TextButton(
                onPressed: () {
                  Navigator.of(dialogContext).pop();
                  ref.read(tripProvider.notifier).removeLocation(location.id);
                  AppToast.error(context, 'Deleted ${location.name}');
                },
                child: Text('Delete everywhere',
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
              FilledButton(
                onPressed: () {
                  Navigator.of(dialogContext).pop();
                  ref
                      .read(tripProvider.notifier)
                      .removeLocationFromDay(location.id, day);
                  AppToast.success(context,
                      '${location.name} removed from ${_labeler(day)}');
                },
                child: const Text('Remove from this day'),
              ),
            ] else
              ElevatedButton(
                onPressed: () {
                  Navigator.of(dialogContext).pop();
                  ref.read(tripProvider.notifier).removeLocation(location.id);
                  AppToast.error(context, 'Deleted ${location.name}');
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error,
                  foregroundColor: Theme.of(context).colorScheme.onError,
                ),
                child: const Text('Delete'),
              ),
          ],
        );
      },
    );
  }

  String _formatDuration(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes % 60;
    if (hours > 0) return '${hours}h ${minutes}m';
    return '${minutes}m';
  }
}

/// The mark of a stop held in place (flow plan, step 4): a pin in the
/// day's colour and "FIRST STOP", "LAST STOP" or "AT 7:30 PM".
class HoldMark extends StatelessWidget {
  const HoldMark({super.key, required this.hold, required this.color});

  final StopHold hold;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Row(
      key: const Key('hold-mark'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.push_pin_rounded, size: 13, color: color),
        const SizedBox(width: 4),
        Text(
          hold.label((m) => formatMinuteOfDay(context, m)).toUpperCase(),
          style: LinesType.eyebrow(p.ink, size: 12),
        ),
      ],
    );
  }
}

/// A small status chip under a stop's name (boards App-09 / App-11:
/// "Closes 16:00", "Might be closed").
class _LeanChip extends StatelessWidget {
  const _LeanChip({
    super.key,
    required this.icon,
    required this.label,
    required this.fill,
    required this.ink,
  });

  final IconData icon;
  final String label;
  final Color fill;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(3),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: ink),
          const SizedBox(width: 4),
          Text(label, style: LinesType.button(ink, size: 12)),
        ],
      ),
    );
  }
}
