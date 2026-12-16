import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/lines.dart';
import '../models/trip.dart';
import '../services/trip_reminders.dart';
import '../utils/countries.dart';
import '../utils/trip_dates.dart';
import '../utils/trip_times.dart';
import 'lines_calendar.dart';
import 'lines_kit.dart';
import 'reminders_sheet.dart';

/// What a CHANGE on "The trip" asks for; the trip page runs it.
enum TheTripAction { name, dates, setDates, noDates, times }

/// "The trip" (flow A, board A5): what the trip is, in one sheet the
/// owner opens from the dates line under the trip's name. Name and
/// country, the dates (or Set dates), arrival and leaving times, then two
/// switches: a note each morning, and moving missed places to the next
/// day. A CHANGE closes the sheet with its [TheTripAction]; the switches
/// work in place ([onAutoRoll] saves the second and says whether it
/// stuck).
Future<TheTripAction?> showTheTripSheet(
  BuildContext context, {
  required Trip trip,
  required bool ended,
  required Future<bool> Function(bool on) onAutoRoll,
}) {
  return showLinesSheet<TheTripAction>(
    context,
    eyebrow: 'The trip',
    title: trip.name,
    titleSize: 32,
    builder: (_) =>
        TheTripBody(trip: trip, ended: ended, onAutoRoll: onAutoRoll),
  );
}

class TheTripBody extends ConsumerStatefulWidget {
  const TheTripBody({
    super.key,
    required this.trip,
    required this.ended,
    required this.onAutoRoll,
  });

  final Trip trip;
  final bool ended;
  final Future<bool> Function(bool on) onAutoRoll;

  @override
  ConsumerState<TheTripBody> createState() => _TheTripBodyState();
}

class _TheTripBodyState extends ConsumerState<TheTripBody> {
  late bool _autoRoll = widget.trip.autoRollUnvisited;
  bool _savingRoll = false;
  bool _savingNote = false;

  Trip get _trip => widget.trip;

  void _pick(TheTripAction a) => Navigator.of(context).pop(a);

  Future<void> _setRoll(bool on) async {
    setState(() {
      _autoRoll = on;
      _savingRoll = true;
    });
    final ok = await widget.onAutoRoll(on);
    if (!mounted) return;
    setState(() {
      if (!ok) _autoRoll = !on;
      _savingRoll = false;
    });
  }

  Future<void> _setNote(bool on) async {
    setState(() => _savingNote = true);
    if (on) {
      await turnOnTripReminders(context, ref, _trip, source: 'trip_sheet');
    } else {
      await turnOffTripReminders(context, ref, _trip);
    }
    if (mounted) setState(() => _savingNote = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final trip = _trip;
    final undated = trip.isUndated;
    final start = trip.startDate;
    final end = trip.endDate ?? start;
    final dated = !undated && start != null && end != null;
    final country = findCountryByCode(trip.countryCode);
    final note = trip.description?.trim() ?? '';
    final remindersOn = ref.watch(tripRemindersProvider).contains(trip.id);
    final showNote = dated &&
        (remindersOn || tripRemindersWorthOffering(trip, DateTime.now()));
    final times = dated
        ? tripTimesSummary(trip, (m) => formatMinuteOfDay(context, m))
        : null;
    final days = dated ? daySpanDays(dayKey(start), dayKey(end)) + 1 : 0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(height: 2, color: p.ink),
        _Row(
          key: const Key('the-trip-name'),
          label: 'Name and country',
          value: trip.name,
          sub: [
            if (country != null) country.name,
            if (note.isNotEmpty) note,
          ].join(' · '),
          right: _ChangeButton(
              key: const Key('the-trip-name-change'),
              onPressed: () => _pick(TheTripAction.name)),
        ),
        if (undated)
          _Row(
            key: const Key('the-trip-dates'),
            label: 'Dates',
            value: 'No dates yet',
            sub: 'Days are numbered. Day 1 lands on the day you pick.',
            right: _ChangeButton(
                key: const Key('the-trip-set-dates'),
                label: 'Set dates',
                onPressed: () => _pick(TheTripAction.setDates)),
          )
        else if (dated)
          _Row(
            key: const Key('the-trip-dates'),
            label: 'Dates',
            value: '${linesRangeLabel(start, end)} · '
                '$days day${days == 1 ? '' : 's'}',
            sub: widget.ended
                ? 'The trip is over, so its dates stay.'
                : 'The plan can move with new dates.',
            right: widget.ended
                ? null
                : _ChangeButton(
                    key: const Key('the-trip-dates-change'),
                    onPressed: () => _pick(TheTripAction.dates)),
            below: widget.ended
                ? null
                : Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      key: const Key('the-trip-no-dates'),
                      onPressed: () => _pick(TheTripAction.noDates),
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(0, 36),
                        tapTargetSize: MaterialTapTargetSize.padded,
                      ),
                      child: Text(
                        'Switch to no dates',
                        style: LinesType.body(p.ink, size: 14).copyWith(
                          decoration: TextDecoration.underline,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
          ),
        if (dated && !widget.ended)
          _Row(
            key: const Key('the-trip-times'),
            label: 'Arrive and leave',
            value: times ?? 'Not set',
            sub: 'The first and last day are planned around them.',
            right: _ChangeButton(
                key: const Key('the-trip-times-change'),
                label: times == null ? 'Set' : 'Change',
                onPressed: () => _pick(TheTripAction.times)),
          ),
        if (showNote)
          _Row(
            key: const Key('the-trip-morning-note'),
            label: 'Morning note',
            value: 'A note each morning',
            sub: "That day's stops, at $tripReminderHour:00",
            right: Switch(
              key: const Key('the-trip-morning-note-switch'),
              value: remindersOn,
              onChanged: _savingNote ? null : _setNote,
            ),
          ),
        if (dated)
          _Row(
            key: const Key('the-trip-missed'),
            label: 'Missed places',
            value: 'Move to the next day',
            sub: "Each morning, places you didn't get to move to today "
                'by themselves.',
            right: Switch(
              key: const Key('the-trip-missed-switch'),
              value: _autoRoll,
              onChanged: _savingRoll ? null : _setRoll,
            ),
          ),
      ],
    );
  }
}

/// One line of "The trip": a small label, the value, a quiet line under
/// it, and its button or switch on the right.
class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.label,
    required this.value,
    this.sub = '',
    this.right,
    this.below,
  });

  final String label;
  final String value;
  final String sub;
  final Widget? right;
  final Widget? below;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.rule)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label.toUpperCase(),
                        style: LinesType.eyebrow(p.quiet, size: 12)),
                    const SizedBox(height: 2),
                    Text(value.toUpperCase(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: LinesType.heading(p.ink, size: 20)
                            .copyWith(height: 1.1)),
                    if (sub.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(sub, style: LinesType.body(p.quiet, size: 13)),
                    ],
                  ],
                ),
              ),
              if (right != null) ...[
                const SizedBox(width: 12),
                right!,
              ],
            ],
          ),
          if (below != null) below!,
        ],
      ),
    );
  }
}

class _ChangeButton extends StatelessWidget {
  const _ChangeButton(
      {super.key, required this.onPressed, this.label = 'Change'});

  final VoidCallback onPressed;
  final String label;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        side: BorderSide(color: p.ink, width: 2),
      ),
      child:
          Text(label.toUpperCase(), style: LinesType.button(p.ink, size: 14)),
    );
  }
}
