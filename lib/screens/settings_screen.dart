import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:permission_handler/permission_handler.dart' as ph;
import 'package:url_launcher/url_launcher.dart';
import 'package:voyza/providers/onboarding_provider.dart';
import 'package:voyza/screens/terms_screen.dart';
import 'package:voyza/services/review_prompt_service.dart';
import 'package:voyza/widgets/appearance_picker.dart';
import 'package:voyza/widgets/app_toast.dart';
import 'package:voyza/widgets/rotating_globe_background.dart';

import '../providers/auth_provider.dart';
import '../providers/email_verified_provider.dart';
import '../providers/arrival_radius_provider.dart';
import '../providers/zoom_fit_settings_provider.dart';
import '../services/notification_service.dart';
import '../core/measurement_config.dart';
import '../services/analytics_consent_service.dart';
import '../services/test_traffic_service.dart';
import '../widgets/measurement_settings_tiles.dart';
import '../providers/referral_provider.dart';
import '../providers/trip_collaborator_provider.dart';
import '../providers/user_trip_provider.dart';
import '../providers/trip_provider.dart';
import '../providers/subscription_provider.dart';
import '../widgets/email_verify_banner.dart';
import '../widgets/logout_confirmation_dialog.dart';
import '../widgets/delete_account_dialog.dart';
import '../widgets/pro_status_row.dart';
import '../core/lines.dart';
import '../providers/passport_provider.dart';
import '../services/celebrations_prefs.dart';
import '../services/analytics_service.dart';
import '../widgets/passport_card.dart';
import 'change_email_screen.dart';
import 'login_screen.dart';
import 'profile_screen.dart';
import 'referral_screen.dart';
import 'security_screen.dart';
import 'signup_screen.dart';
import '../services/social_auth_service.dart';
import '../widgets/google_logo.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Stack(
      children: [
        // Ambient rotating globe behind the whole page (the translucent
        // cards let it show through). Paused while this tab is offstage.
        Positioned.fill(
          child: ColoredBox(
            color: Theme.of(context).colorScheme.surface,
            child: RotatingGlobeBackground(
              animate: ref.watch(selectedTabIndexProvider) == 2,
            ),
          ),
        ),
        Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            bottom: false,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              children: [
                // The You tab (flow plan 4.2): the passport on top, the
                // settings below.
                const _YouHeader(),
                const SizedBox(height: 14),
                const _PassportSection(),
                const SizedBox(height: 24),
                Builder(builder: (context) {
                  final lines = LinesPalette.of(context);
                  return Padding(
                    padding: const EdgeInsets.only(left: 2, bottom: 10),
                    child: Text('SETTINGS',
                        style: LinesType.eyebrow(lines.quiet, size: 12)),
                  );
                }),
                // The one subscription surface: free, trial or Pro, one row.
                const ProStatusRow(),
                const SizedBox(height: 16),

                // Profile Section
                _buildSectionHeader(context, 'Profile'),
                _buildProfileCard(context, ref),
                // Unverified-email nudge — renders nothing when verified,
                // signed out, or dismissed.
                const EmailVerifyBanner(),
                const SizedBox(height: 24),

                // Invite friends — referral program (signed-in users only).
                // Top of the page (owner call): the growth surface leads.
                if (ref.watch(currentUserProvider) != null) ...[
                  _buildSectionHeader(context, 'Invite friends'),
                  _buildInviteFriendsTile(context, ref),
                  const SizedBox(height: 24),
                ],

                // Security Section (only for signed-in users)
                if (ref.watch(currentUserProvider) != null) ...[
                  _buildSectionHeader(context, 'Security'),
                  // A Google / Apple-only account has no password to change
                  // and its email belongs to that provider: one line saying
                  // how it signs in instead.
                  if (_signInMethods(ref).hasPassword) ...[
                    _buildSecurityTile(context),
                    const SizedBox(height: 12),
                    _buildEmailTile(context, ref),
                  ] else
                    _buildSignInMethodTile(context, ref),
                  const SizedBox(height: 24),
                ],

                // Preferences Section
                _buildSectionHeader(context, 'Preferences'),
                const _AppearanceTile(),
                const SizedBox(height: 12),
                const _NotificationTile(),
                const SizedBox(height: 12),
                const _CelebrationsTile(),
                const SizedBox(height: 12),
                const _LocationTile(),
                const SizedBox(height: 12),
                const _ArrivalRadiusTile(),
                const SizedBox(height: 12),
                const _IncludeCurrentInFitTile(),
                const SizedBox(height: 12),
                // One switch today; two (usage analytics, ads measurement)
                // in builds that measure advertising.
                if (MeasurementConfig.adsMeasurement)
                  const MeasurementSettingsTiles()
                else
                  const _AnalyticsTile(),
                const SizedBox(height: 24),

                // About Section
                _buildSectionHeader(context, 'About'),
                _buildTermsTile(context),
                const SizedBox(height: 12),
                _buildPrivacyTile(context),
                const SizedBox(height: 12),
                _buildRateTile(context),
                const SizedBox(height: 12),
                _buildFeedbackTile(context),
                const SizedBox(height: 12),
                const _VersionLine(),
                const SizedBox(height: 12),

                // Danger Zone - only show for authenticated users
                if (ref.watch(currentUserProvider) != null) ...[
                  _buildDangerSection(context, ref),
                  const SizedBox(height: 100),
                ] else
                  const SizedBox(height: 100),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSectionHeader(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12.0, left: 4.0),
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
      ),
    );
  }

  Widget _buildProfileCard(BuildContext context, WidgetRef ref) {
    final currentUser = ref.watch(currentUserProvider);

    if (currentUser == null) {
      return Container(
        decoration: BoxDecoration(
          color: Theme.of(context).cardColor.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
          border: Border.all(
            color: Theme.of(context).dividerColor.withValues(alpha: 0.1),
          ),
        ),
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            Text(
              'Sign in to sync your trips',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (context) => const LoginScreen()),
                      );
                    },
                    child: const Text('Sign In'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (context) => const SignupScreen()),
                      );
                    },
                    child: const Text('Sign Up'),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    // Name from the profile row (may still be loading — email leads until
    // it arrives); verified badge from VoyZa's own OTP layer.
    final profile = ref.watch(userProfileProvider).valueOrNull;
    final fullName = [profile?.firstName, profile?.lastName]
        .whereType<String>()
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .join(' ');
    final emailVerified = ref.watch(emailVerifiedProvider).valueOrNull == true;
    final email = currentUser.email ?? 'User';

    return GestureDetector(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const ProfileScreen()),
      ),
      child: Container(
        decoration: BoxDecoration(
          color: Theme.of(context).cardColor.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
          border: Border.all(
            color: Theme.of(context).dividerColor.withValues(alpha: 0.1),
          ),
        ),
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 30,
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  child: Text(
                    (fullName.isNotEmpty ? fullName : email)
                        .substring(0, 1)
                        .toUpperCase(),
                    style: TextStyle(
                      fontSize: 24,
                      color: Theme.of(context).colorScheme.onPrimary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (fullName.isNotEmpty) ...[
                        Text(
                          fullName,
                          style:
                              Theme.of(context).textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                      ],
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              email,
                              style: fullName.isNotEmpty
                                  ? Theme.of(context)
                                      .textTheme
                                      .bodyMedium
                                      ?.copyWith(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurfaceVariant,
                                      )
                                  : Theme.of(context)
                                      .textTheme
                                      .titleMedium
                                      ?.copyWith(
                                        fontWeight: FontWeight.bold,
                                      ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (emailVerified) ...[
                            const SizedBox(width: 4),
                            Icon(
                              Icons.verified_rounded,
                              size: 16,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Account Sync Active',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              color: Colors.green,
                            ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () async {
                  final shouldLogout = await showDialog<bool>(
                    context: context,
                    builder: (context) => const LogoutConfirmationDialog(),
                  );

                  if (shouldLogout == true) {
                    // Clear cached data BEFORE signing out so the brief
                    // window between auth tear-down and navigator swap
                    // doesn't re-render stale trip/location data.
                    ref.invalidate(sharedTripsProvider);
                    ref.invalidate(userTripsProvider);
                    ref.invalidate(tripProvider);

                    // Kick off subscription reinit in parallel — it
                    // doesn't gate navigation, so awaiting it just adds
                    // perceived sign-out latency.
                    ref.read(subscriptionProvider.notifier).reinitialize();

                    // signOut now finishes in ~100–300 ms (local clears
                    // only; network cleanups fire-and-forget). The
                    // `signedOut` event triggers main.dart's listener
                    // which swaps to LoginScreen.
                    await ref.read(authServiceProvider).signOut();
                  }
                },
                icon: const Icon(Icons.logout),
                label: const Text('Sign Out'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSecurityTile(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ListTile(
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const SecurityScreen()),
          );
        },
        leading: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            Icons.lock_outline_rounded,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
        title: const Text('Change Password'),
        subtitle: const Text('Update your account password'),
        trailing: const Icon(Icons.arrow_forward_ios, size: 16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
      ),
    );
  }

  /// How the signed-in account can sign in. An account Supabase lists no
  /// providers for (an older session) counts as a password account.
  ({bool hasPassword, bool google, bool apple}) _signInMethods(WidgetRef ref) {
    final providers =
        SocialAuthService.providersOf(ref.watch(currentUserProvider));
    return (
      hasPassword: providers.isEmpty || providers.contains('email'),
      google: providers.contains('google'),
      apple: providers.contains('apple'),
    );
  }

  /// Security row for an account without a password (Google / Apple only).
  Widget _buildSignInMethodTile(BuildContext context, WidgetRef ref) {
    final methods = _signInMethods(ref);
    final label = methods.google && methods.apple
        ? 'Google or Apple'
        : methods.apple
            ? 'Apple'
            : 'Google';
    final email = ref.watch(currentUserProvider)?.email ?? '';
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(20),
      ),
      child: ListTile(
        leading: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: methods.apple && !methods.google
              ? Icon(Icons.apple, color: Theme.of(context).colorScheme.primary)
              : const GoogleLogo(size: 22),
        ),
        title: Text('Signed in with $label'),
        subtitle: Text(
          email.isEmpty
              ? 'No password on this account'
              : '$email · no password on this account',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
      ),
    );
  }

  /// Change-email entry, surfaced next to Change Password so all account
  /// credentials live under one Security section.
  Widget _buildEmailTile(BuildContext context, WidgetRef ref) {
    final email = ref.watch(currentUserProvider)?.email ?? '';
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ListTile(
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const ChangeEmailScreen()),
          );
        },
        leading: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            Icons.alternate_email_rounded,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
        title: const Text('Change Email'),
        subtitle: Text(
          email.isEmpty ? 'Move this account to a new email' : email,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: const Icon(Icons.arrow_forward_ios, size: 16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
      ),
    );
  }

  Widget _buildInviteFriendsTile(BuildContext context, WidgetRef ref) {
    // Mirror the referral screen's banked-months card: when the user has
    // earned months parked behind an active paid plan, this tile says so
    // instead of the generic pitch.
    final monthsBanked = ref.watch(referralMonthsBankedProvider);
    const bankedColor = Color(0xFF38BDF8);
    final banked = monthsBanked > 0;

    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ListTile(
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (context) => const ReferralScreen()),
          );
        },
        leading: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: banked
                ? bankedColor.withValues(alpha: 0.12)
                : Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            banked ? Icons.savings_rounded : Icons.card_giftcard_rounded,
            color: banked ? bankedColor : Theme.of(context).colorScheme.primary,
          ),
        ),
        title: const Text('Invite friends'),
        subtitle: Text(
          banked
              ? (monthsBanked == 1
                  ? '1 free month banked — starts when your plan ends'
                  : '$monthsBanked free months banked — start when your plan ends')
              : 'Give a month of Pro, get a month free',
          style: banked
              ? const TextStyle(color: bankedColor, fontWeight: FontWeight.w600)
              : null,
        ),
        trailing: const Icon(Icons.arrow_forward_ios, size: 16),
      ),
    );
  }

  Widget _buildTermsTile(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ListTile(
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (context) => const TermsScreen()),
          );
        },
        leading: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            Icons.description_outlined,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
        title: const Text('Terms & Conditions'),
        trailing: const Icon(Icons.arrow_forward_ios, size: 16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
      ),
    );
  }

  Widget _buildPrivacyTile(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ListTile(
        onTap: () async {
          final uri = Uri.parse('https://voyza.xtremon.com/privacy');
          if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
            if (context.mounted) {
              AppToast.error(context, 'Could not open the privacy policy.');
            }
          }
        },
        leading: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            Icons.privacy_tip_outlined,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
        title: const Text('Privacy Policy'),
        trailing: const Icon(Icons.arrow_forward_ios, size: 16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
      ),
    );
  }

  Widget _buildRateTile(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ListTile(
        onTap: () async {
          final shown =
              await ReviewPromptService.instance.requestReviewManually();
          if (!shown && context.mounted) {
            // The OS may silently no-op (e.g. Apple annual cap, Simulator,
            // sideloaded build). Surface a small hint so the tap doesn't
            // look broken.
            AppToast.info(
              context,
              'Thanks! The rating prompt is unavailable right now — '
              'please try again later.',
            );
          }
        },
        leading: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            Icons.star_outline_rounded,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
        title: const Text('Rate VoyZa'),
        subtitle: const Text('Enjoying the app? Leave a quick review'),
        trailing: const Icon(Icons.arrow_forward_ios, size: 16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
      ),
    );
  }

  Widget _buildFeedbackTile(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ListTile(
        onTap: () async {
          final uri = Uri(
            scheme: 'mailto',
            path: 'hengsamkok76@gmail.com',
            queryParameters: {'subject': 'VoyZa Feedback'},
          );
          try {
            final ok = await launchUrl(uri);
            if (!ok && context.mounted) {
              AppToast.warning(
                context,
                'No mail app available. Email us at hengsamkok76@gmail.com',
              );
            }
          } catch (_) {
            if (context.mounted) {
              AppToast.error(
                context,
                'Could not open mail. Email us at hengsamkok76@gmail.com',
              );
            }
          }
        },
        leading: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            Icons.mail_outline_rounded,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
        title: const Text('Send Feedback'),
        subtitle: const Text('Report a bug or suggest a feature'),
        trailing: const Icon(Icons.arrow_forward_ios, size: 16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
      ),
    );
  }

  Widget _buildDangerSection(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12.0, left: 4.0),
          child: Text(
            'Danger Zone',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
              color: Colors.red,
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Colors.red.withValues(alpha: 0.05),
            border: Border.all(color: Colors.red.withValues(alpha: 0.3)),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.warning_rounded,
                      color: Colors.red, size: 20),
                  const SizedBox(width: 8),
                  Text(
                    'Delete Account',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: Colors.red,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Permanently delete your account and all associated data. This action cannot be undone.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => _showDeleteAccountDialog(context, ref),
                  icon: const Icon(Icons.delete_forever),
                  label: const Text('Delete My Account'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.red,
                    side: const BorderSide(color: Colors.red),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _showDeleteAccountDialog(
      BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => const DeleteAccountDialog(),
    );

    if (confirmed == true && context.mounted) {
      // Show loading and proceed with deletion
      _deleteAccount(context, ref);
    }
  }

  Future<void> _deleteAccount(BuildContext context, WidgetRef ref) async {
    final authService = ref.read(authServiceProvider);

    // An account that signs in with Apple, with no Apple token on the
    // server yet: one more Apple confirmation, so the deletion can also
    // remove VoyZa from the person's Apple ID (App Review 5.1.1(v)). The
    // deletion goes ahead whatever Apple answers.
    if (await authService.needsAppleConfirmationBeforeDeletion()) {
      if (!context.mounted) return;
      final go = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Confirm with Apple'),
          content: const Text(
            'Apple asks you to confirm once more, so deleting your account '
            'also removes VoyZa from your Apple ID.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Continue'),
            ),
          ],
        ),
      );
      if (go != true) return;
      await authService.confirmAppleBeforeDeletion();
    }
    if (!context.mounted) return;

    // Show loading dialog
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => const Center(
        child: Card(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(),
                SizedBox(height: 16),
                Text('Deleting your account...'),
              ],
            ),
          ),
        ),
      ),
    );

    try {
      await authService.deleteAccount();

      // Account deleted successfully - navigation will be handled by auth state change
    } catch (e) {
      if (context.mounted) {
        Navigator.of(context).pop(); // Close loading dialog
        AppToast.error(context, 'Failed to delete account: ${e.toString()}');
      }
    }
  }
}

