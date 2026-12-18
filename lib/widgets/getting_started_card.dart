import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/lines.dart';
import '../models/location_model.dart';
import '../models/trip.dart';
import '../providers/onboarding_checklist_provider.dart';

/// ── Getting started, as one card on the Trips tab ─────────────────────────
/// (Concept B, chosen 2026-11-29; in Lines with board UX-3b, 2026-12-18.)
/// "Get the app", already ticked, then the four checklist steps, as
/// numbered stops joined by a route, with a bar and "1 of 5": people finish
/// more when they start with progress. The next step is open, with its
/// button; done steps are ticked; later ones wait, dimmed.
///
/// With no trips of your own the card IS the Trips tab, always (also after
/// deleting every trip, and after the steps were done or hidden): under a
/// "Trips" title, starting again at step 1, with no Hide and no Add trip
/// button. With trips it sits at the top of the list until the four steps
/// are done or the person hides it.
///
/// The buttons only call [onAction]; trip_screen runs the step, and each
/// step hands on to the next (see trip_screen._onChecklistStep).

typedef _StepCopy = ({
  String title,
  String subtitle,
  String action,
  IconData icon,
});

const Map<ChecklistStep, _StepCopy> _copy = {
  ChecklistStep.createTrip: (
    title: 'Create a trip',
    subtitle: 'Name it and pick dates, or decide the dates later.',
    action: 'Create a trip',
    icon: Icons.add_rounded,
  ),
  ChecklistStep.addLocations: (
    title: 'Add your places',
    subtitle: 'Two are enough to plan a route.',
    action: 'Add places',
    icon: Icons.add_location_alt_rounded,
  ),
  ChecklistStep.activateTrip: (
    title: 'Open it on the map',
    subtitle: 'Your places become numbered pins.',
    action: 'Open on map',
    icon: Icons.map_rounded,
  ),
  ChecklistStep.optimizeRoute: (
    title: 'Optimize the route',
    subtitle: 'Your first day, in the best order.',
    action: 'Optimize',
    icon: Icons.route_rounded,
  ),
};

/// Whether the card shows at all.
bool gettingStartedVisible(ChecklistState s) =>
    s.loaded && !s.isComplete && !s.skipped;

/// The step that is open: the first one not done that can be done now.
ChecklistStep? activeChecklistStep(ChecklistState s) {
  for (final step in ChecklistStep.values) {
    if (!s.isDone(step) && s.isEnabled(step)) return step;
  }
  return null;
}

/// The trip the steps work on: the one on the map, else the one with the
/// most places, else the newest. (It used to be "the first trip in the
/// list", which could open a different trip from the one being planned.)
Trip? checklistTripFor(
  List<Trip> trips, {
  String? mapTripId,
  Map<String, int> placeCounts = const {},
}) {
  if (trips.isEmpty) return null;
  for (final t in trips) {
    if (t.id == mapTripId) return t;
  }
  final sorted = [...trips]..sort((a, b) {
      final byPlaces =
          (placeCounts[b.id] ?? 0).compareTo(placeCounts[a.id] ?? 0);
      return byPlaces != 0 ? byPlaces : b.createdAt.compareTo(a.createdAt);
    });
  return sorted.first;
}

/// The day the checklist's Optimize step plans: [selected] when it holds
/// two or more places, else the earliest day that does. Null when no day
/// does (Plan then explains it needs places on the day).
DateTime? checklistPlanDay(List<LocationModel> places, {DateTime? selected}) {
  final perDay = <DateTime, int>{};
  for (final p in places) {
    final d = p.scheduledDate;
    if (d == null) continue;
    final day = DateTime(d.year, d.month, d.day);
    perDay[day] = (perDay[day] ?? 0) + 1;
  }
  if (selected != null) {
    final day = DateTime(selected.year, selected.month, selected.day);
    if ((perDay[day] ?? 0) >= 2) return day;
  }
  final ready = perDay.entries
      .where((e) => e.value >= 2)
      .map((e) => e.key)
      .toList()
    ..sort();
  return ready.isEmpty ? null : ready.first;
}

