import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../core/haptics.dart';
import '../core/lines.dart';
import '../models/day_plan.dart';
import '../models/trip.dart';
import '../models/trip_collaborator.dart';
import '../providers/auth_provider.dart';
import '../providers/day_plan_provider.dart';
import '../providers/subscription_provider.dart';
import '../providers/trip_collaborator_provider.dart';
import '../providers/trip_invite_provider.dart';
import '../repositories/trip_invite_repository.dart';
import '../services/analytics_service.dart';
import '../services/trip_buddy_service.dart';
import '../utils/trip_dates.dart';
import '../utils/trip_invite_link.dart';
import '../widgets/app_toast.dart';
import '../widgets/sign_up_required_sheet.dart';
import '../widgets/trip_collaborators_row.dart';

/// Opens Plan together for [trip]; a guest is asked to sign up first
/// (buddies need accounts, and so does the trip they share).
Future<void> openPlanTogether(
    BuildContext context, WidgetRef ref, Trip trip) async {
  if (ref.read(currentUserIdProvider) == null) {
    await showSignUpRequiredSheet(
      context,
      icon: Icons.group_add_rounded,
      title: 'Sign up to plan together',
      message: 'Buddies see the same days and the same order, and every '
          'change shows up live. Inviting them needs a free account. This '
          'trip stays on your phone and comes with you when you sign up.',
    );
    return;
  }
  if (!context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => PlanTogetherScreen(trip: trip)),
  );
}

/// Plan together (flow plan 4.3, "Plan together and share"; build step 7):
/// who is on the trip and what each may do, and for the owner the ways in
/// for someone new: an invite link for a role, or an email.
class PlanTogetherScreen extends ConsumerStatefulWidget {
  const PlanTogetherScreen({super.key, required this.trip});

  final Trip trip;

  @override
  ConsumerState<PlanTogetherScreen> createState() => _PlanTogetherScreenState();
}

class _PlanTogetherScreenState extends ConsumerState<PlanTogetherScreen> {
  /// The role new buddies get. Edit first: planning together is the point.
  bool _canEdit = true;
  bool _sendingLink = false;
  final _linkButtonKey = GlobalKey();

  String get _tripId => widget.trip.id;

  void _refreshMembers() {
    ref.invalidate(tripCollaboratorsProvider(_tripId));
    ref.invalidate(isTripOwnerProvider(_tripId));
    ref.invalidate(hasWriteAccessProvider(_tripId));
    ref.invalidate(userTripPermissionProvider(_tripId));
  }

  Future<void> _sendInviteLink() async {
    if (_sendingLink) return;
    final box = _linkButtonKey.currentContext?.findRenderObject() as RenderBox?;
    final origin = box == null || !box.hasSize
        ? null
        : box.localToGlobal(Offset.zero) & box.size;
    setState(() => _sendingLink = true);
    try {
      final canEdit = _canEdit;
      final link = await ref
          .read(tripInviteRepositoryProvider)
          .inviteLink(_tripId, canEdit: canEdit);
      AnalyticsService.instance.inviteLinkSent(canEdit ? 'write' : 'read');
      await SharePlus.instance.share(ShareParams(
        text: tripInviteMessage(
            tripName: widget.trip.name, link: link, canEdit: canEdit),
        subject: 'Plan "${widget.trip.name.trim()}" with me on VoyZa',
        sharePositionOrigin: origin,
      ));
    } on TripInviteException catch (e) {
      if (!mounted) return;
      AppToast.error(
        context,
        e.error == TripInviteError.notOwner
            ? 'Only the trip owner can send invite links.'
            : "Couldn't make the link. Check your connection and try again.",
      );
    } catch (e) {
      debugPrint('PlanTogether: share failed: $e');
      if (mounted) AppToast.error(context, "Couldn't open sharing.");
    } finally {
      if (mounted) setState(() => _sendingLink = false);
    }
  }