// ---------------------------------------------------------------------------
// Location permission tile — manages its own async state
// ---------------------------------------------------------------------------

class _LocationTile extends StatefulWidget {
  const _LocationTile();

  @override
  State<_LocationTile> createState() => _LocationTileState();
}

class _LocationTileState extends State<_LocationTile>
    with WidgetsBindingObserver {
  bool _enabled = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadState();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Re-check when user returns from system Settings app
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _loadState();
  }

  Future<void> _loadState() async {
    try {
      final permission = await Geolocator.checkPermission();
      final granted = permission == LocationPermission.whileInUse;
      if (mounted)
        setState(() {
          _enabled = granted;
          _loading = false;
        });
    } catch (e) {
      debugPrint('_LocationTile: _loadState failed: $e');
      if (mounted)
        setState(() {
          _enabled = false;
          _loading = false;
        });
    }
  }

  Future<void> _onToggle(bool value) async {
    setState(() => _loading = true);
    try {
      if (value) {
        var permission = await Geolocator.checkPermission();

        // Permanently denied — dialog suppressed, must go to settings
        if (permission == LocationPermission.deniedForever) {
          await ph.openAppSettings();
          if (mounted) setState(() => _loading = false);
          return;
        }

        // Request shows the OS permission dialog
        permission = await Geolocator.requestPermission();

        if (permission == LocationPermission.whileInUse) {
          if (mounted)
            setState(() {
              _enabled = true;
              _loading = false;
            });
        } else if (permission == LocationPermission.deniedForever) {
          // "Don't ask again" was selected — open settings
          await ph.openAppSettings();
          if (mounted)
            setState(() {
              _enabled = false;
              _loading = false;
            });
        } else {
          // User tapped Deny on the dialog
          if (mounted) {
            AppToast.warning(
              context,
              'Location permission denied. Enable it in System Settings.',
            );
            setState(() {
              _enabled = false;
              _loading = false;
            });
          }
        }
      } else {
        // Cannot revoke programmatically — direct user to system settings
        await ph.openAppSettings();
        if (mounted) setState(() => _loading = false);
      }
    } catch (e) {
      debugPrint('_LocationTile: _onToggle failed: $e');
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: SwitchListTile(
        title: const Text('Location Access'),
        subtitle: const Text('Used for map and nearby search'),
        secondary: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            _enabled ? Icons.location_on_rounded : Icons.location_off_outlined,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
        value: _enabled,
        onChanged: _loading ? null : _onToggle,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Notification toggle tile — manages its own async state
// ---------------------------------------------------------------------------

class _NotificationTile extends StatefulWidget {
  const _NotificationTile();

  @override
  State<_NotificationTile> createState() => _NotificationTileState();
}

class _NotificationTileState extends State<_NotificationTile>
    with WidgetsBindingObserver {
  bool _enabled = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadState();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Re-check when user returns from system Settings app
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _loadState();
  }

  Future<void> _loadState() async {
    try {
      final svc = NotificationService();
      final granted = await svc.isSystemPermissionGranted();
      final optedOut = await NotificationService.isOptedOut();
      final effective = NotificationService.switchOn(
          systemGranted: granted, optedOut: optedOut);

      // Only reads: a phone that has not granted permission yet is not the
      // person switching notifications off. (This used to save "off"
      // here, which kept the switch off after they tapped Allow.)
      // Allowed in the phone's settings while VoyZa was in the
      // background: register this device now, not at the next launch.
      if (effective && !_enabled) unawaited(svc.registerToken());

      if (mounted)
        setState(() {
          _enabled = effective;
          _loading = false;
        });
    } catch (e) {
      debugPrint('_NotificationTile: _loadState failed: $e');
      if (mounted)
        setState(() {
          _enabled = false;
          _loading = false;
        });
    }
  }

  Future<void> _onToggle(bool value) async {
    setState(() => _loading = true);
    try {
      if (value) {
        final granted = await NotificationService().enableNotifications();
        if (!granted && mounted) {
          // The phone blocks them, and won't show its prompt again: send
          // the person to VoyZa's page in the phone's settings.
          AppToast.warning(
            context,
            'Notifications are off for VoyZa in your phone\'s settings.',
            actionLabel: 'Open Settings',
            onAction: () => ph.openAppSettings(),
          );
        }
        if (mounted)
          setState(() {
            _enabled = granted;
            _loading = false;
          });
      } else {
        await NotificationService().disableNotifications();
        if (mounted)
          setState(() {
            _enabled = false;
            _loading = false;
          });
      }
    } catch (e) {
      debugPrint('_NotificationTile: _onToggle failed: $e');
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: SwitchListTile(
        title: const Text('Push Notifications'),
        subtitle: const Text('Trip invites and activity alerts'),
        secondary: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            _enabled
                ? Icons.notifications_rounded
                : Icons.notifications_off_outlined,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
        value: _enabled,
        onChanged: _loading ? null : _onToggle,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Nearby radius tile — slider that controls how far the long-press POI
// search reaches around the tapped coordinate on the map screen. Persisted
// via [nearbyRadiusProvider]; default 300m.
// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// Include current location in zoom-to-fit — toggles whether the map's
// "zoom to fit" FAB also fits the device's current position into the
// camera bounds. Defaults to on; persisted via [includeCurrentInFitProvider].
// ---------------------------------------------------------------------------

/// Settings toggle for analytics consent. Reflects the effective state
/// (EU/UK/CH default OFF; elsewhere ON) and lets the user opt in/out anytime.
/// "YOU" with the person's first name on the right, over a rule.
class _YouHeader extends ConsumerWidget {
  const _YouHeader();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lines = LinesPalette.of(context);
    final me = ref.watch(currentUserIdProvider);
    final name = me == null
        ? null
        : ref.watch(userProfileByIdProvider(me)).valueOrNull?.firstName;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Text('YOU', style: LinesType.title(lines.ink, size: 34)),
            ),
            if (name != null && name.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(name.trim(),
                    style: LinesType.body(lines.ink, size: 14)),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Container(height: 2, color: lines.actionLine),
      ],
    );
  }
}

/// The passport; for guests, a line saying an account keeps it.
class _PassportSection extends ConsumerWidget {
  const _PassportSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lines = LinesPalette.of(context);
    final guest = ref.watch(currentUserProvider) == null;
    return PassportCard(
      passport: ref.watch(passportProvider),
      isPro: ref.watch(isProProvider),
      footer: guest
          ? Row(
              children: [
                Expanded(
                  child: Text(
                    'Your passport lives on this phone. '
                    'An account keeps it.',
                    style: LinesType.body(lines.quiet, size: 13),
                  ),
                ),
                TextButton(
                  key: const ValueKey('passport-keep'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const SignupScreen()),
                  ),
                  child: Text('CREATE ACCOUNT',
                      style: LinesType.button(lines.ink, size: 14)),
                ),
              ],
            )
          : null,
    );
  }
}

/// Celebrations on or off (the stamp on a stop, the trip-ready moment).
/// Appearance: Automatic / Light / Dark (step 9a).
class _AppearanceTile extends StatelessWidget {
  const _AppearanceTile();

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        border: Border.all(color: p.rule),
        borderRadius: BorderRadius.circular(4),
      ),
      child: const AppearancePicker(),
    );
  }
}

