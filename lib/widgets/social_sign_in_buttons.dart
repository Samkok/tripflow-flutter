import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/lines.dart';
import '../providers/auth_provider.dart';
import '../providers/email_verified_provider.dart';
import '../providers/subscription_provider.dart';
import '../providers/trip_collaborator_provider.dart';
import '../providers/user_trip_provider.dart';
import '../screens/terms_screen.dart';
import '../services/analytics_service.dart';
import '../services/auth_service.dart';
import '../services/referral_service.dart';
import '../services/social_auth_service.dart';
import 'app_toast.dart';
import 'google_logo.dart';
import 'sync_confirmation_dialog.dart';

/// "Continue with Apple" (iOS) and "Continue with Google", with the Terms
/// line under them. Shared by the Sign in and Sign up screens, which only
/// decide where to land afterwards ([onSignedIn]) and draw their own
/// divider before the email form.
/// Renders nothing until a provider is configured (SocialAuthConfig).
///
/// One flow for both screens, in the email flow's order: the guest-data
/// question first (its answer is carried out only once a session exists),
/// then the provider's sheet, then the account steps
/// (AuthService.completeSocialSignIn), then the guest data, then home.
/// The same button signs in an existing account or creates a new one.
class SocialSignInButtons extends ConsumerStatefulWidget {
  const SocialSignInButtons({
    super.key,
    required this.source,
    required this.onSignedIn,
    this.referralCode,
  });

  /// 'login' or 'signup', for analytics.
  final String source;

  /// Where to go once signed in (the caller's own navigation rule).
  final void Function(BuildContext context) onSignedIn;

  /// The sign-up screen's referral field, read at tap time.
  final String? Function()? referralCode;

  /// Whether any provider button would show (lets a screen hide its own
  /// spacing around this widget).
  static bool get anyAvailable =>
      SocialAuthService.appleAvailable || SocialAuthService.googleAvailable;

  @override
  ConsumerState<SocialSignInButtons> createState() =>
      _SocialSignInButtonsState();
}

class _SocialSignInButtonsState extends ConsumerState<SocialSignInButtons> {
  SocialProvider? _busy;

  Future<void> _run(SocialProvider provider) async {
    if (_busy != null) return;
    AnalyticsService.instance
        .socialSignInTapped(provider.name, source: widget.source);
    final auth = ref.read(authServiceProvider);

    // 1. The guest-data question, before anything is signed in.
    bool? keep;
    final counts = await auth.getLocalDataCounts();
    if (counts.trips > 0 || counts.places > 0) {
      if (await AuthService.getSyncChoice() == true) {
        keep = true;
      } else {
        if (!mounted) return;
        keep = await showDialog<bool>(
              context: context,
              barrierDismissible: false,
              builder: (_) => SyncConfirmationDialog(
                localLocationCount: counts.places,
                localTripCount: counts.trips,
              ),
            ) ??
            false;
      }
    }
    if (!mounted) return;

    setState(() => _busy = provider);
    final stage = ValueNotifier<String>('Signing in…');
    BuildContext? progressContext;
    void closeProgress() {
      final ctx = progressContext;
      progressContext = null;
      if (ctx != null && ctx.mounted) Navigator.of(ctx).pop();
    }

    try {
      // 2. Google's / Apple's own sheet, then a Supabase session.
      final result = await SocialAuthService.instance.signIn(provider);
      if (!mounted) return;

      // 3. Signed in: the remaining steps, with progress on screen.
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        useRootNavigator: true,
        builder: (ctx) {
          progressContext = ctx;
          return PopScope(
            canPop: false,
            child: _ProgressDialog(stage: stage),
          );
        },
      );
      final isNew = await auth.completeSocialSignIn(
        result.user,
        provider.name,
        givenName: result.givenName,
        familyName: result.familyName,
        onStage: (label, _) => stage.value = label,
      );

      // A referral code typed on the sign-up screen. The signed-in event
      // already ran the redeem step before the code was saved, so redeem
      // here (idempotent; the database has just marked a Google / Apple
      // address verified, which redeeming requires).
      final code = widget.referralCode?.call()?.trim();
      if (isNew && code != null && code.isNotEmpty) {
        await ReferralService.instance.savePendingCode(code);
        await ReferralService.instance.redeemPendingCodeIfAny();
      }

      // 4. The guest data, as decided in step 1.
      if (keep == true) {
        stage.value = 'Syncing your trips and places…';
        await auth.syncLocalLocations();
      } else if (keep == false) {
        await auth.declineSync();
      }
      ref.invalidate(userTripsProvider);
      ref.invalidate(sharedTripsProvider);
      ref.invalidate(emailVerifiedProvider);
      ref.read(subscriptionProvider.notifier).reinitialize();

      closeProgress();
      if (!mounted) return;
      AppToast.success(
        context,
        isNew ? 'Welcome to VoyZa!' : 'Signed in with ${provider.label}.',
      );
      widget.onSignedIn(context);
    } on SocialSignInCancelled {
      // Closed the sheet: nothing to say.
    } catch (e) {
      closeProgress();
      final code = switch (e) {
        AuthException(:final code) => code ?? 'auth',
        GoogleSignInException(:final code) => code.name,
        SignInWithAppleAuthorizationException(:final code) => code.name,
        _ => 'unexpected',
      };
      AnalyticsService.instance
          .socialSignInFailed(provider.name, code: code.toString());
      debugPrint('SocialSignInButtons: ${provider.name} failed: $e');
      if (mounted) {
        AppToast.error(
          context,
          'Could not sign in with ${provider.label}. Please try again.',
        );
      }
    } finally {
      closeProgress();
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final apple = SocialAuthService.appleAvailable;
    final google = SocialAuthService.googleAvailable;
    if (!apple && !google) return const SizedBox.shrink();
    final busy = _busy != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (apple) ...[
          AppleSignInButton(
            busy: _busy == SocialProvider.apple,
            onPressed: busy ? null : () => _run(SocialProvider.apple),
          ),
          const SizedBox(height: 10),
        ],
        if (google)
          GoogleSignInButton(
            busy: _busy == SocialProvider.google,
            onPressed: busy ? null : () => _run(SocialProvider.google),
          ),
        const SizedBox(height: 12),
        _ConsentLine(),
      ],
    );
  }
}

