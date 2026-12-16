import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:permission_handler/permission_handler.dart' as ph;
import 'package:url_launcher/url_launcher.dart';
import 'package:voyza/screens/terms_screen.dart';
import 'package:voyza/services/review_prompt_service.dart';
import 'package:voyza/widgets/appearance_picker.dart';
import 'package:voyza/widgets/app_toast.dart';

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
import '../widgets/lines_settings.dart';
import '../widgets/social_sign_in_buttons.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = LinesPalette.of(context);
    final signedIn = ref.watch(currentUserProvider) != null;
    return Scaffold(
      backgroundColor: p.surface,
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 110),
          children: [
            // The You tab (Lines board "B · You"): the passport on top,
            // then keeping it (guests), Pro, and the settings in groups.
            const _YouHeader(),
            const SizedBox(height: 16),
            const _PassportSection(),
            const SizedBox(height: 14),
            if (!signedIn) ...[
              const _KeepTripsBox(),
              const SizedBox(height: 14),
            ],
            // The one subscription surface: free, trial or Pro, one row.
            const ProStatusRow(),

            if (signedIn) ...[
              const LinesSettingsGroup('Account'),
              _buildAccountRow(context, ref),
              // Unverified-email nudge — renders nothing when verified or
              // dismissed.
              const EmailVerifyBanner(),
              _buildInviteFriendsRow(context, ref),
              // A Google / Apple-only account has no password to change and
              // its email belongs to that provider: one line saying how it
              // signs in instead.
              if (_signInMethods(ref).hasPassword) ...[
                _buildPasswordRow(context),
                _buildEmailRow(context, ref),
              ] else
                _buildSignInMethodRow(context, ref),
              _buildSignOutRow(context, ref),
            ],

            const LinesSettingsGroup('Look and map'),
            const _AppearanceRow(),
            const _LocationTile(),
            const _ArrivalRadiusTile(),
            const _IncludeCurrentInFitTile(),

            const LinesSettingsGroup('Alerts'),
            const _NotificationTile(),
            const _CelebrationsTile(),

            const LinesSettingsGroup('Privacy'),
            // One switch today; two (usage analytics, ads measurement) in
            // builds that measure advertising.
            if (MeasurementConfig.adsMeasurement)
              const MeasurementSettingsTiles()
            else
              const _AnalyticsTile(),

            const LinesSettingsGroup('About'),
            _buildRateRow(context),
            _buildFeedbackRow(context),
            _buildTermsRow(context),
            _buildPrivacyRow(context),
            if (signedIn) _buildDeleteRow(context, ref),
            const SizedBox(height: 14),
            const _VersionLine(),
          ],
        ),
      ),
    );
  }

  /// The person: name (once the profile row arrives) or email, opening the
  /// profile.
  Widget _buildAccountRow(BuildContext context, WidgetRef ref) {
    final p = LinesPalette.of(context);
    final user = ref.watch(currentUserProvider);
    final profile = ref.watch(userProfileProvider).valueOrNull;
    final fullName = [profile?.firstName, profile?.lastName]
        .whereType<String>()
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .join(' ');
    final emailVerified = ref.watch(emailVerifiedProvider).valueOrNull == true;
    final email = user?.email ?? '';
    final sub = [
      if (fullName.isNotEmpty && email.isNotEmpty) email,
      emailVerified ? 'Verified · syncing' : 'Syncing',
    ].join(' · ');
    return LinesSettingsRow(
      key: const ValueKey('settings-account'),
      icon: Icons.person_outline_rounded,
      tile: p.day(1),
      label:
          fullName.isNotEmpty ? fullName : (email.isEmpty ? 'Account' : email),
      sub: sub,
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const ProfileScreen()),
      ),
    );
  }

  Widget _buildSignOutRow(BuildContext context, WidgetRef ref) {
    final p = LinesPalette.of(context);
    return LinesSettingsRow(
      key: const ValueKey('settings-sign-out'),
      icon: Icons.logout_rounded,
      tile: p.quiet,
      label: 'Sign out',
      onTap: () async {
        final shouldLogout = await showDialog<bool>(
          context: context,
          builder: (context) => const LogoutConfirmationDialog(),
        );

        if (shouldLogout == true) {
          // Clear cached data BEFORE signing out so the brief window
          // between auth tear-down and navigator swap doesn't re-render
          // stale trip/location data.
          ref.invalidate(sharedTripsProvider);
          ref.invalidate(userTripsProvider);
          ref.invalidate(tripProvider);

          // Kick off subscription reinit in parallel — it doesn't gate
          // navigation, so awaiting it just adds perceived sign-out
          // latency.
          ref.read(subscriptionProvider.notifier).reinitialize();

          // signOut finishes in ~100–300 ms (local clears only; network
          // cleanups fire-and-forget). The `signedOut` event triggers
          // main.dart's listener which swaps to LoginScreen.
          await ref.read(authServiceProvider).signOut();
        }
      },
    );
  }

  Widget _buildPasswordRow(BuildContext context) {
    final p = LinesPalette.of(context);
    return LinesSettingsRow(
      icon: Icons.lock_outline_rounded,
      tile: p.day(1),
      label: 'Change password',
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const SecurityScreen()),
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

  /// Security line for an account without a password (Google / Apple only).
  Widget _buildSignInMethodRow(BuildContext context, WidgetRef ref) {
    final p = LinesPalette.of(context);
    final methods = _signInMethods(ref);
    final label = methods.google && methods.apple
        ? 'Google or Apple'
        : methods.apple
            ? 'Apple'
            : 'Google';
    return LinesSettingsRow(
      icon:
          methods.apple && !methods.google ? Icons.apple : Icons.login_rounded,
      tile: p.quiet,
      label: 'Signed in with $label',
      sub: 'No password on this account',
    );
  }

  /// Change email, next to Change password.
  Widget _buildEmailRow(BuildContext context, WidgetRef ref) {
    final p = LinesPalette.of(context);
    final email = ref.watch(currentUserProvider)?.email ?? '';
    return LinesSettingsRow(
      icon: Icons.alternate_email_rounded,
      tile: p.day(1),
      label: 'Change email',
      sub: email.isEmpty ? 'Move this account to a new email' : email,
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const ChangeEmailScreen()),
      ),
    );
  }

  Widget _buildInviteFriendsRow(BuildContext context, WidgetRef ref) {
    final p = LinesPalette.of(context);
    // Mirror the referral screen's banked-months card: when the user has
    // earned months parked behind an active paid plan, this row says so
    // instead of the generic pitch.
    final monthsBanked = ref.watch(referralMonthsBankedProvider);
    final banked = monthsBanked > 0;
    return LinesSettingsRow(
      key: const ValueKey('settings-invite'),
      icon: banked ? Icons.savings_outlined : Icons.card_giftcard_rounded,
      tile: p.day(6),
      label: 'Invite friends',
      sub: banked
          ? (monthsBanked == 1
              ? '1 free month banked, starts when your plan ends'
              : '$monthsBanked free months banked, start when your plan ends')
          : 'Give a month of Pro, get a month free',
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (context) => const ReferralScreen()),
      ),
    );
  }

  Widget _buildTermsRow(BuildContext context) {
    final p = LinesPalette.of(context);
    return LinesSettingsRow(
      icon: Icons.description_outlined,
      tile: p.quiet,
      label: 'Terms',
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (context) => const TermsScreen()),
      ),
    );
  }

  Widget _buildPrivacyRow(BuildContext context) {
    final p = LinesPalette.of(context);
    return LinesSettingsRow(
      icon: Icons.lock_outline_rounded,
      tile: p.quiet,
      label: 'Privacy policy',
      onTap: () async {
        final uri = Uri.parse('https://voyza.xtremon.com/privacy');
        if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
          if (context.mounted) {
            AppToast.error(context, 'Could not open the privacy policy.');
          }
        }
      },
    );
  }

  Widget _buildRateRow(BuildContext context) {
    final p = LinesPalette.of(context);
    return LinesSettingsRow(
      icon: Icons.star_outline_rounded,
      tile: p.day(3),
      label: 'Rate VoyZa',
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
    );
  }

  Widget _buildFeedbackRow(BuildContext context) {
    final p = LinesPalette.of(context);
    return LinesSettingsRow(
      icon: Icons.mail_outline_rounded,
      tile: p.day(5),
      label: 'Send feedback',
      sub: 'Report a bug or suggest a feature',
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
    );
  }

  /// Delete account: the last row, in red, behind the confirm dialog.
  Widget _buildDeleteRow(BuildContext context, WidgetRef ref) {
    final p = LinesPalette.of(context);
    return LinesSettingsRow(
      key: const ValueKey('settings-delete-account'),
      icon: Icons.delete_outline_rounded,
      tile: p.error,
      label: 'Delete account',
      labelColor: p.error,
      sub: 'Your account and all its data, for good',
      onTap: () => _showDeleteAccountDialog(context, ref),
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
    final p = LinesPalette.of(context);
    return LinesSettingsRow(
      key: const ValueKey('settings-location'),
      icon: _enabled ? Icons.location_on_outlined : Icons.location_off_outlined,
      tile: p.day(2),
      label: 'Location',
      sub: 'For the map and Nearby',
      trailing: LinesSettingsValue(_enabled ? 'Allowed' : 'Off'),
      // Allowed: the system settings (it cannot be revoked from here).
      // Off: the system question, or the settings once refused for good.
      onTap: _loading ? null : () => _onToggle(!_enabled),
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
    final p = LinesPalette.of(context);
    return LinesSettingsRow(
      key: const ValueKey('settings-notifications'),
      icon: _enabled
          ? Icons.notifications_none_rounded
          : Icons.notifications_off_outlined,
      tile: p.day(0),
      label: 'Notifications',
      sub: 'Invites and trip activity',
      trailing: Switch(
        value: _enabled,
        onChanged: _loading ? null : _onToggle,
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
              child: Text('YOU', style: LinesType.title(lines.ink, size: 46)),
            ),
            if (name != null && name.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(name.trim(),
                    style: LinesType.body(lines.ink,
                        size: 15, weight: FontWeight.w600)),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Container(height: 3, color: lines.actionLine),
      ],
    );
  }
}

/// The passport; for guests, a line saying an account keeps it.
class _PassportSection extends ConsumerWidget {
  const _PassportSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PassportCard(
      passport: ref.watch(passportProvider),
      isPro: ref.watch(isProProvider),
      onThisPhone: ref.watch(currentUserProvider) == null,
    );
  }
}