class _CelebrationsTile extends StatefulWidget {
  const _CelebrationsTile();

  @override
  State<_CelebrationsTile> createState() => _CelebrationsTileState();
}

class _CelebrationsTileState extends State<_CelebrationsTile> {
  bool? _on;

  @override
  void initState() {
    super.initState();
    CelebrationsPrefs.isOn().then((v) {
      if (mounted) setState(() => _on = v);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: SwitchListTile(
        key: const ValueKey('celebrations-switch'),
        value: _on ?? true,
        onChanged: _on == null
            ? null
            : (v) async {
                setState(() => _on = v);
                AnalyticsService.instance.celebrationsSwitched(v);
                await CelebrationsPrefs.setOn(v);
              },
        secondary: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: theme.colorScheme.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(Icons.auto_awesome_outlined,
              color: theme.colorScheme.primary),
        ),
        title: const Text('Celebrations'),
        subtitle: const Text('The stamp on a stop and the trip-ready moment'),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
    );
  }
}

class _AnalyticsTile extends StatefulWidget {
  const _AnalyticsTile();

  @override
  State<_AnalyticsTile> createState() => _AnalyticsTileState();
}

class _AnalyticsTileState extends State<_AnalyticsTile> {
  bool? _enabled;

  @override
  void initState() {
    super.initState();
    AnalyticsConsentService.instance.isEnabled().then((v) {
      if (mounted) setState(() => _enabled = v);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: SwitchListTile(
        value: _enabled ?? false,
        onChanged: _enabled == null
            ? null
            : (v) async {
                setState(() => _enabled = v);
                await AnalyticsConsentService.instance.setConsent(v);
              },
        secondary: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: theme.colorScheme.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(Icons.insights_rounded, color: theme.colorScheme.primary),
        ),
        title: const Text('Share usage analytics'),
        subtitle: const Text('Privacy-friendly. Helps us improve VoyZa.'),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
    );
  }
}

class _IncludeCurrentInFitTile extends ConsumerWidget {
  const _IncludeCurrentInFitTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(includeCurrentInFitProvider);
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: SwitchListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        secondary:
            Icon(Icons.my_location, color: theme.colorScheme.primary, size: 22),
        title: Text(
          'Include current location in fit',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: Text(
          'When you tap the zoom-to-fit button, also frame your current location alongside your stops.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        value: value,
        onChanged: (v) => ref.read(includeCurrentInFitProvider.notifier).set(v),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Arrival radius — how close the device must be to one of today's stops
// before the map asks whether to mark it done. Drawn on the map as the
// dotted ring around the current-location dot. 10–100 m; persisted via
// [arrivalRadiusProvider].
// ---------------------------------------------------------------------------

class _ArrivalRadiusTile extends ConsumerWidget {
  const _ArrivalRadiusTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(arrivalRadiusProvider);
    final theme = Theme.of(context);
    final label = '${value.round()} m';
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.adjust_rounded,
                  color: theme.colorScheme.primary, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Arrival radius',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'When a stop comes within this distance of you, '
                      'VoyZa asks whether to mark it done. It\'s the dotted '
                      'ring around your position on the map.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                label,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: theme.colorScheme.primary,
                ),
              ),
            ],
          ),
          Slider(
            value: value,
            min: ArrivalRadiusNotifier.minRadius,
            max: ArrivalRadiusNotifier.maxRadius,
            divisions: 18,
            label: label,
            onChanged: (v) => ref.read(arrivalRadiusProvider.notifier).set(v),
          ),
        ],
      ),
    );
  }
}