  Future<void> _turnOffLinks() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Turn off invite links?'),
        content: const Text(
            'Links you sent stop working. Everyone already on the trip stays, '
            'and the next "Send invite link" makes a new one.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Turn off'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await ref.read(tripInviteRepositoryProvider).turnOffLinks(_tripId);
      if (mounted) AppToast.success(context, 'Invite links turned off.');
    } on TripInviteException {
      if (mounted) {
        AppToast.error(context,
            "Couldn't turn them off. Check your connection and try again.");
      }
    }
  }

  Future<void> _inviteByEmail() async {
    final email = await showDialog<String>(
      context: context,
      builder: (_) => const _EmailInviteDialog(),
    );
    if (email == null || !mounted) return;
    final permission = _canEdit ? 'write' : 'read';
    final result = await TripBuddyService.addBuddy(
      context,
      ref,
      tripId: _tripId,
      tripName: widget.trip.name,
      email: email,
      permission: permission,
    );
    if (!mounted) return;
    switch (result.status) {
      case BuddyAddStatus.added:
        AppHaptics.success();
        AppToast.success(
            context, "Added $email. You're planning together now.");
      case BuddyAddStatus.invited:
        AppToast.success(context,
            result.error ?? "Invite sent. They'll join when they sign up.");
        ref.invalidate(pendingInvitesProvider(_tripId));
      case BuddyAddStatus.cancelled:
        break;
      case BuddyAddStatus.error:
        AppToast.error(context, result.error ?? "Couldn't invite them.");
    }
  }

  Future<void> _setPermission(TripCollaborator c, String permission) async {
    if (c.permission == permission) return;
    final ok = await ref
        .read(tripCollaboratorRepositoryProvider)
        .updatePermission(collaboratorId: c.id, permission: permission);
    if (!mounted) return;
    if (ok) {
      _refreshMembers();
      AppToast.success(
          context,
          permission == 'write'
              ? '${_nameFor(c)} can edit now.'
              : '${_nameFor(c)} can view now.');
    } else {
      AppToast.error(context, "Couldn't change that. Please try again.");
    }
  }

  Future<void> _remove(TripCollaborator c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove from this trip?'),
        content: Text('${_nameFor(c)} will no longer see or change '
            '${widget.trip.name.trim()}. Places they added stay.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final removed = await ref
        .read(tripCollaboratorRepositoryProvider)
        .removeCollaborator(c.id);
    if (!mounted) return;
    if (removed) {
      _refreshMembers();
      AppToast.info(context, 'Removed ${_nameFor(c)} from the trip.');
    } else {
      AppToast.error(context, "Couldn't remove them. Please try again.");
    }
  }

  String _nameFor(TripCollaborator c) {
    final first =
        ref.read(userProfileByIdProvider(c.userId)).valueOrNull?.firstName;
    return first != null && first.trim().isNotEmpty ? first.trim() : c.email;
  }

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final me = ref.watch(currentUserIdProvider);
    final ownerId = widget.trip.userId;
    final isOwner = me != null && ownerId == me;
    final collaboratorsAsync = ref.watch(tripCollaboratorsProvider(_tripId));
    final collaborators = collaboratorsAsync.valueOrNull ?? const [];
    final pending = isOwner
        ? ref.watch(pendingInvitesProvider(_tripId)).valueOrNull ??
            const <Map<String, dynamic>>[]
        : const <Map<String, dynamic>>[];
    final plans = ref.watch(dayPlansProvider(_tripId)).valueOrNull ??
        const <String, DayPlan>{};
    final ownerIsPro = isOwner
        ? ref.watch(isProProvider)
        : ref.watch(proOwnerTripIdsNowProvider).contains(_tripId);
    final now = DateTime.now();
    String activity(String userId, DateTime? joinedAt) => memberActivityLine(
          userId: userId,
          joinedAt: joinedAt,
          plans: plans,
          tripStart: widget.trip.startDate,
          now: now,
        );

    final ownerLine = ownerIsPro
        ? 'Pro · buddies add places without a limit'
        : isOwner
            ? 'With Pro, buddies add places without a limit'
            : activity(ownerId, null);

    return Scaffold(
      backgroundColor: p.surface,
      appBar: AppBar(
        backgroundColor: p.surface,
        elevation: 0,
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
        titleSpacing: 0,
        title: Text('PLAN TOGETHER',
            key: const ValueKey('plan-together-title'),
            style: LinesType.heading(p.ink)),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
        children: [
          Text(
            'Everyone sees the same days and the same order. Changes show up '
            'live.',
            style: LinesType.body(p.quiet, size: 15),
          ),
          if (isOwner) ...[
            const SizedBox(height: 18),
            Text('NEW BUDDIES CAN', style: LinesType.eyebrow(p.ink)),
            const SizedBox(height: 6),
            _RoleSwitch(
              canEdit: _canEdit,
              onChanged: (v) {
                AppHaptics.tick();
                setState(() => _canEdit = v);
              },
            ),
            const SizedBox(height: 6),
            Text(
              _canEdit
                  ? 'Editors can add places, drag stops and optimize.'
                  : 'Viewers see the plan and every change, and change '
                      'nothing.',
              style: LinesType.body(p.quiet, size: 13),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: _linkButtonKey,
                onPressed: _sendingLink ? null : _sendInviteLink,
                icon: _sendingLink
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.link_rounded, size: 20),
                label: const Text('Send invite link'),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Anyone with the link can join after signing in, until you '
              'turn links off.',
              style: LinesType.body(p.quiet, size: 13),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 4,
              children: [
                TextButton.icon(
                  key: const ValueKey('invite-email'),
                  onPressed: _inviteByEmail,
                  icon: const Icon(Icons.mail_outline_rounded, size: 18),
                  label: const Text('Invite by email'),
                ),
                TextButton(
                  key: const ValueKey('links-off'),
                  onPressed: _turnOffLinks,
                  child: const Text('Turn off links'),
                ),
              ],
            ),
          ] else ...[
            const SizedBox(height: 10),
            Text('Only the trip owner can invite people.',
                style: LinesType.body(p.quiet, size: 13)),
          ],
          const SizedBox(height: 18),
          Text(
            'ON THIS TRIP · ${1 + collaborators.length}',
            key: const ValueKey('members-count'),
            style: LinesType.eyebrow(p.ink),
          ),
          const SizedBox(height: 6),
          Container(height: 2, color: p.actionLine),
          _MemberRow(
            key: const ValueKey('member-owner'),
            userId: ownerId,
            fallbackName: isOwner ? 'You' : 'Trip owner',
            isMe: isOwner,
            line: ownerLine,
            avatarColor: p.ink,
            role: 'Owner',
          ),
          for (final c in collaborators)
            _MemberRow(
              key: ValueKey('member-${c.userId}'),
              userId: c.userId,
              fallbackName: c.email,
              isMe: c.userId == me,
              line: activity(c.userId, c.createdAt),
              avatarColor: TripCollaboratorsRow.colorFor(c.email),
              avatarSeed: c.email,
              role: c.permission == 'write' ? 'Can edit' : 'Can view',
              onRole: isOwner
                  ? (choice) => choice == 'remove'
                      ? _remove(c)
                      : _setPermission(c, choice)
                  : null,
              currentPermission: c.permission,
            ),
          if (collaboratorsAsync.isLoading && collaborators.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (pending.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text('INVITED BY EMAIL · WAITING',
                style: LinesType.eyebrow(p.quiet)),
            const SizedBox(height: 4),
            for (final invite in pending)
              _PendingRow(
                email: (invite['email'] as String?) ?? '',
                canEdit: invite['permission'] == 'write',
                onRevoke: () async {
                  final ok = await ref
                      .read(tripCollaboratorRepositoryProvider)
                      .revokePendingInvite(invite['id'] as String);
                  if (!context.mounted) return;
                  if (ok) {
                    ref.invalidate(pendingInvitesProvider(_tripId));
                    AppToast.info(context, 'Invite cancelled.');
                  } else {
                    AppToast.error(context, "Couldn't cancel the invite.");
                  }
                },
              ),
          ],
        ],
      ),
    );
  }
}

