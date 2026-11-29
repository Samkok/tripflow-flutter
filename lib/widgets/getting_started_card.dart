import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../models/location_model.dart';
import '../models/trip.dart';
import '../providers/onboarding_checklist_provider.dart';

/// ── Getting started, as one card on the Trips tab ─────────────────────────
/// (Concept B, chosen 2026-11-29.) The four checklist steps as numbered
/// stops joined by a route. The next step is open, with its button; done
/// steps are ticked; later ones wait, dimmed.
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
    subtitle:
        'Search cafés, sights and hotels. Two are enough to plan a route.',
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
    subtitle: 'VoyZa puts the stops in the best order for the day.',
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

  /// Links on this card: the app's cyan is too pale for text on white.
  static Color linkColor(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? AppTheme.primaryColor
          : const Color(0xFF1569C7);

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
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final active = activeChecklistStep(s);
    const steps = ChecklistStep.values;

    final card = Container(
      key: const Key('getting-started-card'),
      padding: const EdgeInsets.fromLTRB(18, 14, 10, 8),
      decoration: BoxDecoration(
        color: (dark ? const Color(0xFF223047) : Colors.white)
            .withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.06)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.25 : 0.07),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              // Shrinks before it overflows (large text sizes).
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        returning ? 'Your next trip' : 'Getting started',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.2,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: linkColor(context).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '${s.done.length} of ${steps.length}',
                        key: const Key('getting-started-progress'),
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: linkColor(context),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // Nothing to hide to on the no-trips page.
              if (!noTrips)
                TextButton(
                  key: const Key('getting-started-hide'),
                  onPressed: () => ref.read(checklistProvider.notifier).skip(),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: theme.colorScheme.onSurfaceVariant,
                  ),
                  child: const Text('Hide'),
                ),
            ],
          ),
          SizedBox(height: noTrips ? 14 : 6),
          for (var i = 0; i < steps.length; i++)
            _StepRow(
              number: i + 1,
              step: steps[i],
              done: s.isDone(steps[i]),
              open: steps[i] == active,
              // The route between two stops is drawn solid once the stop
              // above it is done.
              nextDone: i + 1 < steps.length && s.isDone(steps[i]),
              last: i == steps.length - 1,
              placesSoFar:
                  steps[i] == ChecklistStep.addLocations ? s.locCount : 0,
              onAction: () => onAction(steps[i]),
              onCopyTrip: onCopyTrip,
            ),
        ],
      ),
    );

    if (!noTrips) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: card,
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              'Trips',
              style: theme.textTheme.headlineMedium?.copyWith(
                fontSize: 30,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 2, 4, 18),
            child: Text(
              returning
                  ? 'Plan your next trip in four steps.'
                  : 'Plan your first day in four steps.',
              style: theme.textTheme.bodyLarge
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
          card,
        ],
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.number,
    required this.step,
    required this.done,
    required this.open,
    required this.nextDone,
    required this.last,
    required this.placesSoFar,
    required this.onAction,
    required this.onCopyTrip,
  });

  final int number;
  final ChecklistStep step;
  final bool done;
  final bool open;
  final bool nextDone;
  final bool last;
  final int placesSoFar;
  final VoidCallback onAction;
  final VoidCallback onCopyTrip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final copy = _copy[step]!;
    final waiting = !done && !open;
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.32);
    final routeColor = nextDone
        ? AppTheme.primaryColor
        : (dark ? Colors.white : const Color(0xFF17263C))
            .withValues(alpha: 0.2);

    final badge = AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: done || open ? AppTheme.primaryColor : Colors.transparent,
        border: done || open ? null : Border.all(color: muted, width: 2),
        boxShadow: open
            ? [
                BoxShadow(
                  color: AppTheme.primaryColor.withValues(alpha: 0.45),
                  blurRadius: 14,
                ),
              ]
            : null,
      ),
      child: Center(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          transitionBuilder: (child, a) =>
              ScaleTransition(scale: a, child: child),
          child: done
              ? const Icon(Icons.check_rounded,
                  key: ValueKey('done'), size: 20, color: Colors.black)
              : Text(
                  '$number',
                  key: const ValueKey('n'),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                    color: open ? Colors.black : muted,
                  ),
                ),
        ),
      ),
    );

    String subtitle = copy.subtitle;
    if (open && step == ChecklistStep.addLocations && placesSoFar == 1) {
      subtitle = '1 of 2 added. One more to plan a route.';
    }

    return Semantics(
      container: true,
      label: 'Step $number of 4, ${copy.title}'
          '${done ? ', done' : open ? ', next' : ''}',
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 34,
              child: Column(
                children: [
                  badge,
                  if (!last)
                    Expanded(
                      child: CustomPaint(
                        painter:
                            _RouteSegment(color: routeColor, solid: nextDone),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(
                    top: 6, right: 8, bottom: last ? 8 : (open ? 20 : 16)),
                child: Opacity(
                  opacity: waiting ? 0.55 : 1,
                  child: AnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOut,
                    alignment: Alignment.topCenter,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          copy.title,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: done
                                ? theme.colorScheme.onSurfaceVariant
                                : theme.colorScheme.onSurface,
                          ),
                        ),
                        if (!done) ...[
                          const SizedBox(height: 3),
                          Text(
                            subtitle,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                              height: 1.35,
                            ),
                          ),
                        ],
                        if (open) ...[
                          const SizedBox(height: 12),
                          Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 4,
                            runSpacing: 4,
                            children: [
                              SizedBox(
                                height: 44,
                                child: ElevatedButton.icon(
                                  key: Key('getting-started-${step.name}'),
                                  onPressed: onAction,
                                  icon: Icon(copy.icon, size: 20),
                                  label: Text(copy.action),
                                  style: ElevatedButton.styleFrom(
                                    elevation: 0,
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 18),
                                    shape: RoundedRectangleBorder(
                                        borderRadius:
                                            BorderRadius.circular(12)),
                                    textStyle: theme.textTheme.titleSmall
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                ),
                              ),
                              if (step == ChecklistStep.createTrip)
                                TextButton(
                                  key: const Key('getting-started-copy'),
                                  onPressed: onCopyTrip,
                                  style: TextButton.styleFrom(
                                    foregroundColor:
                                        GettingStartedCard.linkColor(context),
                                  ),
                                  child: const Text(
                                    'Copy with a code',
                                    style:
                                        TextStyle(fontWeight: FontWeight.w600),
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
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    final x = size.width / 2;
    if (solid) {
      canvas.drawLine(Offset(x, 4), Offset(x, size.height - 4), p);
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
