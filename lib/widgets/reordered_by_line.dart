import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/haptics.dart';
import '../core/lines.dart';
import '../models/day_plan.dart';
import '../models/trip_collaborator.dart';
import '../providers/auth_provider.dart';
import '../providers/day_plan_provider.dart';
import '../providers/trip_collaborator_provider.dart';
import '../services/day_order_actions.dart';

/// Who last changed [plan]'s order, as the day line names them, or null
/// when the line is not shown: not a shared trip, nobody signed the order,
/// or the last change was [me]. The server signs each change
/// (`trip_day_plans.updated_by`); members are named from their email, the
/// only name the app keeps for them, and the owner (never in the members
/// list) as "the trip owner".
String? reorderedByName({
  required DayPlan? plan,
  required String? me,
  required String ownerId,
  required List<TripCollaborator> collaborators,
}) {
  final by = plan?.updatedBy;
  if (by == null || me == null || by == me || collaborators.isEmpty) {
    return null;
  }
  for (final c in collaborators) {
    if (c.userId == by) return memberName(c.email);
  }
  return by == ownerId ? 'the trip owner' : 'a travel buddy';
}

/// "mia.chen@x.com" → "Mia": the first word of the email's local part.
String memberName(String email) {
  final local = email.split('@').first;
  final word = local
      .split(RegExp(r'[._+\-\d]+'))
      .firstWhere((w) => w.isNotEmpty, orElse: () => '');
  if (word.isEmpty) return 'a travel buddy';
  return word[0].toUpperCase() + word.substring(1).toLowerCase();
}

/// "Reordered by Mia · Undo" under a day (flow plan, step 3: "In a shared
/// trip the day shows who last changed the order"). Undo, for members who
/// can edit, puts the order before that change back; it then carries your
/// name, so the line goes. A change that left the order alone (a stop held
/// in place, step 4) keeps no Undo and reads "Changed by Mia".
class ReorderedByLine extends ConsumerWidget {
  const ReorderedByLine({
    super.key,
    required this.tripId,
    required this.ownerId,
    required this.day,
    required this.plan,
    required this.canEdit,
    this.padding = EdgeInsets.zero,
  });

  final String tripId;
  final String ownerId;
  final DateTime day;
  final DayPlan? plan;
  final bool canEdit;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(currentUserIdProvider);
    final by = plan?.updatedBy;
    // Your own change (every change on a solo trip): no line, and no
    // fetch of the members list.
    if (by == null || me == null || by == me) return const SizedBox.shrink();
    final name = reorderedByName(
      plan: plan,
      me: me,
      ownerId: ownerId,
      collaborators:
          ref.watch(tripCollaboratorsProvider(tripId)).valueOrNull ?? const [],
    );
    if (name == null) return const SizedBox.shrink();
    final p = LinesPalette.of(context);
    final style = LinesType.body(p.quiet, size: 13);
    final undo = canEdit && plan?.previousOrder != null;
    return Padding(
      key: const Key('reordered-by'),
      padding: padding,
      child: Row(
        children: [
          Icon(Icons.swap_vert_rounded, size: 15, color: p.quiet),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
                plan?.previousOrder != null
                    ? 'Reordered by $name'
                    : 'Changed by $name',
                style: style,
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
          ),
          if (undo) ...[
            Text('  ·  ', style: style),
            InkWell(
              borderRadius: BorderRadius.circular(4),
              onTap: () {
                AppHaptics.light();
                undoDayOrder(ref.read(dayPlanRepositoryProvider),
                    tripId: tripId, day: day, source: 'reordered_by');
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                child: Text('Undo',
                    style: LinesType.body(p.ink,
                        size: 13, weight: FontWeight.w600)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
