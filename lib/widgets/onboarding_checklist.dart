import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../providers/onboarding_checklist_provider.dart';

/// ── Getting-started extras ───────────────────────────────────────────────
/// The checklist itself is the card on the Trips tab (getting_started_card
/// .dart, 2026-11-29; it replaced the amber "Getting started" chip and its
/// sheet). Here: the trip page's "add 2 places" badge and the full-screen
/// celebration when the four steps are done.

/// Floating n/3 badge for trip details while step 2 is the active goal —
/// the checklist lives on home, so this is the in-context reminder of what
/// "done" means here.
class AddLocationsProgressBadge extends ConsumerWidget {
  const AddLocationsProgressBadge({super.key, required this.count});

  /// Live location count of the trip on screen.
  final int count;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(checklistProvider);
    final active = s.loaded &&
        !s.skipped &&
        s.isDone(ChecklistStep.createTrip) &&
        !s.isDone(ChecklistStep.addLocations);
    if (!active) return const SizedBox.shrink();

    const accent = AppTheme.primaryColor;
    // 2 = TripBottomSheet.ahaThreshold — the badge's definition of done.
    final n = count.clamp(0, 2);
    // Material(transparency) matters: this badge floats OUTSIDE the
    // Scaffold, and a Text with no Material ancestor renders with the
    // framework's yellow double-underline fallback style.
    return IgnorePointer(
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xF01B2A3F),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: accent.withValues(alpha: 0.6)),
            boxShadow: const [
              BoxShadow(color: Colors.black38, blurRadius: 8),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < 2; i++) ...[
                Container(
                  width: 9,
                  height: 9,
                  margin: const EdgeInsets.only(right: 5),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i < n ? accent : Colors.white24,
                  ),
                ),
              ],
              const SizedBox(width: 3),
              Text(
                n >= 2
                    ? 'Done!'
                    : 'Add ${2 - n} more place${2 - n == 1 ? '' : 's'} · $n/2',
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
