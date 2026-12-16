import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/lines.dart';
import '../models/day_plan.dart';
import '../models/saved_location.dart';
import '../models/trip.dart';
import '../providers/day_plan_provider.dart';
import '../providers/location_provider.dart';
import '../providers/trip_collaborator_provider.dart';
import '../services/trip_reminders.dart';
import '../utils/trip_progress.dart';
import '../utils/trips_overview.dart';
import 'reminders_sheet.dart';
import 'trip_collaborators_row.dart';

/// The Trips tab in the Lines look (board App-01): the lead card for the
/// next trip, then one plain row per other trip.

TripProgress _progressOf(WidgetRef ref, Trip trip, DateTime now) {
  final places =
      ref.watch(savedLocationsProvider).valueOrNull ?? const <SavedLocation>[];
  final plans = ref.watch(dayPlansProvider(trip.id)).valueOrNull ??
      const <String, DayPlan>{};
  return tripProgressOf(trip, places, plans, now);
}

/// The big card at the top: "NEXT TRIP · IN 12 DAYS", the name, dates and
/// places, who plans it, then the trip's progress and its one button
/// ([progress], the screen's TripProgressBlock).
class LeadTripCard extends ConsumerWidget {
  const LeadTripCard({
    super.key,
    required this.entry,
    required this.progress,
    required this.onOpen,
    required this.onPlanTogether,
    this.onLongPress,
    this.now,
  });

  final TripEntry entry;
  final Widget progress;
  final VoidCallback onOpen;
  final VoidCallback onPlanTogether;

  /// A long press picks trips to delete or leave (flow A: the card has no
  /// ⋯; the trip's own settings live on its page).
  final VoidCallback? onLongPress;
  final DateTime? now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = LinesPalette.of(context);
    final at = now ?? DateTime.now();
    final trip = entry.trip;
    final facts = leadFactsLine(trip, _progressOf(ref, trip, at), at);
    final phase = tripPhaseOf(trip, at);
    final chip = countdownLabel(trip, at);
    final eyebrow = [
      phase == TripPhase.underway ? 'ON NOW' : 'NEXT TRIP',
      if (!entry.owned) entry.canEdit ? 'SHARED · CAN EDIT' : 'SHARED',
    ].join(' · ');
    final buddies =
        ref.watch(tripCollaboratorsProvider(trip.id)).asData?.value ?? const [];

    return Semantics(
      container: true,
      child: InkWell(
        key: const Key('lead-trip-card'),
        onTap: onOpen,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(4),
        // Colour B: a blue frame and a blue band across the top carrying
        // "NEXT TRIP" in white and the cyan countdown.
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            border: Border.all(color: p.actionLine, width: 2),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                key: const Key('lead-trip-band'),
                color: p.action,
                padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(eyebrow,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: LinesType.eyebrow(p.onAction, size: 13)),
                    ),
                    if (chip != null)
                      Container(
                        key: const Key('lead-trip-countdown'),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: p.accent,
                          borderRadius: BorderRadius.circular(2),
                        ),
                        child: Text(chip,
                            style: LinesType.eyebrow(p.onAccent, size: 14)),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
                child: Text(
                  trip.name.toUpperCase(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: LinesType.title(p.ink, size: 44),
                ),
              ),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(facts,
                          key: const Key('lead-trip-facts'),
                          maxLines: 2,
                          style: LinesType.body(p.quiet, size: 15)),
                    ),
                    const SizedBox(width: 8),
                    if (buddies.isNotEmpty)
                      InkWell(
                        onTap: onPlanTogether,
                        child: Semantics(
                          button: true,
                          label:
                              TripCollaboratorsRow.countLabel(buddies.length),
                          child: MemberAvatarStack(collaborators: buddies),
                        ),
                      )
                    else if (entry.owned)
                      IconButton(
                        key: const Key('lead-trip-invite'),
                        tooltip: 'Plan together',
                        visualDensity: VisualDensity.compact,
                        onPressed: onPlanTogether,
                        icon:
                            Icon(Icons.person_add_alt_1_outlined, color: p.ink),
                      ),
                  ],
                ),
              ),
              _MorningNoteOffer(trip: trip, now: at),
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: progress,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "A NOTE EACH MORNING? / That day's stops, at 8:00 / TURN ON ✕" on the
/// next-trip card (flow A, board A1): from three days before the trip,
/// while its mornings are still ahead, once per trip. Turning it on or
/// closing it answers it for good; the switch stays in "The trip".
class _MorningNoteOffer extends ConsumerWidget {
  const _MorningNoteOffer({required this.trip, required this.now});

  final Trip trip;
  final DateTime now;

  static bool due(Trip trip, DateTime now) {
    final start = trip.startDate;
    if (trip.isUndated || start == null) return false;
    final today = DateTime(now.year, now.month, now.day);
    final first = DateTime(start.year, start.month, start.day);
    if (first.difference(today).inDays > tripRemindersCardLeadDays) {
      return false;
    }
    return tripRemindersWorthOffering(trip, now);
  }

