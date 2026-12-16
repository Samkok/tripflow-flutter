import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/haptics.dart';
import '../core/lines.dart';
import '../models/saved_location.dart';
import '../models/trip.dart';
import '../providers/location_provider.dart';
import '../providers/user_trip_provider.dart';
import '../utils/same_day_place_guard.dart';
import '../utils/trip_dates.dart';
import '../widgets/app_toast.dart';
import '../widgets/lines_calendar.dart';
import 'trip_rollover_service.dart';

/// Moving the places a day missed, in one tap (flow A, boards A3, A6, A7):
/// "2 NOT VISITED · MOVE TO TODAY" on a past day's row, "FROM YESTERDAY ·
/// 2 NOT VISITED" on today's list on the Map tab, "MOVE TO TOMORROW" in
/// the evening of the day itself.
///
/// Unlike the morning carry-forward (rollover_planner.dart) nothing is
/// deleted: a missed place already planned on the day it would move to
/// stays where it is, so Undo only puts the dates back.

bool _open(SavedLocation l) =>
    !l.isDone && !l.isSkipped && !l.isAccommodation && !l.isMultiDay;

/// The rows of [tripId] planned on [from] that [to] can take: open stops
/// (not done, not skipped, not a stay), minus any whose place is already
/// planned on [to], and minus a second copy of one place.
List<SavedLocation> missedToMove(
  Iterable<SavedLocation> rows, {
  required String tripId,
  required DateTime from,
  required DateTime to,
}) {
  final fromDay = dayKey(from);
  final toDay = dayKey(to);
  final mine = [
    for (final l in rows)
      if (l.tripId == tripId && l.scheduledDate != null) l
  ];
  final taken = <PlaceKey>[
    for (final l in mine)
      if (l.isActiveOnDate(toDay)) placeKeyOfSaved(l)
  ];
  final out = <SavedLocation>[];
  for (final l in mine) {
    if (dayKey(l.scheduledDate!) != fromDay || !_open(l)) continue;
    final key = placeKeyOfSaved(l);
    if (taken.any((k) => isLikelySamePlace(k, key))) continue;
    taken.add(key);
    out.add(l);
  }
  return out;
}

/// The trip runs today (dated, today within its days).
bool tripRunsToday(Trip trip, DateTime now) =>
    TripRolloverService.isOngoing(trip, dayKey(now));

/// From this hour the day itself offers "Move to tomorrow".
const missedEveningHour = 18;

/// "to today", "to tomorrow", "to Thu 18 Apr".
String missedTargetLabel(DateTime to, DateTime now) {
  final t = dayKey(now);
  final d = dayKey(to);
  if (d == t) return 'to today';
  if (d == DateTime(t.year, t.month, t.day + 1)) return 'to tomorrow';
  return 'to ${DateFormat('EEE d MMM').format(d)}';
}

// ---------------------------------------------------------------------------
// What was answered: the Map band per trip per day, the offer per trip.
// ---------------------------------------------------------------------------

const _kBandClosed = 'missed_band_closed_v1';
const _kOfferDeclined = 'auto_roll_offer_declined_v1';

/// Keys answered on this phone: "trip|2026-04-15" for a closed Map band,
/// "offer|trip" for a declined "each morning" offer.
class _AnsweredNotifier extends StateNotifier<Set<String>> {
  _AnsweredNotifier() : super(const {}) {
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    state = {
      ...state,
      ...?prefs.getStringList(_kBandClosed),
      for (final id in prefs.getStringList(_kOfferDeclined) ?? const [])
        'offer|$id',
    };
  }

  Future<void> closeBand(String tripId, DateTime day) async {
    final key = '$tripId|${DateFormat('yyyy-MM-dd').format(day)}';
    state = {...state, key};
    final prefs = await SharedPreferences.getInstance();
    // Only the last few matter: one per trip per morning.
    final list = [...?prefs.getStringList(_kBandClosed), key];
    await prefs.setStringList(
        _kBandClosed, list.length > 60 ? list.sublist(list.length - 60) : list);
  }

  Future<void> declineOffer(String tripId) async {
    state = {...state, 'offer|$tripId'};
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kOfferDeclined,
        {...?prefs.getStringList(_kOfferDeclined), tripId}.toList());
  }
}

