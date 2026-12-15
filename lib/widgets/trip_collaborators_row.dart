import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/trip_collaborator.dart';
import '../providers/trip_collaborator_provider.dart';

/// Collaborator display for a home-page trip card.
///
/// [canManage] = true (owned trips): a compact header ("Shared with N" + the
/// 2-people add button) plus a per-collaborator row with an inline
/// View/Edit permission toggle, so the owner can manage access without
/// opening the trip.
///
/// [canManage] = false (shared trips the user is a guest on): a read-only
/// overlapping avatar stack + count, no add button, no toggles.
/// The Trips card's line about buddies: an invitation while nobody is on
/// the trip with you, else their pictures and how many. Either way it
/// opens Plan together ([onOpen]), where people are invited and roles
/// changed (build step 7: one place for planning together).
class TripCollaboratorsRow extends ConsumerWidget {
  final String tripId;
  final VoidCallback onOpen;

  const TripCollaboratorsRow({
    super.key,
    required this.tripId,
    required this.onOpen,
  });

  static const _avatarSize = 28.0;
  static const _avatarStep = 19.0;
  static const _maxAvatars = 3;

  static const _palette = [
    Color(0xFF2E5BD0),
    Color(0xFF15BFB6),
    Color(0xFF7C4DFF),
    Color(0xFFF5793B),
    Color(0xFFE0568A),
    Color(0xFF1EA672),
  ];

  static Color colorFor(String email) =>
      _palette[email.hashCode.abs() % _palette.length];

  static String initialFor(String email) {
    final local = email.split('@').first.trim();
    return local.isEmpty ? '?' : local[0].toUpperCase();
  }

  static String countLabel(int n) =>
      n == 1 ? 'Shared with 1 person' : 'Shared with $n people';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final collaborators =
        ref.watch(tripCollaboratorsProvider(tripId)).asData?.value ?? const [];
    final muted = theme.colorScheme.onSurfaceVariant;

    if (collaborators.isEmpty) {
      return Row(
        children: [
          Expanded(
            child: Text(
              'Plan together — invite travel buddies',
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          Tooltip(
            message: 'Invite travel buddies',
            child: Material(
              color: theme.colorScheme.primary.withValues(alpha: 0.1),
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onOpen,
                child: Padding(
                  padding: const EdgeInsets.all(7),
                  child: Icon(Icons.group_add_outlined,
                      size: 20, color: theme.colorScheme.primary),
                ),
              ),
            ),
          ),
        ],
      );
    }

    return InkWell(
      onTap: onOpen,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            MemberAvatarStack(collaborators: collaborators),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                countLabel(collaborators.length),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: muted,
                  fontWeight: FontWeight.w500,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Icon(Icons.chevron_right_rounded, size: 20, color: muted),
          ],
        ),
      ),
    );
  }
}

/// Up to three buddies' pictures, overlapping, then "+N".
class MemberAvatarStack extends StatelessWidget {
  final List<TripCollaborator> collaborators;

  const MemberAvatarStack({super.key, required this.collaborators});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visible =
        collaborators.take(TripCollaboratorsRow._maxAvatars).toList();
    final overflow = collaborators.length - visible.length;
    final circleCount = visible.length + (overflow > 0 ? 1 : 0);
    final width = (circleCount - 1) * TripCollaboratorsRow._avatarStep +
        TripCollaboratorsRow._avatarSize;

    Widget circle(Widget child, Color bg, double left) => Positioned(
          left: left,
          child: Container(
            width: TripCollaboratorsRow._avatarSize,
            height: TripCollaboratorsRow._avatarSize,
            decoration: BoxDecoration(
              color: bg,
              shape: BoxShape.circle,
              border: Border.all(color: theme.cardColor, width: 2),
            ),
            alignment: Alignment.center,
            child: child,
          ),
        );

    final children = <Widget>[];
    for (var i = 0; i < visible.length; i++) {
      final email = visible[i].email;
      children.add(circle(
        Text(
          TripCollaboratorsRow.initialFor(email),
          style: const TextStyle(
              color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
        ),
        TripCollaboratorsRow.colorFor(email),
        i * TripCollaboratorsRow._avatarStep,
      ));
    }
    if (overflow > 0) {
      children.add(circle(
        Text('+$overflow',
            style: TextStyle(
                color: theme.colorScheme.onSurfaceVariant,
                fontSize: 11,
                fontWeight: FontWeight.w700)),
        theme.colorScheme.surfaceContainerHighest,
        visible.length * TripCollaboratorsRow._avatarStep,
      ));
    }

    return SizedBox(
      width: width,
      height: TripCollaboratorsRow._avatarSize,
      child: Stack(children: children),
    );
  }
}