  Future<void> _answer(WidgetRef ref) async {
    await markTripRemindersOffered(trip.id);
    ref.invalidate(tripRemindersOfferedProvider(trip.id));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!due(trip, now)) return const SizedBox.shrink();
    if (ref.watch(tripRemindersProvider).contains(trip.id)) {
      return const SizedBox.shrink();
    }
    // Hidden until we know it wasn't answered: no flash on every build.
    final offered =
        ref.watch(tripRemindersOfferedProvider(trip.id)).valueOrNull ?? true;
    if (offered) return const SizedBox.shrink();
    final hasStops = (ref.watch(savedLocationsProvider).valueOrNull ??
            const <SavedLocation>[])
        .any((l) => l.tripId == trip.id && l.scheduledDate != null);
    if (!hasStops) return const SizedBox.shrink();

    final p = LinesPalette.of(context);
    return Container(
      key: const Key('lead-trip-morning-note'),
      margin: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(
        color: p.pale,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        children: [
          Icon(Icons.notifications_none_rounded, size: 22, color: p.ink),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('A NOTE EACH MORNING?',
                    style: LinesType.heading(p.ink, size: 17)
                        .copyWith(height: 1.1)),
                Text("That day's stops, at $tripReminderHour:00",
                    style: LinesType.body(p.quiet, size: 13)),
              ],
            ),
          ),
          FilledButton(
            key: const Key('lead-trip-morning-note-on'),
            onPressed: () async {
              final on =
                  await turnOnTripReminders(context, ref, trip, source: 'card');
              if (on) await _answer(ref);
            },
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 40),
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            child:
                Text('TURN ON', style: LinesType.button(p.onAction, size: 14)),
          ),
          IconButton(
            key: const Key('lead-trip-morning-note-close'),
            tooltip: 'Not now',
            onPressed: () => _answer(ref),
            icon: Icon(Icons.close_rounded, color: p.ink, size: 20),
          ),
        ],
      ),
    );
  }
}

/// One trip in the list: the name in capitals, one line under it, and an
/// arrow (or RECAP once it's over). While choosing trips to delete, a
/// box stands in for the arrow.
class TripListRow extends ConsumerWidget {
  const TripListRow({
    super.key,
    required this.entry,
    required this.onTap,
    this.onLongPress,
    this.onRecap,
    this.selecting = false,
    this.selected = false,
    this.now,
  });

  final TripEntry entry;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onRecap;
  final bool selecting;
  final bool selected;
  final DateTime? now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = LinesPalette.of(context);
    final at = now ?? DateTime.now();
    final trip = entry.trip;
    final progress = _progressOf(ref, trip, at);
    final line = tripRowLine(trip, progress, at);
    final finished = tripPhaseOf(trip, at) == TripPhase.ended &&
        progress.places > 0 &&
        onRecap != null;

    final Widget trailing;
    if (selecting) {
      trailing = Container(
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          color: selected ? p.action : null,
          border: Border.all(color: selected ? p.action : p.ink, width: 2),
          borderRadius: BorderRadius.circular(3),
        ),
        child: selected
            ? Icon(Icons.check_rounded, size: 18, color: p.onAction)
            : null,
      );
    } else if (finished) {
      trailing = OutlinedButton(
        key: Key('trip-recap-${trip.id}'),
        onPressed: onRecap,
        // Colour B: a cyan chip, the finished trip's highlight.
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 34),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          backgroundColor: p.accent,
          foregroundColor: p.onAccent,
          side: BorderSide(color: p.accent, width: 2),
        ),
        child: Text('RECAP', style: LinesType.button(p.onAccent, size: 15)),
      );
    } else {
      trailing = Icon(Icons.arrow_forward_rounded, size: 24, color: p.ink);
    }

    return InkWell(
      key: Key('trip-row-${trip.id}'),
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: p.rule)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!entry.owned)
                    Text(entry.canEdit ? 'SHARED · CAN EDIT' : 'SHARED',
                        style: LinesType.eyebrow(p.quiet, size: 11)),
                  Text(
                    trip.name.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: LinesType.heading(p.ink, size: 24),
                  ),
                  const SizedBox(height: 2),
                  Text(line,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: LinesType.body(p.quiet, size: 14)),
                ],
              ),
            ),
            const SizedBox(width: 12),
            trailing,
          ],
        ),
      ),
    );
  }
}

/// "SAVED PLACES · 5 places without a trip": opens them on the map.
class SavedPlacesRow extends StatelessWidget {
  const SavedPlacesRow({super.key, required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return InkWell(
      key: const Key('saved-places-row'),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: p.rule)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('SAVED PLACES',
                      style: LinesType.heading(p.ink, size: 24)),
                  const SizedBox(height: 2),
                  Text(
                    count == 1
                        ? '1 place without a trip'
                        : '$count places without a trip',
                    style: LinesType.body(p.quiet, size: 14),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Icon(Icons.arrow_forward_rounded, size: 24, color: p.ink),
          ],
        ),
      ),
    );
  }
}

/// A two-tone choice chip: ink outline, ink fill when picked.
class LinesChip extends StatelessWidget {
  const LinesChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(3),
        child: Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? p.action : null,
            border: Border.all(color: selected ? p.action : p.ink, width: 2),
            borderRadius: BorderRadius.circular(3),
          ),
          child: Text(label,
              style: LinesType.button(selected ? p.onAction : p.ink, size: 15)),
        ),
      ),
    );
  }
}
