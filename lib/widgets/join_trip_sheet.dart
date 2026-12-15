import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/haptics.dart';
import '../core/lines.dart';
import '../core/theme.dart';
import '../providers/auth_provider.dart';
import '../providers/trip_invite_provider.dart';
import '../repositories/trip_invite_repository.dart';
import '../screens/signup_screen.dart';
import '../services/analytics_service.dart';
import '../utils/countries.dart';
import '../utils/trip_invite_link.dart';
import 'share_trip_sheets.dart';
import 'social_sign_in_buttons.dart';

/// How the join sheet ended.
class JoinTripResult {
  const JoinTripResult._(
      {this.tripId, this.joined = false, this.useEmail = false});

  /// On the trip now (or already was: [joined] false).
  const JoinTripResult.onTrip(String tripId, {required bool joined})
      : this._(tripId: tripId, joined: joined);

  /// Wants to make an account with an email first; the link waits.
  const JoinTripResult.useEmail() : this._(useEmail: true);

  final String? tripId;
  final bool joined;
  final bool useEmail;
}

/// The sheet an invite link opens (flow plan 4.3, "Plan together and
/// share", point 3): what the trip is and who asked, then Join, or for
/// someone signed out the one-tap Apple or Google sign-in that joins right
/// after. Null when closed.
Future<JoinTripResult?> showJoinTripSheet(BuildContext context, String token) {
  AnalyticsService.instance.inviteLinkOpened(
      signedIn: ProviderScope.containerOf(context, listen: false)
              .read(currentUserIdProvider) !=
          null);
  return showModalBottomSheet<JoinTripResult>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppTheme.sheetBarrierColor(context),
    builder: (_) => JoinTripSheet(token: token),
  );
}

class JoinTripSheet extends ConsumerStatefulWidget {
  const JoinTripSheet({super.key, required this.token});

  final String token;

  @override
  ConsumerState<JoinTripSheet> createState() => _JoinTripSheetState();
}

class _JoinTripSheetState extends ConsumerState<JoinTripSheet> {
  late Future<TripInvitePreview?> _preview = _load();
  bool _joining = false;
  String? _joinError;

  Future<TripInvitePreview?> _load() =>
      ref.read(tripInviteRepositoryProvider).preview(widget.token);

