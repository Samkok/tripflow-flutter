import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../core/lines.dart';
import '../models/saved_location.dart';
import '../models/trip.dart';
import '../providers/day_plan_provider.dart';
import '../providers/location_provider.dart';
import '../providers/trip_collaborator_provider.dart';
import '../providers/user_trip_provider.dart';
import '../utils/countries.dart';
import '../utils/same_day_place_guard.dart';
import '../utils/trip_date_validator.dart';
import '../utils/trip_dates.dart';
import '../widgets/app_toast.dart';
import '../widgets/country_flag_icon.dart';
import '../widgets/country_picker_sheet.dart';
import '../widgets/lines_action_sheet.dart';
import '../widgets/lines_calendar.dart';
import '../widgets/lines_kit.dart';
import 'subscription_limit_service.dart';
import 'trip_dates_service.dart';

/// A trip's own actions, shared by the trip page and the Trips tab. Since
/// flow A (Sam, 2026-12-16) there is no trip menu: the dates line on the
/// trip page opens "The trip" (name, dates, times, the two switches), the
/// end of the trip page holds Duplicate / Delete / Leave, and a long press
/// on the Trips tab picks several trips to delete or leave.

// ---------------------------------------------------------------------------
// Dates
// ---------------------------------------------------------------------------

/// A shift decided entirely BEFORE any write: per-row updates, rows to
/// delete (same place squashed onto one day by a shortening clamp), and
/// counts for the single toast. Rows whose stored dates would not change
/// are skipped outright.
typedef TripShiftPlan = ({
  Map<String, Map<String, dynamic>> updates,
  List<String> deletions,
  int moved,
  int merged,
});

/// Plans moving [tripLocations] (scheduled rows) from a trip that started
/// on [oldStart] to one running [newStart]..[newEnd], day by day in the
/// same order. A shorter range clamps the ends.
TripShiftPlan planTripShift(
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

/// Runs a [planTripShift] result: the updates together, deletions LAST so
/// a failure half way can't have destroyed rows before the moves landed.
Future<void> executeTripShift(WidgetRef ref, TripShiftPlan plan) async {
  final repo = ref.read(locationRepositoryProvider);
  await Future.wait(
      plan.updates.entries.map((e) => repo.updateLocation(e.key, e.value)));
  await Future.wait(plan.deletions.map(repo.deleteLocation));
}

/// "Move the plan too?" after new dates: 'move' (the places follow the
/// trip, day by day), 'keep' (they stay on their dates) or null (cancel).
Future<String?> _askMovePlan(
  BuildContext context, {
  required int count,
  required DateTime newStart,
}) {
  final fmt = DateFormat('EEE d MMM');
  final them = count == 1 ? 'it' : 'them';
  return showLinesSheet<String>(
    context,
    eyebrow: 'New dates',
    title: 'Move the plan too?',
    titleSize: 30,
    builder: (ctx) {
      final p = LinesPalette.of(ctx);
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '$count planned place${count == 1 ? ' follows' : 's follow'} '
            'the old dates. Move $them with the trip, day by day in the same '
            'order from ${fmt.format(newStart)}, or keep $them where '
            '${count == 1 ? 'it is' : 'they are'}?',
            style: LinesType.body(p.ink, size: 15).copyWith(height: 21 / 15),
          ),
          const SizedBox(height: 20),
          LinesButton(
            key: const Key('dates-move-plan'),
            label: 'Move the plan',
            onPressed: () => Navigator.of(ctx).pop('move'),
          ),
          const SizedBox(height: 10),
          LinesButton(
            key: const Key('dates-keep-plan'),
            label: 'Keep them on their dates',
            outlined: true,
            onPressed: () => Navigator.of(ctx).pop('keep'),
          ),
        ],
      );
    },
  );
}