/// "VoyZa 1.12.0 (56)" under About. A long press marks this device's
/// analytics as test traffic, or clears the mark: for the team's own
/// phones, which the automatic checks cannot always tell apart (see
/// TestTrafficService).
class _VersionLine extends StatefulWidget {
  const _VersionLine();

  @override
  State<_VersionLine> createState() => _VersionLineState();
}

class _VersionLineState extends State<_VersionLine> {
  String? _label;

  @override
  void initState() {
    super.initState();
    PackageInfo.fromPlatform().then((info) {
      if (mounted) {
        setState(() => _label = 'VoyZa ${info.version} (${info.buildNumber})');
      }
    }).catchError((Object _) {});
  }

  Future<void> _toggle() async {
    final service = TestTrafficService.instance;
    final on = !service.isManualTester;
    await service.setManualTester(on);
    if (!mounted) return;
    setState(() {});
    AppToast.info(
      context,
      on
          ? 'Tester mode on: this device\'s analytics are marked as test '
              'traffic.'
          : service.isInternal
              ? 'Tester mode off. This device is a test install, so its '
                  'analytics stay marked as test traffic.'
              : 'Tester mode off.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final label = _label;
    if (label == null) return const SizedBox(height: 20);
    final theme = Theme.of(context);
    final tester = TestTrafficService.instance.isInternal;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: _toggle,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Center(
          child: Text(
            tester ? '$label · test device' : label,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
      ),
    );
  }
}