  Future<void> _join() async {
    if (_joining) return;
    setState(() {
      _joining = true;
      _joinError = null;
    });
    try {
      final r =
          await ref.read(tripInviteRepositoryProvider).accept(widget.token);
      AnalyticsService.instance
          .inviteLinkJoined(r.joined ? 'joined' : 'already');
      AppHaptics.success();
      if (mounted) {
        Navigator.of(context)
            .pop(JoinTripResult.onTrip(r.tripId, joined: r.joined));
      }
    } on TripInviteException catch (e) {
      if (!mounted) return;
      setState(() {
        _joining = false;
        _joinError = switch (e.error) {
          TripInviteError.invalidLink =>
            'This invite link was turned off. Ask for a new one.',
          TripInviteError.notSignedIn => 'Sign in first, then join.',
          _ => "Couldn't join. Check your connection and try again.",
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = ref.watch(currentUserIdProvider) != null;
    return LinesSheetFrame(
      children: [
        FutureBuilder<TripInvitePreview?>(
          future: _preview,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            if (snap.hasError) {
              final off = snap.error is TripInviteException &&
                  (snap.error as TripInviteException).error ==
                      TripInviteError.invalidLink;
              return _Notice(
                key: const ValueKey('join-error'),
                title: off ? 'LINK TURNED OFF' : "COULDN'T OPEN THE INVITE",
                body: off
                    ? 'This invite link was turned off. Ask for a new one.'
                    : 'Check your connection and try again.',
                onRetry: off ? null : () => setState(() => _preview = _load()),
              );
            }
            final preview = snap.data;
            if (preview == null) {
              return const _Notice(
                key: ValueKey('join-off'),
                title: 'LINK TURNED OFF',
                body: 'This invite link was turned off or never existed. '
                    'Ask for a new one.',
              );
            }
            return _PreviewBody(
              preview: preview,
              signedIn: signedIn,
              joining: _joining,
              error: _joinError,
              onJoin: _join,
              onSignedIn: (_) => _join(),
              onUseEmail: () =>
                  Navigator.of(context).pop(const JoinTripResult.useEmail()),
            );
          },
        ),
        if (!_joining) ...[
          const SizedBox(height: 10),
          LinesCloseButton(onPressed: () => Navigator.of(context).pop()),
        ],
      ],
    );
  }
}

class _PreviewBody extends StatelessWidget {
  const _PreviewBody({
    required this.preview,
    required this.signedIn,
    required this.joining,
    required this.error,
    required this.onJoin,
    required this.onSignedIn,
    required this.onUseEmail,
  });

  final TripInvitePreview preview;
  final bool signedIn;
  final bool joining;
  final String? error;
  final VoidCallback onJoin;
  final void Function(BuildContext) onSignedIn;
  final VoidCallback onUseEmail;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final country = findCountryByCode(preview.countryCode)?.name;
    final others = preview.memberCount - 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(preview.headline.toUpperCase(),
            key: const ValueKey('join-headline'),
            style: LinesType.eyebrow(p.quiet)),
        const SizedBox(height: 4),
        Text(
          preview.tripName.toUpperCase(),
          key: const ValueKey('join-trip-name'),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: LinesType.title(p.ink, size: 30),
        ),
        const SizedBox(height: 6),
        Text(
          [if (country != null) country, preview.facts].join(' · '),
          style: LinesType.body(p.ink, size: 15),
        ),
        if (others > 0)
          Text(
            others == 1
                ? 'One buddy is already planning it.'
                : '$others buddies are already planning it.',
            style: LinesType.body(p.quiet, size: 13),
          ),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
          decoration: BoxDecoration(
            color: p.pale,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(preview.canEdit ? 'YOU CAN EDIT' : 'YOU CAN VIEW',
                  style: LinesType.eyebrow(p.ink)),
              const SizedBox(height: 2),
              Text(
                '${preview.roleLine} Everyone sees the same days and the '
                'same order.',
                style: LinesType.body(p.quiet, size: 13),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (error != null) ...[
          Text(error!,
              key: const ValueKey('join-failed'),
              style: LinesType.body(p.error, size: 13)),
          const SizedBox(height: 8),
        ],
        if (signedIn || joining)
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              key: const ValueKey('join-button'),
              onPressed: joining ? null : onJoin,
              child: joining
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text('Join ${preview.tripName.trim()}'),
            ),
          )
        else ...[
          Text(
            'Sign in to join. It takes one tap, and the trip opens right '
            'after.',
            style: LinesType.body(p.quiet, size: 13),
          ),
          const SizedBox(height: 10),
          if (SocialSignInButtons.anyAvailable)
            SocialSignInButtons(source: 'join', onSignedIn: onSignedIn),
          Center(
            child: TextButton(
              key: const ValueKey('join-email'),
              onPressed: onUseEmail,
              child: Text(SocialSignInButtons.anyAvailable
                  ? 'Use email instead'
                  : 'Sign up with email'),
            ),
          ),
        ],
      ],
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice(
      {super.key, required this.title, required this.body, this.onRetry});

  final String title;
  final String body;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: LinesType.title(p.ink, size: 26)),
        const SizedBox(height: 6),
        Text(body, style: LinesType.body(p.quiet)),
        if (onRetry != null) ...[
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              key: const ValueKey('join-retry'),
              onPressed: onRetry,
              child: const Text('Try again'),
            ),
          ),
        ],
      ],
    );
  }
}

/// The email route for a signed-out invitee: the sign-up screen; once the
/// account exists the waiting link opens the sheet again, with Join.
Future<void> openSignUpForInvite(BuildContext context) =>
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const SignupScreen()),
    );