/// New dates for a dated trip: the range picker, then what happens to the
/// planned places. Returns the trip as saved, or null when nothing changed.
Future<Trip?> changeTripDates(
    BuildContext context, WidgetRef ref, Trip trip) async {
  if (trip.isUndated) return setTripStartDate(context, ref, trip);
  final today = dayKey(DateTime.now());
  final oldStart = trip.startDate;
  final oldEnd = trip.endDate ?? oldStart;
  final picked = await showLinesDateRangePicker(
    context,
    initial: oldStart != null && oldEnd != null
        ? DateTimeRange(start: oldStart, end: oldEnd)
        : null,
    firstDate: DateTime(today.year - 1),
    lastDate: DateTime(today.year + 5),
    eyebrow: 'Trip dates',
  );
  if (picked == null || !context.mounted) return null;
  final newStart = dayKey(picked.start);
  final newEnd = dayKey(picked.end);
  if (oldStart != null &&
      oldEnd != null &&
      newStart == dayKey(oldStart) &&
      newEnd == dayKey(oldEnd)) {
    return null;
  }

  // Never plan against a list that hasn't loaded: an empty fallback would
  // move the dates while shifting zero places.
  final all = ref.read(savedLocationsProvider).valueOrNull;
  if (all == null) {
    AppToast.info(context, 'Still loading your places — try again.');
    return null;
  }
  final scheduled = [
    for (final l in all)
      if (l.tripId == trip.id && l.scheduledDate != null) l,
  ];

  TripShiftPlan? shift;
  DateTime? shiftFrom;
  if (scheduled.isNotEmpty) {
    final mode = await _askMovePlan(context,
        count: scheduled.length, newStart: newStart);
    if (mode == null || !context.mounted) return null;
    if (mode == 'move') {
      // A trip that had no dates still anchors the shift, on the earliest
      // day among its places.
      final anchor = oldStart ??
          scheduled
              .map((l) => l.scheduledDate!)
              .reduce((a, b) => a.isBefore(b) ? a : b);
      shiftFrom = anchor;
      shift = planTripShift(scheduled,
          oldStart: anchor, newStart: newStart, newEnd: newEnd);
      // A shorter range can squash copies of a place onto one day; those
      // rows get DELETED, never without consent.
      if (shift.merged > 0) {
        final n = shift.merged;
        final go = await showLinesConfirm(
          context,
          eyebrow: 'New dates',
          title: 'Some places merge',
          message: 'The shorter dates squeeze the plan: $n place'
              '${n == 1 ? ' lands' : 's land'} on a day that already has '
              'the same place, and the extra cop${n == 1 ? 'y' : 'ies'} '
              'will be deleted.',
          confirmLabel: 'Continue',
          destructive: true,
        );
        if (!go || !context.mounted) return null;
      }
    } else {
      final ok = await ensureLocationsFitNewTripRange(
        context,
        tripName: trip.name,
        newStart: newStart,
        newEnd: newEnd,
        existingScheduledDates: scheduled.map((l) => l.scheduledDate!),
      );
      if (!ok || !context.mounted) return null;
    }
  }

  try {
    // Inside the try: a failure half way must show as an error, not escape
    // with the plan half moved.
    if (shift != null) await executeTripShift(ref, shift);
    final updated = await ref
        .read(tripRepositoryProvider)
        .updateTrip(trip.id, startDate: newStart, endDate: newEnd);
    // The places moved with the dates: so do each day's saved order and
    // the map's day.
    final from = shiftFrom;
    if (shift != null && from != null) {
      await ref
          .read(dayPlanRepositoryProvider)
          .moveDays(trip.id, daySpanDays(dayKey(from), newStart));
      TripDatesService.followOnMap(
          ref, trip.id, from, oldEnd ?? from, newStart);
    }
    ref.invalidate(userTripsProvider);
    if (context.mounted) {
      final parts = [
        if ((shift?.moved ?? 0) > 0)
          '${shift!.moved} place${shift.moved == 1 ? '' : 's'} moved',
        if ((shift?.merged ?? 0) > 0) '${shift!.merged} merged',
      ];
      AppToast.success(
          context,
          'Dates saved · ${linesRangeLabel(newStart, newEnd)}'
          '${parts.isEmpty ? '' : ' · ${parts.join(' · ')}'}');
    }
    return updated;
  } catch (e) {
    debugPrint('changeTripDates: $e');
    if (context.mounted) {
      AppToast.error(context,
          'Could not save the dates. Check your connection and try again.');
    }
    return null;
  }
}