/// Signed out: the trips and the passport live only on this phone. An
/// account keeps them (Lines board "B · You").
class _KeepTripsBox extends StatelessWidget {
  const _KeepTripsBox();

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    void open(Widget screen) =>
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
    TextStyle link(Color c) =>
        LinesType.body(c, size: 15, weight: FontWeight.w600)
            .copyWith(decoration: TextDecoration.underline, decorationColor: c);
    return Container(
      key: const ValueKey('settings-keep-trips'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: p.pale,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('NOT SIGNED IN',
              style: LinesType.eyebrow(p.actionText, size: 12)),
          const SizedBox(height: 6),
          Text('KEEP YOUR TRIPS SAFE', style: LinesType.title(p.ink, size: 28)),
          const SizedBox(height: 8),
          Text(
            'Your trips and your passport live only on this phone. An '
            'account keeps them if you lose or change it, and lets friends '
            'plan with you.',
            style: LinesType.body(p.quiet, size: 15),
          ),
          const SizedBox(height: 14),
          if (SocialSignInButtons.anyAvailable)
            SocialSignInButtons(
              source: 'settings',
              // Signed in: this tab redraws as the account's own.
              onSignedIn: (_) {},
            )
          else
            SizedBox(
              height: 50,
              child: ElevatedButton(
                onPressed: () => open(const SignupScreen()),
                child: Text('CREATE ACCOUNT',
                    style: LinesType.button(p.onAction, size: 17)),
              ),
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              if (SocialSignInButtons.anyAvailable)
                InkWell(
                  key: const ValueKey('keep-trips-email'),
                  onTap: () => open(const SignupScreen()),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text('Use email instead', style: link(p.actionText)),
                  ),
                ),
              const Spacer(),
              InkWell(
                key: const ValueKey('keep-trips-sign-in'),
                onTap: () => open(const LoginScreen()),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text('I have an account', style: link(p.ink)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Appearance: Light / Dark / as the phone is (step 9a), the small switch
/// at the end of its row.
class _AppearanceRow extends StatelessWidget {
  const _AppearanceRow();

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return LinesSettingsRow(
      icon: Icons.dark_mode_outlined,
      tile: p.day(4),
      label: 'Appearance',
      trailing: const AppearancePicker(compact: true),
    );
  }
}

/// Celebrations on or off (the stamp on a stop, the trip-ready moment).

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
    final p = LinesPalette.of(context);
    return LinesSettingsRow(
      icon: Icons.auto_awesome_outlined,
      tile: p.day(7),
      label: 'Celebrations',
      sub: 'The stamp on a stop, the trip-ready moment',
      trailing: Switch(
        key: const ValueKey('celebrations-switch'),
        value: _on ?? true,
        onChanged: _on == null
            ? null
            : (v) async {
                setState(() => _on = v);
                AnalyticsService.instance.celebrationsSwitched(v);
                await CelebrationsPrefs.setOn(v);
              },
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
    final p = LinesPalette.of(context);
    return LinesSettingsRow(
      icon: Icons.insights_rounded,
      tile: p.day(1),
      label: 'Share usage analytics',
      sub: 'Privacy-friendly. Helps us improve VoyZa.',
      trailing: Switch(
        value: _enabled ?? false,
        onChanged: _enabled == null
            ? null
            : (v) async {
                setState(() => _enabled = v);
                await AnalyticsConsentService.instance.setConsent(v);
              },
      ),
    );
  }
}

class _IncludeCurrentInFitTile extends ConsumerWidget {
  const _IncludeCurrentInFitTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = LinesPalette.of(context);
    final value = ref.watch(includeCurrentInFitProvider);
    return LinesSettingsRow(
      icon: Icons.fit_screen_outlined,
      tile: p.day(3),
      label: 'Fit includes me',
      sub: 'Fit on the map frames your spot with your stops',
      trailing: Switch(
        value: value,
        onChanged: (v) => ref.read(includeCurrentInFitProvider.notifier).set(v),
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
    final p = LinesPalette.of(context);
    final value = ref.watch(arrivalRadiusProvider);
    return LinesSettingsRow(
      key: const ValueKey('settings-arrival-radius'),
      icon: Icons.adjust_rounded,
      tile: p.day(5),
      label: 'Arrival radius',
      sub: 'How close counts as there',
      trailing: LinesSettingsValue('${value.round()} m'),
      onTap: () => showModalBottomSheet<void>(
        context: context,
        backgroundColor: p.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
        ),
        builder: (_) => const _ArrivalRadiusSheet(),
      ),
    );
  }
}

/// The arrival radius slider, in a small sheet.
class _ArrivalRadiusSheet extends ConsumerWidget {
  const _ArrivalRadiusSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = LinesPalette.of(context);
    final value = ref.watch(arrivalRadiusProvider);
    final label = '${value.round()} m';
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Text('ARRIVAL RADIUS',
                      style: LinesType.title(p.ink, size: 30)),
                ),
                Text(label, style: LinesType.title(p.actionText, size: 30)),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'When a stop comes within this distance of you, VoyZa asks '
              'whether to mark it done. It\'s the dotted ring around your '
              'position on the map.',
              style: LinesType.body(p.quiet, size: 14),
            ),
            const SizedBox(height: 8),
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
    final p = LinesPalette.of(context);
    final tester = TestTrafficService.instance.isInternal;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: _toggle,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Center(
          child: Text(
            tester ? '$label · test device' : label,
            style: LinesType.body(p.quiet, size: 13),
          ),
        ),
      ),
    );
  }
}
