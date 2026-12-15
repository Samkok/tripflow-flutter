import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:voyza/core/lines.dart';

import '../providers/all_days_route_provider.dart';
import '../utils/day_visibility.dart';
import 'trip_page_parts.dart' show DayNumberSquare;

/// Colour key for the All days map (board App-21): one chip per day of
/// the trip, "[1] 4", the day's number square and how many places it
/// holds, under the search column. Empty days show "0" and do nothing.
///
/// Every other chip is a switch. Tap a day to hide or show its pins and
/// route; hold a day to show only that day. While a day is hidden a SHOW
/// ALL chip brings them all back.
///
/// Lives in flow under the search column, not Positioned: a widget can't
/// be tapped outside its parent's bounds, and a positioned key had dead
/// chips. Long trips scroll inside a height cap instead of pushing the
/// map's fit window down the screen.
class DayLegend extends ConsumerStatefulWidget {
  const DayLegend({super.key});

  @override
  ConsumerState<DayLegend> createState() => _DayLegendState();
}

class _DayLegendState extends ConsumerState<DayLegend> {
  /// The days a switch acts on: those with places.
  List<DateTime> _days(List<DayLegendEntry> entries) => [
        for (final e in entries)
          if (e.stops > 0) e.day
      ];

  void _tap(DayLegendEntry entry, List<DayLegendEntry> entries) {
    final hidden = ref.read(hiddenTripDaysProvider.notifier);
    hidden.state = toggleDayVisibility(hidden.state, entry.day, _days(entries));
  }

  void _hold(DayLegendEntry entry, List<DayLegendEntry> entries) {
    HapticFeedback.selectionClick();
    final hidden = ref.read(hiddenTripDaysProvider.notifier);
    hidden.state = soloDayVisibility(hidden.state, entry.day, _days(entries));
  }

  void _showAll() {
    ref.read(hiddenTripDaysProvider.notifier).state = const <DateTime>{};
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(allDaysModeProvider)) return const SizedBox.shrink();
    final entries = ref.watch(tripDayLegendProvider);
    if (entries.isEmpty) return const SizedBox.shrink();
    final hiddenCount = entries.where((e) => e.stops > 0 && !e.visible).length;
    final p = LinesPalette.of(context);

    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        // Capped so a 20-day trip can't push the map's fit window off the
        // screen; ClampingScrollPhysics only takes drags once there is
        // something to scroll, so a short key never steals a map pan.
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.3,
          ),
          child: SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final entry in entries) _chip(entry, entries, p),
                if (hiddenCount > 0)
                  _box(
                    p,
                    key: const ValueKey('day-key-show-all'),
                    onTap: _showAll,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text('SHOW ALL',
                          style: LinesType.button(p.ink, size: 14)),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _box(LinesPalette p,
      {required Key key,
      required Widget child,
      VoidCallback? onTap,
      VoidCallback? onLongPress,
      bool strong = true}) {
    return Material(
      key: key,
      color: p.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: strong ? p.ink : p.rule, width: 2),
        borderRadius: BorderRadius.circular(3),
      ),
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: SizedBox(
          height: 32,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 8, 0),
            child: Row(mainAxisSize: MainAxisSize.min, children: [child]),
          ),
        ),
      ),
    );
  }

  Widget _chip(
      DayLegendEntry entry, List<DayLegendEntry> entries, LinesPalette p) {
    final empty = entry.stops == 0;
    final on = entry.visible;
    return Semantics(
      label: entry.label,
      button: !empty,
      toggled: empty ? null : on,
      excludeSemantics: true,
      child: _box(
        p,
        key: ValueKey('day-key-${entry.number}'),
        strong: on,
        onTap: empty ? null : () => _tap(entry, entries),
        onLongPress: empty ? null : () => _hold(entry, entries),
        child: Opacity(
          opacity: on || empty ? 1 : 0.4,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              DayNumberSquare(
                  number: entry.number, color: entry.color, size: 22),
              const SizedBox(width: 6),
              Text('${entry.stops}',
                  style: LinesType.button(on ? p.ink : p.quiet, size: 15)),
            ],
          ),
        ),
      ),
    );
  }
}