/// "Set dates" on a trip planned without them: Day 1 lands on the picked
/// day and every place keeps its day number.
Future<Trip?> setTripStartDate(
    BuildContext context, WidgetRef ref, Trip trip) async {
  final today = dayKey(DateTime.now());
  final picked = await showLinesDatePicker(
    context,
    initialDate: today,
    firstDate: today,
    lastDate: DateTime(today.year + 5),
    eyebrow: 'Set dates',
    title: 'Day 1 is which day?',
    confirmLabel: 'Start on',
  );
  if (picked == null || !context.mounted) return null;
  try {
    final updated = await TripDatesService.setStartDate(ref, trip, picked);
    if (context.mounted) {
      AppToast.success(
          context,
          'Dates set · '
          '${linesRangeLabel(updated.startDate!, updated.endDate!)}');
    }
    return updated;
  } catch (e) {
    debugPrint('setTripStartDate: $e');
    if (context.mounted) {
      AppToast.error(context, 'Couldn\'t set the dates — try again.');
    }
    return null;
  }
}

/// "Switch to no dates": the dates come off; the days stay as Day 1 … N
/// with every place where it is.
Future<Trip?> switchTripToNoDates(
    BuildContext context, WidgetRef ref, Trip trip) async {
  final start = trip.startDate;
  final end = trip.endDate ?? start;
  final days = start == null || end == null
      ? null
      : daySpanDays(dayKey(start), dayKey(end)) + 1;
  final go = await showLinesConfirm(
    context,
    eyebrow: 'Dates',
    title: 'Switch to no dates?',
    message: 'The dates come off "${trip.name}". '
        '${days == null ? 'Its days' : 'Its $days ${days == 1 ? 'day stays' : 'days stay'}'} '
        'as Day 1${days == null || days == 1 ? '' : ' – Day $days'} with '
        'every place where it is, and you can set new dates any time.',
    confirmLabel: 'Switch to no dates',
  );
  if (!go || !context.mounted) return null;
  try {
    final updated = await TripDatesService.clearDates(ref, trip);
    if (context.mounted) {
      AppToast.success(context, '"${trip.name}" has no dates now');
    }
    return updated;
  } catch (e) {
    debugPrint('switchTripToNoDates: $e');
    if (context.mounted) {
      AppToast.error(context, 'Couldn\'t remove the dates — try again.');
    }
    return null;
  }
}

// ---------------------------------------------------------------------------
// Name, note and country
// ---------------------------------------------------------------------------

/// "Name and country": the trip's name, its note and its country, in one
/// small sheet. Returns the trip as saved, or null.
Future<Trip?> editTripName(
    BuildContext context, WidgetRef ref, Trip trip) async {
  final result = await showLinesSheet<_NameResult>(
    context,
    eyebrow: 'The trip',
    title: 'Name and country',
    titleSize: 30,
    builder: (_) => _TripNameBody(trip: trip),
  );
  if (result == null || !context.mounted) return null;
  final name = result.name.trim();
  if (name.isEmpty) {
    AppToast.warning(context, 'A trip needs a name');
    return null;
  }
  final note = result.note.trim();
  final nameSame = name == trip.name;
  final noteSame = note == (trip.description ?? '');
  final countrySame = !result.clearCountry &&
      (result.countryCode?.toUpperCase() ?? trip.countryCode) ==
          trip.countryCode;
  if (nameSame && noteSame && countrySame) return null;
  try {
    final updated = await ref.read(tripRepositoryProvider).updateTrip(
          trip.id,
          name: nameSame ? null : name,
          description: noteSame ? null : note,
          countryCode: result.clearCountry ? null : result.countryCode,
          clearCountryCode: result.clearCountry,
        );
    ref.invalidate(userTripsProvider);
    if (context.mounted) AppToast.success(context, 'Saved');
    return updated;
  } catch (e) {
    debugPrint('editTripName: $e');
    if (context.mounted) {
      AppToast.error(
          context, 'Could not save. Check your connection and try again.');
    }
    return null;
  }
}