final _answeredProvider = StateNotifierProvider<_AnsweredNotifier, Set<String>>(
    (ref) => _AnsweredNotifier());

/// The trip whose missed places were just moved: "Do this each morning by
/// itself?" is asked right then (board A7), in the band's place.
final missedJustMovedProvider = StateProvider<String?>((ref) => null);

// ---------------------------------------------------------------------------
// The move
// ---------------------------------------------------------------------------

/// Moves [rows] to [to] at once, then "MOVED 2 TO TODAY · UNDO". The
/// day they join shows "not in order" until it is optimized again.
Future<bool> moveMissedPlaces(
  BuildContext context,
  WidgetRef ref, {
  required Trip trip,
  required List<SavedLocation> rows,
  required DateTime to,
}) async {
  if (rows.isEmpty) return false;
  final repo = ref.read(locationRepositoryProvider);
  final target = dayKey(to);
  final before = {for (final l in rows) l.id: l.scheduledDate!};
  try {
    await repo.updateLocationsBatch({
      for (final l in rows) l.id: {'scheduled_date': target},
    });
  } catch (e) {
    debugPrint('moveMissedPlaces: $e');
    if (context.mounted) {
      AppToast.error(context, 'Couldn\'t move them. Try again.');
    }
    return false;
  }
  AppHaptics.success();
  ref.read(missedJustMovedProvider.notifier).state = trip.id;
  if (context.mounted) {
    final n = rows.length;
    AppToast.success(
      context,
      'Moved $n ${missedTargetLabel(target, DateTime.now())}',
      duration: const Duration(seconds: 6),
      actionLabel: 'Undo',
      onAction: () async {
        try {
          await repo.updateLocationsBatch({
            for (final e in before.entries) e.key: {'scheduled_date': e.value},
          });
          ref.read(missedJustMovedProvider.notifier).state = null;
        } catch (e) {
          debugPrint('moveMissedPlaces undo: $e');
        }
      },
    );
  }
  return true;
}

/// "Pick a day": any day of the trip from today on.
Future<DateTime?> pickMissedTarget(BuildContext context, Trip trip) {
  final today = dayKey(DateTime.now());
  final end = dayKey(trip.endDate ?? trip.startDate ?? today);
  return showLinesDatePicker(
    context,
    initialDate: today,
    firstDate: today,
    lastDate: end.isBefore(today) ? today : end,
    eyebrow: 'Not visited',
    title: 'Move them to which day?',
    confirmLabel: 'Move',
  );
}

/// The trip's "missed places move to the next day" switch, saved; turning
/// it on carries anything left over to today straight away.
Future<bool> setTripAutoRoll(
    BuildContext context, WidgetRef ref, Trip trip, bool on) async {
  try {
    final updated = await ref
        .read(tripRepositoryProvider)
        .updateTrip(trip.id, autoRollUnvisited: on);
    ref.invalidate(userTripsProvider);
    if (on) {
      final notice = await TripRolloverService.rollNow(ref, updated);
      if (context.mounted) {
        AppToast.success(
            context,
            notice?.message ??
                'On: each morning, missed places move to that day.');
      }
    }
    return true;
  } catch (e) {
    debugPrint('setTripAutoRoll: $e');
    if (context.mounted) {
      AppToast.error(context, 'Couldn\'t save that. Try again.');
    }
    return false;
  }
}

// ---------------------------------------------------------------------------
// Widgets
// ---------------------------------------------------------------------------

/// Under a day's line on the trip page: "2 NOT VISITED · MOVE TO TODAY"
/// (a day that has passed) or "2 LEFT · MOVE TO TOMORROW" (today, in the
/// evening). Dashed in the day's colour, like the stops it moves.
class MissedDayBox extends StatelessWidget {
  const MissedDayBox({
    super.key,
    required this.count,
    required this.color,
    required this.toTomorrow,
    required this.onMove,
  });