class GettingStartedCard extends ConsumerWidget {
  const GettingStartedCard({
    super.key,
    required this.onAction,
    required this.onCopyTrip,
    this.noTrips = false,
  });

  /// Runs a step (the open step's button).
  final void Function(ChecklistStep step) onAction;

  /// "Copy with a code", beside Create a trip.
  final VoidCallback onCopyTrip;

  /// No trips of your own: the card is the page (see the class comment).
  final bool noTrips;

  /// Links on this card: the action blue.
  static Color linkColor(BuildContext context) =>
      LinesPalette.of(context).action;

  /// Steps on the card: "Get the app", already done (board UX-3b: people
  /// finish more when they start with progress), then the four.
  static const stepCount = 5;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final saved = ref.watch(checklistProvider);
    if (!noTrips && !gettingStartedVisible(saved)) {
      return const SizedBox.shrink();
    }
    // No trips: a plan starts from step 1, whatever was ticked before (a
    // tick on "Create a trip" with no trip on screen would be wrong).
    final s = noTrips ? const ChecklistState(loaded: true) : saved;
    // Someone who has planned before (then deleted their trips).
    final returning = noTrips &&
        saved.loaded &&
        (saved.isDone(ChecklistStep.createTrip) ||
            saved.isComplete ||
            saved.skipped);
    final p = LinesPalette.of(context);
    final active = activeChecklistStep(s);
    const steps = ChecklistStep.values;
    final doneCount = 1 + steps.where(s.isDone).length;