class _NameResult {
  const _NameResult(
      {required this.name,
      required this.note,
      required this.countryCode,
      required this.clearCountry});
  final String name;
  final String note;
  final String? countryCode;
  final bool clearCountry;
}

class _TripNameBody extends StatefulWidget {
  const _TripNameBody({required this.trip});
  final Trip trip;

  @override
  State<_TripNameBody> createState() => _TripNameBodyState();
}

class _TripNameBodyState extends State<_TripNameBody> {
  late final _name = TextEditingController(text: widget.trip.name);
  late final _note = TextEditingController(text: widget.trip.description ?? '');
  late String? _country = widget.trip.countryCode;
  bool _cleared = false;

  @override
  void dispose() {
    _name.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickCountry() async {
    final picked =
        await showCountryPickerSheet(context, selectedCode: _country);
    if (picked == null || !mounted) return;
    setState(() {
      if (picked.code == kClearCountry.code) {
        _country = null;
        _cleared = true;
      } else {
        _country = picked.code;
        _cleared = false;
      }
    });
  }

  void _save() => Navigator.of(context).pop(_NameResult(
        name: _name.text,
        note: _note.text,
        countryCode: _country,
        clearCountry: _cleared,
      ));

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final country = findCountryByCode(_country);
    InputDecoration field(String hint) => InputDecoration(
          hintText: hint,
          counterText: '',
          isDense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(4),
            borderSide: BorderSide(color: p.ink, width: 2),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(4),
            borderSide: BorderSide(color: p.ink, width: 2),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(4),
            borderSide: BorderSide(color: p.actionLine, width: 2),
          ),
        );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const LinesSectionLabel('Name'),
          const SizedBox(height: 6),
          TextField(
            key: const Key('trip-name-field'),
            controller: _name,
            maxLength: 30,
            cursorOpacityAnimates: false,
            textCapitalization: TextCapitalization.words,
            style: LinesType.body(p.ink, size: 17),
            decoration: field('Trip name'),
          ),
          const SizedBox(height: 14),
          const LinesSectionLabel('Note', trailing: 'Optional'),
          const SizedBox(height: 6),
          TextField(
            key: const Key('trip-note-field'),
            controller: _note,
            minLines: 1,
            maxLines: 3,
            cursorOpacityAnimates: false,
            style: LinesType.body(p.ink, size: 15),
            decoration: field('A line about the trip'),
          ),
          const SizedBox(height: 14),
          const LinesSectionLabel('Country',
              trailing: 'Search looks here first'),
          const SizedBox(height: 6),
          Material(
            color: p.surface,
            shape: RoundedRectangleBorder(
              side: BorderSide(color: p.ink, width: 2),
              borderRadius: BorderRadius.circular(4),
            ),
            child: InkWell(
              key: const Key('trip-country-field'),
              onTap: _pickCountry,
              borderRadius: BorderRadius.circular(4),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                child: Row(
                  children: [
                    if (country != null) ...[
                      CountryFlagIcon(country.code, height: 18),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: Text(
                        country?.name ?? 'Choose a country',
                        overflow: TextOverflow.ellipsis,
                        style: LinesType.body(country == null ? p.quiet : p.ink,
                            size: 16),
                      ),
                    ),
                    if (country != null)
                      IconButton(
                        key: const Key('trip-country-clear'),
                        tooltip: 'No country',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => setState(() {
                          _country = null;
                          _cleared = true;
                        }),
                        icon: Icon(Icons.close_rounded, color: p.ink, size: 20),
                      )
                    else
                      Icon(Icons.chevron_right_rounded, color: p.ink),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),
          LinesButton(
            key: const Key('trip-name-save'),
            label: 'Save',
            onPressed: _save,
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Duplicate, delete, leave
// ---------------------------------------------------------------------------

/// "Duplicate": a new trip in the same country with the same places (its
/// days keep the original's layout), starting on a picked day or without
/// dates. Copying the places counts against the free places like any add.
/// Returns the copy (the caller opens it), or null.
Future<Trip?> duplicateTrip(
    BuildContext context, WidgetRef ref, Trip trip) async {
  final all = ref.read(savedLocationsProvider).valueOrNull;
  if (all == null) {
    AppToast.info(context, 'Still loading your places — try again.');
    return null;
  }
  final tripLocs = [
    for (final l in all)
      if (l.tripId == trip.id) l
  ];
  final choice = await showLinesActions<String>(
    context,
    eyebrow: 'Duplicate',
    title: trip.name,
    actions: const [
      LinesAction('date',
          icon: Icons.event_available_rounded,
          label: 'Pick a start day',
          subtitle: 'Every day keeps its plan, from the day you pick'),
      LinesAction('tbd',
          icon: Icons.event_note_rounded,
          label: 'No dates yet',
          subtitle: 'Plan by day number, set the dates later'),
    ],
  );
  if (choice == null || !context.mounted) return null;
  DateTime? startDate;
  if (choice == 'date') {
    final today = dayKey(DateTime.now());
    startDate = await showLinesDatePicker(
      context,
      initialDate: today,
      firstDate: today,
      lastDate: DateTime(today.year + 5),
      eyebrow: 'Duplicate',
      title: 'Day 1 is which day?',
      confirmLabel: 'Start on',
    );
    if (startDate == null || !context.mounted) return null;
  }

  final allowed = await SubscriptionLimitService(ref)
      .canAddPlaces(context, tripLocs.length);
  if (!context.mounted) return null;
  // Declined at the paywall: nothing is copied.
  if (allowed < tripLocs.length) return null;
  final names = ref.read(userTripsProvider).valueOrNull?.map((t) => t.name) ??
      const <String>[];
  final newName = TripDatesService.copyName(trip.name, names);
  try {
    final copy = await TripDatesService.duplicateTrip(ref, trip, tripLocs,
        newName: newName, startDate: startDate);
    if (context.mounted) {
      AppToast.success(
          context,
          copy.isUndated
              ? 'Duplicated as "$newName", no dates yet'
              : 'Duplicated as "$newName" · '
                  '${linesRangeLabel(copy.startDate!, copy.endDate!)}');
    }
    return copy;
  } catch (e) {
    debugPrint('duplicateTrip: $e');
    if (context.mounted) {
      AppToast.error(context, 'Couldn\'t duplicate the trip — try again.');
    }
    return null;
  }
}

/// Deletes [trips] (the user's own), with or without their places.
Future<void> _deleteTrips(WidgetRef ref, List<Trip> trips,
    {required bool withPlaces}) async {
  final places = ref.read(locationRepositoryProvider);
  final repo = ref.read(tripRepositoryProvider);
  for (final trip in trips) {
    // Places first while they can still be found by trip: once the trip
    // row is gone, ON DELETE SET NULL loses the link.
    if (withPlaces) await places.deleteLocationsByTripId(trip.id);
    await repo.deleteTrip(trip.id);
    if (!withPlaces) await places.detachLocationsFromTrip(trip.id);
  }
  ref.invalidate(userTripsProvider);
}

/// Leaves [trips] (shared with the user). Returns how many it left.
Future<int> _leaveTrips(WidgetRef ref, List<Trip> trips) async {
  final repo = ref.read(tripCollaboratorRepositoryProvider);
  var left = 0;
  for (final trip in trips) {
    if (await repo.leaveTrip(trip.id)) left++;
  }
  ref.invalidate(sharedTripsProvider);
  return left;
}

int _placesIn(WidgetRef ref, Iterable<Trip> trips) {
  final ids = {for (final t in trips) t.id};
  final all =
      ref.read(savedLocationsProvider).valueOrNull ?? const <SavedLocation>[];
  return all.where((l) => ids.contains(l.tripId)).length;
}

/// Deletes the user's own [own] trips and leaves the [shared] ones, after
/// one Lines sheet: "DELETE 2 TRIPS?", "LEAVE 1 TRIP?" or "DELETE 1 ·
/// LEAVE 1?". With places in the trips to delete, it asks whether they go
/// too. True when something was done.
Future<bool> deleteOrLeaveTrips(
  BuildContext context,
  WidgetRef ref, {
  List<Trip> own = const [],
  List<Trip> shared = const [],
}) async {
  if (own.isEmpty && shared.isEmpty) return false;
  final places = _placesIn(ref, own);
  String trips(int n) => '$n trip${n == 1 ? '' : 's'}';
  final title = own.isNotEmpty && shared.isNotEmpty
      ? 'Delete ${own.length} · leave ${shared.length}?'
      : own.isNotEmpty
          ? (own.length == 1
              ? 'Delete ${own.single.name}?'
              : 'Delete ${trips(own.length)}?')
          : (shared.length == 1
              ? 'Leave ${shared.single.name}?'
              : 'Leave ${trips(shared.length)}?');
  final lines = <String>[
    if (own.isNotEmpty)
      places > 0
          ? '${own.length == 1 ? 'This trip has' : 'These trips have'} '
              '$places place${places == 1 ? '' : 's'}. Delete '
              '${places == 1 ? 'it' : 'them'} too, or keep '
              '${places == 1 ? 'it' : 'them'} as saved places?'
          : 'Deleting can\'t be undone.',
    if (shared.isNotEmpty)
      'You won\'t see ${shared.length == 1 ? 'a trip you leave' : 'the trips you leave'} '
          'unless the owner adds you again.',
  ];
  final choice = await showLinesSheet<String>(
    context,
    eyebrow: own.isEmpty ? 'Leave' : 'Delete',
    title: title,
    titleSize: 30,
    builder: (ctx) {
      final p = LinesPalette.of(ctx);
      final verb = own.isNotEmpty && shared.isNotEmpty
          ? ' and leave ${trips(shared.length)}'
          : '';
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(lines.join('\n\n'),
              style: LinesType.body(p.ink, size: 15).copyWith(height: 21 / 15)),
          const SizedBox(height: 20),
          if (own.isNotEmpty && places > 0) ...[
            LinesButton(
              key: const Key('trips-delete-with-places'),
              label: 'Delete with the places$verb',
              destructive: true,
              onPressed: () => Navigator.of(ctx).pop('with'),
            ),
            const SizedBox(height: 10),
            LinesButton(
              key: const Key('trips-delete-keep-places'),
              label: 'Delete, keep the places$verb',
              outlined: true,
              onPressed: () => Navigator.of(ctx).pop('keep'),
            ),
          ] else
            LinesButton(
              key: const Key('trips-delete-confirm'),
              label: own.isEmpty
                  ? (shared.length == 1 ? 'Leave trip' : 'Leave trips')
                  : 'Delete${own.length == 1 ? ' trip' : ' ${trips(own.length)}'}$verb',
              destructive: true,
              onPressed: () => Navigator.of(ctx).pop('keep'),
            ),
          const SizedBox(height: 10),
          LinesButton(
            key: const Key('trips-delete-cancel'),
            label: 'Cancel',
            outlined: true,
            onPressed: () => Navigator.of(ctx).pop(),
          ),
        ],
      );
    },
  );
  if (choice == null) return false;
  try {
    if (own.isNotEmpty) {
      await _deleteTrips(ref, own, withPlaces: choice == 'with');
    }
    final left = shared.isEmpty ? 0 : await _leaveTrips(ref, shared);
    if (context.mounted) {
      final parts = [
        if (own.isNotEmpty)
          '${own.length == 1 ? '"${own.single.name}"' : trips(own.length)} deleted'
              '${places > 0 ? (choice == 'with' ? ' with ${places == 1 ? 'its place' : 'the places'}' : ', places kept') : ''}',
        if (shared.isNotEmpty)
          left == shared.length
              ? 'left ${shared.length == 1 ? '"${shared.single.name}"' : trips(left)}'
              : 'left $left of ${shared.length}',
      ];
      final message = parts.join(' · ');
      AppToast.success(
          context, message[0].toUpperCase() + message.substring(1));
    }
    return true;
  } catch (e) {
    debugPrint('deleteOrLeaveTrips: $e');
    if (context.mounted) {
      AppToast.error(
          context, 'Could not finish. Check your connection and try again.');
    }
    return false;
  }
}