/// The member's line under their name: the last day they reordered
/// ("Reordered Day 2 yesterday"), else when they joined ("Joined 3 days
/// ago"); empty when neither is known.
String memberActivityLine({
  required String userId,
  required DateTime? joinedAt,
  required Map<String, DayPlan> plans,
  required DateTime? tripStart,
  required DateTime now,
}) {
  DayPlan? latest;
  for (final plan in plans.values) {
    final at = plan.updatedAt;
    if (plan.updatedBy != userId || at == null) continue;
    if (latest == null || at.isAfter(latest.updatedAt!)) latest = plan;
  }
  if (latest != null) {
    final start = tripStart;
    final n = start == null ? null : daySpanDays(dayKey(start), latest.day) + 1;
    final which = n == null || n < 1 ? 'a day' : 'Day $n';
    return 'Reordered $which ${sinceLabel(latest.updatedAt!, now)}';
  }
  if (joinedAt != null) return 'Joined ${sinceLabel(joinedAt, now)}';
  return '';
}

/// "just now", "5 min ago", "today", "yesterday", "3 days ago", "on 2 Dec".
String sinceLabel(DateTime at, DateTime now) {
  final local = at.toLocal();
  final gap = now.difference(local);
  if (gap.inMinutes < 1) return 'just now';
  if (gap.inMinutes < 60) return '${gap.inMinutes} min ago';
  final days = daySpanDays(dayKey(local), dayKey(now));
  if (days <= 0) return 'today';
  if (days == 1) return 'yesterday';
  if (days < 7) return '$days days ago';
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return 'on ${local.day} ${months[local.month - 1]}';
}

/// EDIT | ONLY VIEW.
class _RoleSwitch extends StatelessWidget {
  const _RoleSwitch({required this.canEdit, required this.onChanged});