/// The shared shape of the two sign-in buttons: the height, the corners
/// and the type of the app's other buttons (Lines).
const double _socialHeight = 50;
final _socialShape = BorderRadius.circular(4);

/// "Continue with Apple" in the Lines look. Apple's rules for a custom
/// button (Human Interface Guidelines, "Creating a custom Sign in with
/// Apple button") allow the app's own font, the title in capitals and the
/// app's corner radius; they fix the title wording, Apple's logo artwork
/// (AppleLogoPainter, from the sign_in_with_apple package), and a black or
/// white button with the logo and title in the other one.
class AppleSignInButton extends StatelessWidget {
  const AppleSignInButton({
    super.key,
    required this.onPressed,
    this.busy = false,
  });

  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fill = dark ? Colors.white : Colors.black;
    final ink = dark ? Colors.black : Colors.white;
    return Opacity(
      opacity: onPressed == null && !busy ? 0.5 : 1,
      child: Material(
        color: fill,
        shape: RoundedRectangleBorder(borderRadius: _socialShape),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const Key('continue-with-apple'),
          onTap: onPressed,
          child: SizedBox(
            height: _socialHeight,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (busy)
                  SizedBox.square(
                    dimension: 18,
                    child:
                        CircularProgressIndicator(strokeWidth: 2, color: ink),
                  )
                else
                  Padding(
                    // Lifts the logo onto the capitals' optical centre.
                    padding: const EdgeInsets.only(bottom: 3),
                    child: SizedBox(
                      width: 15,
                      height: 18,
                      child: CustomPaint(painter: AppleLogoPainter(color: ink)),
                    ),
                  ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    'CONTINUE WITH APPLE',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: LinesType.button(ink, size: 18),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "Continue with Google" next to it, adapted to the app as Google's
/// branding guidelines allow ("to match your app design"), keeping what
/// they fix: the unmodified four-colour G, the wording, and Google's own
/// colours (white with a #747775 outline and #1F1F1F text in light mode;
/// #131314 with a #8E918F outline and #E3E3E3 text in dark).
class GoogleSignInButton extends StatelessWidget {
  const GoogleSignInButton({
    super.key,
    required this.onPressed,
    this.busy = false,
  });

  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fill = dark ? const Color(0xFF131314) : Colors.white;
    final stroke = dark ? const Color(0xFF8E918F) : const Color(0xFF747775);
    final text = dark ? const Color(0xFFE3E3E3) : const Color(0xFF1F1F1F);
    return Opacity(
      opacity: onPressed == null && !busy ? 0.5 : 1,
      child: Material(
        color: fill,
        shape: RoundedRectangleBorder(
          borderRadius: _socialShape,
          side: BorderSide(color: stroke),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const Key('continue-with-google'),
          onTap: onPressed,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SizedBox(
              height: _socialHeight,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (busy)
                    SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: text),
                    )
                  else
                    const GoogleLogo(size: 18),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      'CONTINUE WITH GOOGLE',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: LinesType.button(text, size: 18),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// These buttons can create an account, so they carry the Terms consent
/// the email form takes with its checkbox.
class _ConsentLine extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final muted = LinesType.body(p.quiet, size: 12);
    return Wrap(
      alignment: WrapAlignment.center,
      children: [
        Text('By continuing you agree to the ', style: muted),
        GestureDetector(
          onTap: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => const TermsScreen())),
          child: Text(
            'Terms & Conditions',
            style: muted.copyWith(
              color: p.actionText,
              decoration: TextDecoration.underline,
              decorationColor: p.actionText,
            ),
          ),
        ),
        Text('.', style: muted),
      ],
    );
  }
}

class _ProgressDialog extends StatelessWidget {
  const _ProgressDialog({required this.stage});

  final ValueNotifier<String> stage;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
        child: Row(
          children: [
            const SizedBox.square(
              dimension: 24,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            const SizedBox(width: 18),
            Expanded(
              child: ValueListenableBuilder<String>(
                valueListenable: stage,
                builder: (_, label, __) => Text(label),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