  final int count;
  final Color color;
  final bool toTomorrow;
  final VoidCallback onMove;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final what = toTomorrow ? '$count left' : '$count not visited';
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border.all(color: color, width: 2),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        children: [
          Icon(Icons.flag_outlined, size: 18, color: p.ink),
          const SizedBox(width: 8),
          Expanded(
            child: Text(what.toUpperCase(),
                style: LinesType.heading(p.ink, size: 16)),
          ),
          TextButton(
            key: const ValueKey('missed-day-move'),
            onPressed: onMove,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 40),
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: Text(
              toTomorrow ? 'MOVE TO TOMORROW' : 'MOVE TO TODAY',
              style: LinesType.button(p.actionText, size: 15).copyWith(
                decoration: TextDecoration.underline,
                decorationColor: p.actionText,
                decorationThickness: 2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The trip page's day box, worked out: what [day] can move and where.
/// Null when it has nothing to offer.
({List<SavedLocation> rows, DateTime to, bool toTomorrow})? missedForDay(
  Trip trip,
  Iterable<SavedLocation> rows,
  DateTime day, {
  required DateTime now,
}) {
  if (!tripRunsToday(trip, now)) return null;
  final today = dayKey(now);
  final d = dayKey(day);
  if (d.isBefore(today)) {
    final move = missedToMove(rows, tripId: trip.id, from: d, to: today);
    return move.isEmpty ? null : (rows: move, to: today, toTomorrow: false);
  }
  if (d == today && now.hour >= missedEveningHour) {
    final tomorrow = DateTime(today.year, today.month, today.day + 1);
    final end = dayKey(trip.endDate ?? trip.startDate!);
    // The last day points to the end-of-trip review instead.
    if (tomorrow.isAfter(end)) return null;
    final move = missedToMove(rows, tripId: trip.id, from: d, to: tomorrow);
    return move.isEmpty ? null : (rows: move, to: tomorrow, toTomorrow: true);
  }
  return null;
}

/// On top of today's list on the Map tab (board A6): yesterday's places
/// nobody got to, with Add to today / Pick a day / close. After a move the
/// same slot asks "Do this each morning by itself?" (A7).
class MissedPlacesSlot extends ConsumerWidget {
  const MissedPlacesSlot({
    super.key,
    required this.trip,
    required this.canEdit,
    required this.isOwner,
    this.now,
  });

  final Trip trip;
  final bool canEdit;
  final bool isOwner;
  final DateTime? now;

  /// Yesterday's places the band would offer, or empty (also once closed).
  static List<SavedLocation> pending(
      WidgetRef ref, Trip trip, DateTime now, Set<String> answered) {
    if (!tripRunsToday(trip, now)) return const [];
    final today = dayKey(now);
    final yesterday = DateTime(today.year, today.month, today.day - 1);
    final start = trip.startDate;
    if (start == null || yesterday.isBefore(dayKey(start))) return const [];
    if (answered
        .contains('${trip.id}|${DateFormat('yyyy-MM-dd').format(today)}')) {
      return const [];
    }
    final rows = ref.watch(savedLocationsProvider).valueOrNull ??
        const <SavedLocation>[];
    return missedToMove(rows, tripId: trip.id, from: yesterday, to: today);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!canEdit) return const SizedBox.shrink();
    final at = now ?? DateTime.now();
    final answered = ref.watch(_answeredProvider);
    if (ref.watch(missedJustMovedProvider) == trip.id) {
      if (isOwner &&
          !trip.autoRollUnvisited &&
          !answered.contains('offer|${trip.id}')) {
        return AutoRollOffer(trip: trip);
      }
      return const SizedBox.shrink();
    }
    final rows = pending(ref, trip, at, answered);
    if (rows.isEmpty) return const SizedBox.shrink();

    final p = LinesPalette.of(context);
    final today = dayKey(at);
    final start = dayKey(trip.startDate!);
    final yesterdayNumber = daySpanDays(start, today);
    final color = p.day(yesterdayNumber - 1);
    final names = rows.map((l) => l.name).join(' · ');
    return Container(
      key: const ValueKey('missed-band'),
      margin: const EdgeInsets.fromLTRB(4, 4, 4, 12),
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border.all(color: color, width: 2),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(3),
                ),
                child: Text('$yesterdayNumber',
                    style: LinesType.heading(p.onDay(color), size: 15)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'FROM YESTERDAY · ${rows.length} NOT VISITED',
                      style: LinesType.heading(p.ink, size: 18)
                          .copyWith(height: 1.1),
                    ),
                    Text(names,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: LinesType.body(p.quiet, size: 13)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  key: const ValueKey('missed-band-today'),
                  onPressed: () => moveMissedPlaces(context, ref,
                      trip: trip, rows: rows, to: today),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 44),
                    backgroundColor: p.ink,
                    foregroundColor: p.surface,
                  ),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: Text('ADD TO TODAY',
                      style: LinesType.button(p.surface, size: 16)),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                key: const ValueKey('missed-band-pick'),
                onPressed: () async {
                  final day = await pickMissedTarget(context, trip);
                  if (day == null || !context.mounted) return;
                  final latest = ref.read(savedLocationsProvider).valueOrNull ??
                      const <SavedLocation>[];
                  final yesterday =
                      DateTime(today.year, today.month, today.day - 1);
                  await moveMissedPlaces(context, ref,
                      trip: trip,
                      rows: missedToMove(latest,
                          tripId: trip.id, from: yesterday, to: day),
                      to: day);
                },
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 44),
                  side: BorderSide(color: p.ink, width: 2),
                ),
                child: Text('PICK A DAY',
                    style: LinesType.button(p.ink, size: 16)),
              ),
              const SizedBox(width: 4),
              IconButton(
                key: const ValueKey('missed-band-close'),
                tooltip: 'Leave them',
                onPressed: () => ref
                    .read(_answeredProvider.notifier)
                    .closeBand(trip.id, today),
                icon: Icon(Icons.close_rounded, color: p.ink),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// "DO THIS EACH MORNING BY ITSELF? / Missed places move to the next day
/// / TURN ON ✕", asked right after a one-tap move (board A7). Owners only:
/// the switch is the trip's, and it also sits in "The trip".
class AutoRollOffer extends ConsumerWidget {
  const AutoRollOffer({super.key, required this.trip, this.onTurnOn});

  final Trip trip;

  /// Saves the switch; true when it stuck. Default: [setTripAutoRoll]. The
  /// trip page passes its own, so its copy of the trip follows.
  final Future<bool> Function()? onTurnOn;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = LinesPalette.of(context);
    return Container(
      key: const ValueKey('auto-roll-offer'),
      margin: const EdgeInsets.fromLTRB(4, 4, 4, 12),
      padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
      decoration: BoxDecoration(
        color: p.pale,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('DO THIS EACH MORNING BY ITSELF?',
                    style: LinesType.heading(p.ink, size: 17)
                        .copyWith(height: 1.1)),
                Text('Missed places move to the next day',
                    style: LinesType.body(p.quiet, size: 13)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            key: const ValueKey('auto-roll-offer-on'),
            onPressed: () async {
              final turnOn = onTurnOn;
              final bool ok;
              if (turnOn != null) {
                ok = await turnOn();
              } else {
                ok = await setTripAutoRoll(context, ref, trip, true);
              }
              if (ok) ref.read(missedJustMovedProvider.notifier).state = null;
            },
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 40),
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            child:
                Text('TURN ON', style: LinesType.button(p.onAction, size: 14)),
          ),
          IconButton(
            key: const ValueKey('auto-roll-offer-close'),
            tooltip: 'Not now',
            onPressed: () {
              ref.read(_answeredProvider.notifier).declineOffer(trip.id);
              ref.read(missedJustMovedProvider.notifier).state = null;
            },
            icon: Icon(Icons.close_rounded, color: p.ink, size: 20),
          ),
        ],
      ),
    );
  }
}

/// Whether the trip page asks "Do this each morning by itself?" now:
/// right after a move, for the owner, while the switch is off and the
/// offer wasn't turned down.
bool autoRollOfferDue(WidgetRef ref, Trip trip, {required bool isOwner}) =>
    isOwner &&
    !trip.autoRollUnvisited &&
    ref.watch(missedJustMovedProvider) == trip.id &&
    !ref.watch(_answeredProvider).contains('offer|${trip.id}');

/// Whether [MissedPlacesSlot] shows anything, for the Map sheet's "empty
/// day" check: today's list may be empty while yesterday's band waits.
bool missedSlotShows(WidgetRef ref, Trip? trip,
    {required bool canEdit, required bool isOwner}) {
  if (trip == null || !canEdit) return false;
  final answered = ref.watch(_answeredProvider);
  if (ref.watch(missedJustMovedProvider) == trip.id) {
    return isOwner &&
        !trip.autoRollUnvisited &&
        !answered.contains('offer|${trip.id}');
  }
  return MissedPlacesSlot.pending(ref, trip, DateTime.now(), answered)
      .isNotEmpty;
}