  final bool canEdit;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    Widget half(String label, bool value) {
      final on = canEdit == value;
      return Expanded(
        child: Semantics(
          button: true,
          selected: on,
          label: label,
          excludeSemantics: true,
          child: InkWell(
            key: ValueKey('role-${value ? 'edit' : 'view'}'),
            onTap: on ? null : () => onChanged(value),
            child: Container(
              height: 46,
              alignment: Alignment.center,
              color: on ? p.action : p.surface,
              child: Text(label.toUpperCase(),
                  style: LinesType.button(on ? p.onAction : p.ink)),
            ),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: p.ink, width: 2),
        borderRadius: BorderRadius.circular(4),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(children: [half('Edit', true), half('Only view', false)]),
    );
  }
}

/// One person on the trip: a circle with their initial, their name and a
/// line under it, and their role (a menu for the owner).
class _MemberRow extends ConsumerWidget {
  const _MemberRow({
    super.key,
    required this.userId,
    required this.fallbackName,
    required this.isMe,
    required this.line,
    required this.avatarColor,
    required this.role,
    this.avatarSeed,
    this.onRole,
    this.currentPermission,
  });

  final String userId;
  final String fallbackName;
  final bool isMe;
  final String line;
  final Color avatarColor;
  final String? avatarSeed;
  final String role;

  /// write, read or remove; null when the role can't be changed here.
  final ValueChanged<String>? onRole;
  final String? currentPermission;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = LinesPalette.of(context);
    final first = userId.isEmpty
        ? null
        : ref.watch(userProfileByIdProvider(userId)).valueOrNull?.firstName;
    final known = first != null && first.trim().isNotEmpty;
    final name = isMe ? 'You' : (known ? first.trim() : fallbackName);
    final initial = (known ? first.trim() : (avatarSeed ?? fallbackName))
        .trim()
        .characters
        .firstOrNull
        ?.toUpperCase();
    final chip = Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
      decoration: BoxDecoration(
        border: Border.all(color: p.ink, width: 1.5),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(role.toUpperCase(), style: LinesType.button(p.ink, size: 14)),
          if (onRole != null)
            Icon(Icons.expand_more_rounded, size: 18, color: p.ink)
          else
            const SizedBox(width: 4),
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.rule)),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration:
                BoxDecoration(color: avatarColor, shape: BoxShape.circle),
            child: Text(
              initial ?? '?',
              style: LinesType.heading(
                  avatarColor == p.ink ? p.surface : Colors.white,
                  size: 17),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: LinesType.body(p.ink,
                        size: 16, weight: FontWeight.w600)),
                if (line.isNotEmpty)
                  Text(line,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: LinesType.body(p.quiet, size: 13)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (onRole == null)
            chip
          else
            PopupMenuButton<String>(
              tooltip: 'Change what $name can do',
              onSelected: onRole,
              itemBuilder: (_) => [
                CheckedPopupMenuItem(
                  value: 'write',
                  checked: currentPermission == 'write',
                  child: const Text('Can edit'),
                ),
                CheckedPopupMenuItem(
                  value: 'read',
                  checked: currentPermission == 'read',
                  child: const Text('Can view'),
                ),
                const PopupMenuDivider(),
                const PopupMenuItem(
                  value: 'remove',
                  child: Text('Remove from trip'),
                ),
              ],
              child: chip,
            ),
        ],
      ),
    );
  }
}

/// An email invite that is waiting for its person to sign up.
class _PendingRow extends StatelessWidget {
  const _PendingRow({
    required this.email,
    required this.canEdit,
    required this.onRevoke,
  });

  final String email;
  final bool canEdit;
  final VoidCallback onRevoke;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.rule)),
      ),
      child: Row(
        children: [
          Icon(Icons.hourglass_top_rounded, size: 20, color: p.quiet),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(email,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: LinesType.body(p.ink, weight: FontWeight.w600)),
                Text(
                  '${canEdit ? 'Can edit' : 'Can view'} · joins when they '
                  'sign up',
                  style: LinesType.body(p.quiet, size: 13),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Cancel this invite',
            icon: Icon(Icons.close_rounded, size: 20, color: p.quiet),
            onPressed: onRevoke,
          ),
        ],
      ),
    );
  }
}

/// "Their email address" with Invite and Cancel. Returns the address.
class _EmailInviteDialog extends StatefulWidget {
  const _EmailInviteDialog();

  @override
  State<_EmailInviteDialog> createState() => _EmailInviteDialogState();
}

class _EmailInviteDialogState extends State<_EmailInviteDialog> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final email = _controller.text.trim().toLowerCase();
    if (!TripBuddyService.isValidEmail(email)) {
      setState(() => _error = 'Please enter a valid email address');
      return;
    }
    Navigator.of(context).pop(email);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Invite by email'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text("They join right away if they have an account. If "
              "they're new to VoyZa, you both get a free month of Pro when "
              'they sign up.'),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('invite-email-field'),
            controller: _controller,
            autofocus: true,
            cursorOpacityAnimates: false,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _submit(),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            decoration: InputDecoration(
              hintText: 'Their email address',
              errorText: _error,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('invite-email-send'),
          onPressed: _submit,
          child: const Text('Invite'),
        ),
      ],
    );
  }
}