    final card = Container(
      key: const Key('getting-started-card'),
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: p.ink, width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  returning ? 'YOUR NEXT TRIP' : 'YOUR FIRST DAY',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: LinesType.eyebrow(p.ink, size: 12),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: p.accent,
                  borderRadius: BorderRadius.circular(3),
                ),
                child: Text(
                  '$doneCount of $stepCount'.toUpperCase(),
                  key: const Key('getting-started-progress'),
                  style: LinesType.button(p.onAccent, size: 14),
                ),
              ),
              // Nothing to hide to on the no-trips page.
              if (!noTrips)
                TextButton(
                  key: const Key('getting-started-hide'),
                  onPressed: () => ref.read(checklistProvider.notifier).skip(),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: p.quiet,
                  ),
                  child: Text('Hide',
                      style: LinesType.body(p.quiet, size: 14).copyWith(
                          decoration: TextDecoration.underline,
                          decorationColor: p.quiet)),
                )
              else
                const SizedBox(width: 4),
            ],
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                key: const Key('getting-started-bar'),
                value: doneCount / stepCount,
                minHeight: 8,
                color: p.action,
                backgroundColor: p.paleStrong,
              ),
            ),
          ),
          const SizedBox(height: 14),
          _StepRow(
            number: 1,
            title: 'Get the app',
            subtitle: 'Done. You’re in.',
            done: true,
            open: false,
            nextDone: true,
            last: false,
            onAction: () {},
            onCopyTrip: onCopyTrip,
          ),
          for (var i = 0; i < steps.length; i++)
            _StepRow(
              number: i + 2,
              step: steps[i],
              title: _copy[steps[i]]!.title,
              subtitle: _subtitle(steps[i], s, open: steps[i] == active),
              done: s.isDone(steps[i]),
              open: steps[i] == active,
              // The route between two stops is drawn solid once the stop
              // above it is done.
              nextDone: i + 1 < steps.length && s.isDone(steps[i]),
              last: i == steps.length - 1,
              onAction: () => onAction(steps[i]),
              onCopyTrip: onCopyTrip,
            ),
        ],
      ),
    );

    if (!noTrips) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: card,
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text('TRIPS', style: LinesType.title(p.ink, size: 48)),
          ),
          const SizedBox(height: 10),
          Container(height: 3, color: p.actionLine),
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 10, 0, 16),
            child: Text(
              returning
                  ? 'Welcome back. Four steps to your next trip in order.'
                  : 'You’ve started. Four steps to your first day in order.',
              style: LinesType.body(p.quiet, size: 16),
            ),
          ),
          card,
        ],
      ),
    );
  }

  static String _subtitle(ChecklistStep step, ChecklistState s,
      {required bool open}) {
    if (open && step == ChecklistStep.addLocations && s.locCount == 1) {
      return '1 of 2 added. One more to plan a route.';
    }
    return _copy[step]!.subtitle;
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.number,
    required this.title,
    required this.subtitle,
    required this.done,
    required this.open,
    required this.nextDone,
    required this.last,
    required this.onAction,
    required this.onCopyTrip,
    this.step,
  });

  final int number;

  /// Null for "Get the app", which has no button.
  final ChecklistStep? step;
  final String title;
  final String subtitle;
  final bool done;
  final bool open;
  final bool nextDone;
  final bool last;
  final VoidCallback onAction;
  final VoidCallback onCopyTrip;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final copy = step == null ? null : _copy[step]!;
    final waiting = !done && !open;

    final badge = AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: done ? p.action : p.surface,
        border: done
            ? null
            : Border.all(color: open ? p.action : p.rule, width: open ? 4 : 3),
      ),
      child: Center(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          transitionBuilder: (child, a) =>
              ScaleTransition(scale: a, child: child),
          child: done
              ? Icon(Icons.check_rounded,
                  key: const ValueKey('done'), size: 20, color: p.onAction)
              : Text(
                  '$number',
                  key: const ValueKey('n'),
                  style: LinesType.heading(open ? p.ink : p.quiet, size: 17),
                ),
        ),
      ),
    );

    return Semantics(
      container: true,
      label: 'Step $number of ${GettingStartedCard.stepCount}, $title'
          '${done ? ', done' : open ? ', next' : ''}',
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 32,
              child: Column(
                children: [
                  badge,
                  if (!last)
                    Expanded(
                      child: CustomPaint(
                        painter: _RouteSegment(
                            color: nextDone ? p.action : p.rule,
                            solid: nextDone),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(
                    top: 4, right: 4, bottom: last ? 6 : (open ? 18 : 12)),
                child: Opacity(
                  opacity: waiting ? 0.6 : 1,
                  child: AnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOut,
                    alignment: Alignment.topCenter,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title.toUpperCase(),
                          style: LinesType.heading(done ? p.quiet : p.ink,
                              size: 19),
                        ),
                        if (!done || step == null) ...[
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            style: LinesType.body(p.quiet, size: 14)
                                .copyWith(height: 18 / 14),
                          ),
                        ],
                        if (open && copy != null) ...[
                          const SizedBox(height: 10),
                          Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 2,
                            runSpacing: 4,
                            children: [
                              SizedBox(
                                height: 44,
                                child: FilledButton.icon(
                                  key: Key('getting-started-${step!.name}'),
                                  onPressed: onAction,
                                  icon: Icon(copy.icon, size: 20),
                                  label: Text(copy.action.toUpperCase()),
                                  style: FilledButton.styleFrom(
                                    padding:
                                        const EdgeInsets.fromLTRB(8, 0, 12, 0),
                                  ),
                                ),
                              ),
                              if (step == ChecklistStep.createTrip)
                                TextButton(
                                  key: const Key('getting-started-copy'),
                                  onPressed: onCopyTrip,
                                  style: TextButton.styleFrom(
                                    foregroundColor: p.action,
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6),
                                  ),
                                  child: Text(
                                    'Copy with a code',
                                    style: LinesType.body(p.action, size: 15)
                                        .copyWith(
                                      fontWeight: FontWeight.w600,
                                      decoration: TextDecoration.underline,
                                      decorationColor: p.action,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The route between two stops: dashed while ahead, solid once travelled.
class _RouteSegment extends CustomPainter {
  _RouteSegment({required this.color, required this.solid});

  final Color color;
  final bool solid;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = solid ? 4 : 3
      ..strokeCap = solid ? StrokeCap.butt : StrokeCap.round;
    final x = size.width / 2;
    if (solid) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), p);
      return;
    }
    for (double y = 6; y < size.height - 4; y += 10) {
      canvas.drawLine(
          Offset(x, y), Offset(x, (y + 4).clamp(0, size.height)), p);
    }
  }

  @override
  bool shouldRepaint(_RouteSegment old) =>
      old.color != color || old.solid != solid;
}
