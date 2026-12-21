import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/haptics.dart';
import '../core/lines.dart';
import '../providers/map_ui_state_provider.dart';
import 'lines_action_sheet.dart';
import 'place_selection_actions.dart';

/// The bar over the map's list while places are being picked (Sam,
/// 2026-12-19: selecting several on the map's sheet). It stands where the
/// search field was: stop, how many are picked, all or none, MOVE to
/// another day, and ⋯ for the rest (done, skip, copy, another trip,
/// delete). A tap on a row picks it; the actions are the trip page's.
class MapSelectionBar extends ConsumerWidget {
  const MapSelectionBar({
    super.key,
    required this.allIds,
    required this.day,
    required this.hasWriteAccess,
    required this.canEdit,
    required this.promptContext,
    required this.actionsRef,
  });

  /// Every place on the list, for ALL.
  final List<String> allIds;

  /// The open day (null on All days): Delete then takes a stay that spans
  /// several days off this day only.
  final DateTime? day;

  final bool hasWriteAccess;

  /// Places may move and be skipped (not on a past day).
  final bool canEdit;

  /// Outlives the bar, which goes once the selection is used: the day
  /// picker and the accommodation prompt after a move open from here.
  final BuildContext promptContext;

  /// The sheet's ref, for the same reason: a move still asks about a stay
  /// after the selection (and with it this bar) is gone.
  final WidgetRef actionsRef;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = LinesPalette.of(context);
    final picked = ref.watch(selectedLocationsProvider);
    final n = picked.length;
    final everything = allIds.isNotEmpty && allIds.every(picked.contains);
    final fg = p.surface;

    Widget textButton(String key, String label, VoidCallback? onPressed) =>
        TextButton(
          key: ValueKey(key),
          onPressed: onPressed,
          style: TextButton.styleFrom(
            foregroundColor: fg,
            disabledForegroundColor: fg.withValues(alpha: 0.4),
            minimumSize: const Size(44, 44),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: Text(label,
              style: LinesType.button(
                  onPressed == null ? fg.withValues(alpha: 0.4) : fg,
                  size: 15)),
        );

    return Semantics(
      container: true,
      liveRegion: true,
      label: n == 0 ? 'Selecting places' : '${placesCount(n)} selected',
      child: Container(
        key: const ValueKey('map-select-bar'),
        height: 52,
        padding: const EdgeInsets.only(left: 2, right: 4),
        decoration: BoxDecoration(
          color: p.ink,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          children: [
            IconButton(
              key: const ValueKey('map-select-cancel'),
              tooltip: 'Stop selecting',
              onPressed: () {
                AppHaptics.tick();
                clearPlaceSelection(ref);
              },
              icon: Icon(Icons.close_rounded, color: fg),
            ),
            Expanded(
              child: Text(
                n == 0 ? 'TAP PLACES' : '$n SELECTED',
                key: const ValueKey('map-select-count'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: LinesType.heading(fg, size: 18),
              ),
            ),
            textButton(
              'map-select-all',
              everything ? 'NONE' : 'ALL',
              allIds.isEmpty
                  ? null
                  : () {
                      AppHaptics.tick();
                      ref.read(selectedLocationsProvider.notifier).state =
                          everything ? {} : allIds.toSet();
                    },
            ),
            const SizedBox(width: 4),
            FilledButton(
              key: const ValueKey('map-select-move'),
              onPressed: n == 0 || !canEdit
                  ? null
                  : () => moveSelectedPlacesToDay(promptContext, actionsRef,
                      promptContext: promptContext),
              style: FilledButton.styleFrom(
                backgroundColor: p.action,
                foregroundColor: p.onAction,
                disabledBackgroundColor: fg.withValues(alpha: 0.16),
                disabledForegroundColor: fg.withValues(alpha: 0.4),
                minimumSize: const Size(64, 36),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(4)),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text('MOVE',
                  style: LinesType.button(
                      n == 0 || !canEdit
                          ? fg.withValues(alpha: 0.4)
                          : p.onAction,
                      size: 15)),
            ),
            IconButton(
              key: const ValueKey('map-select-more'),
              tooltip: 'More for the selected places',
              onPressed: n == 0 ? null : () => _more(context, n),
              icon: Icon(Icons.more_horiz_rounded,
                  color: n == 0 ? fg.withValues(alpha: 0.4) : fg),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _more(BuildContext context, int n) async {
    final choice = await showLinesActions<String>(
      context,
      eyebrow: 'Selected',
      title: placesCount(n),
      actions: [
        if (canEdit)
          const LinesAction('move',
              icon: Icons.calendar_today_outlined,
              label: 'Move to another day'),
        if (hasWriteAccess)
          const LinesAction('done',
              icon: Icons.check_rounded, label: 'Mark as done'),
        if (canEdit)
          const LinesAction('skip',
              icon: Icons.remove_circle_outline,
              label: 'Skip',
              subtitle: 'They stay on the day as not visited'),
        const LinesAction('copy',
            icon: Icons.copy_rounded, label: 'Copy to another day'),
        if (hasWriteAccess)
          const LinesAction('move_trip',
              icon: Icons.luggage_outlined, label: 'Move to another trip'),
        if (hasWriteAccess)
          const LinesAction('delete',
              icon: Icons.delete_outline, label: 'Delete', destructive: true),
      ],
    );
    if (choice == null || !promptContext.mounted) return;
    final c = promptContext;
    final ref = actionsRef;
    switch (choice) {
      case 'move':
        await moveSelectedPlacesToDay(c, ref, promptContext: c);
      case 'done':
        markSelectedPlacesDone(ref);
      case 'skip':
        await skipSelectedPlaces(c, ref);
      case 'copy':
        await copySelectedPlacesToDay(c, ref, promptContext: c);
      case 'move_trip':
        await moveSelectedPlacesToTrip(c, ref);
      case 'delete':
        await deleteSelectedPlaces(c, ref, day: day);
    }
  }
}
