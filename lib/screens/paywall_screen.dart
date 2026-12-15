import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:intl/intl.dart';
import 'dart:io';
import '../providers/subscription_provider.dart';
import '../providers/trial_offer_provider.dart';
import '../providers/user_trip_provider.dart';
import '../services/analytics_service.dart';
import '../providers/location_provider.dart';
import '../services/abuse_check_device_id.dart';
import '../services/revenuecat_service.dart';
import '../services/referral_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/subscription_limit_service.dart';
import '../services/supabase_service.dart';
import '../utils/plan_pricing.dart';
import '../widgets/app_toast.dart';
import '../widgets/referral_prompt.dart';
import '../widgets/sign_up_required_sheet.dart';
import '../repositories/user_profile_repository.dart';
import 'package:voyza/widgets/rotating_globe_background.dart';

/// Reasons the paywall might be shown — drives the headline copy.
enum PaywallTrigger {
  trialExpired,
  upgradePrompt,

  /// Adding a place past the free plan's 5 (see [SubscriptionLimitService]).
  placeLimit,

  /// Applying an Auto-plan proposal (the preview is free; Apply is Pro).
  autoPlan,

  /// Shown once, a moment after a free user's first Optimize: they have
  /// just seen a planned day, so Pro is framed as planning the whole trip
  /// that way. They can close it and keep going.
  firstOptimize;

  /// The name analytics uses for this trigger (matches paywall_viewed).
  String get analyticsSource => switch (this) {
        PaywallTrigger.trialExpired => 'trial_expired',
        PaywallTrigger.upgradePrompt => 'upgrade',
        PaywallTrigger.placeLimit => 'place_limit',
        PaywallTrigger.autoPlan => 'auto_plan',
        PaywallTrigger.firstOptimize => 'first_optimize',
      };
}

/// True while a paywall route is on the Navigator stack. Lets app-level
/// chrome (e.g. the trial countdown banner mounted above the Navigator)
/// hide itself so it can't be tapped to push a duplicate paywall.
final paywallVisibleProvider = StateProvider<bool>((_) => false);

/// Paywall screen that displays subscription options using RevenueCat Paywall UI
class PaywallScreen extends ConsumerStatefulWidget {
  /// What triggered this paywall presentation. Drives the headline copy so
  /// users coming from an expired trial see "Your free trial has ended"
  /// instead of the generic upsell.
  final PaywallTrigger trigger;

  const PaywallScreen({
    super.key,
    this.trigger = PaywallTrigger.upgradePrompt,
  });

  @override
  ConsumerState<PaywallScreen> createState() => _PaywallScreenState();
}

class _PaywallScreenState extends ConsumerState<PaywallScreen> {
  bool _isLoading = false;
  Package? _selectedPackage;

  // Analytics: how this paywall ended.
  final _openedAt = DateTime.now();
  bool _bought = false;
  String get _source => widget.trigger.analyticsSource;

  // ── Referral-at-paywall ──────────────────────────────────────────────
  // A code saved at sign-up that never got redeemed surfaces as a banner;
  // anyone else can open a small entry field. A successful redemption
  // replaces the subscribe CTA with the promo-applied card.
  String? _pendingReferralCode;
  bool _showCodeField = false;
  bool _redeemingCode = false;
  DateTime? _promoExpiresAt;
  final _codeController = TextEditingController();

  bool get _signedIn =>
      SupabaseService.instance.client.auth.currentSession != null;

  @override
  void initState() {
    super.initState();
    AnalyticsService.instance.enter('paywall');
    _loadPendingReferralCode();
  }

  @override
  void dispose() {
    if (!_bought) {
      AnalyticsService.instance.paywallClosed(
          _source, DateTime.now().difference(_openedAt).inSeconds);
    }
    AnalyticsService.instance.leave('paywall');
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _loadPendingReferralCode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final code = prefs.getString('pending_referral_code');
      if (mounted && code != null && code.isNotEmpty) {
        setState(() => _pendingReferralCode = code);
      }
    } catch (_) {}
  }

  Future<void> _applyReferralCode(String rawCode) async {
    final code = rawCode.trim().toUpperCase();
    if (code.isEmpty || _redeemingCode) return;
    // Belt-and-braces: the redeem UI is hidden for guests, but if this is
    // ever reached without a session, route to auth instead of failing
    // with a misleading "check your connection" toast.
    if (!_signedIn) {
      showSignUpRequiredSheet(
        context,
        icon: Icons.redeem_rounded,
        title: 'Sign in to redeem your code',
        message: 'Referral codes attach to an account. Signing in redeems '
            'yours automatically — 30 days of Pro, no payment.',
      );
      return;
    }
    setState(() => _redeemingCode = true);
    try {
      final result = await ReferralService.instance.redeemCode(code);
      if (!mounted) return;
      switch (result) {
        case RedeemResult.redeemed:
          await ReferralService.instance.clearPendingCode();
          // Flip isPro so the rest of the app (and this screen) sees the
          // promotional entitlement immediately.
          await ref.read(subscriptionProvider.notifier).reinitialize();
          DateTime? expires;
          try {
            final info = await RevenueCatService().getCustomerInfo();
            final raw = info.entitlements.active['premium']?.expirationDate;
            if (raw != null) expires = DateTime.tryParse(raw)?.toLocal();
          } catch (_) {}
          if (!mounted) return;
          setState(() {
            _promoExpiresAt =
                expires ?? DateTime.now().add(const Duration(days: 30));
            _pendingReferralCode = null;
            _showCodeField = false;
          });
        case RedeemResult.alreadyRedeemed:
          await ReferralService.instance.clearPendingCode();
          if (mounted) {
            setState(() => _pendingReferralCode = null);
            AppToast.info(context,
                'A referral code was already redeemed on this account.');
          }
        case RedeemResult.invalidCode:
          AppToast.error(
              context, "That code doesn't look right — double-check it.");
        case RedeemResult.selfReferral:
          AppToast.error(context, "You can't redeem your own code.");
        case RedeemResult.windowExpired:
          await ReferralService.instance.clearPendingCode();
          if (mounted) {
            setState(() => _pendingReferralCode = null);
            AppToast.error(
                context, "This code's redemption window has passed.");
          }
        case RedeemResult.rateLimited:
          AppToast.error(
              context, 'Too many attempts — try again in a few minutes.');
        case RedeemResult.transientFailure:
          AppToast.error(context,
              'Could not apply the code. Check your connection and try again.');
      }
    } finally {
      if (mounted) setState(() => _redeemingCode = false);
    }
  }

  /// One-shot diagnostic so we can verify whether the App Store / Play Store
  /// intro offer is reaching the app. Look for `[Paywall diag]` in logs.
  bool _loggedDiag = false;
  void _logIntroOfferDiagnostic() {
    if (_loggedDiag) return;
    final monthly = ref.read(monthlyPackageProvider).asData?.value;
    final yearly = ref.read(yearlyPackageProvider).asData?.value;
    final weekly = ref.read(weeklyPackageProvider).asData?.value;
    final lifetime = ref.read(lifetimePackageProvider).asData?.value;
    if (monthly == null &&
        yearly == null &&
        weekly == null &&
        lifetime == null) {
      return; // not loaded yet
    }
    _loggedDiag = true;
    void dump(String label, Package? p) {
      if (p == null) {
        debugPrint('[Paywall diag] $label: <not in offering>');
        return;
      }
      final sp = p.storeProduct;
      final intro = sp.introductoryPrice;
      // Android surfaces the trial via the default subscription option's free
      // phase, not introductoryPrice — log both so we can see which store path
      // is delivering the offer.
      final free = sp.defaultOption?.freePhase;
      final optCount = sp.subscriptionOptions?.length ?? 0;
      debugPrint(
        '[Paywall diag] $label: id=${sp.identifier} '
        'price=${sp.priceString} '
        'introductoryPrice=${intro == null ? "null (iOS-only)" : "${intro.priceString} for ${intro.periodNumberOfUnits} ${intro.periodUnit.name}"} '
        'androidFreePhase=${free == null ? "null" : free.billingPeriod?.iso8601 ?? "present"} '
        'subscriptionOptions=$optCount',
      );
    }

    dump('monthly', monthly);
    dump('yearly', yearly);
    dump('weekly', weekly);
    dump('lifetime', lifetime);
    final info = ref.read(subscriptionProvider).customerInfo;
    final ent = info?.entitlements.all[RevenueCatConfig.entitlementVoyZaPro];
    debugPrint(
      '[Paywall diag] entitlement: active=${ent?.isActive} '
      'periodType=${ent?.periodType} expires=${ent?.expirationDate}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final subscriptionState = ref.watch(subscriptionProvider);
    final theme = Theme.of(context);
    _logIntroOfferDiagnostic();

    return Stack(
      children: [
        // Ambient rotating globe behind the paywall (same treatment as the
        // home / settings / trip-details surfaces).
        Positioned.fill(
          child: ColoredBox(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: const RotatingGlobeBackground(),
          ),
        ),
        Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            title: const Text('VoyZa Pro'),
            leading: IconButton(
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
          body: _isLoading || subscriptionState.isLoading
              ? const Center(child: CircularProgressIndicator())
              : SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.all(24.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Hero section
                        _buildHeroSection(context),

                        // Trial-expired value recap — reminds the user what they've
                        // already built so subscribing feels like "keep my work,"
                        // not an abstract upsell. Renders nothing for first-time /
                        // trial-eligible users or when there's nothing to recap.
                        _buildTrialValueRecap(context),

                        // A sign-up referral code that never got redeemed —
                        // the user may not need to pay at all; say so before
                        // showing them prices.
                        _buildPendingCodeBanner(context),
                        const SizedBox(height: 32),

                        // Features list
                        _buildFeaturesList(context),
                        const SizedBox(height: 32),

                        if (_promoExpiresAt == null) ...[
                          // Subscription options
                          _buildSubscriptionOptions(context),
                          const SizedBox(height: 24),

                          // Subscribe button
                          _buildSubscribeButton(context),
                          const SizedBox(height: 12),

                          // Reassurance microcopy — reduces trial-start friction.
                          _buildReassuranceLine(context),
                          const SizedBox(height: 8),
                        ] else
                          // Code redeemed on this visit: the CTA becomes
                          // "use your free month", not "start paying".
                          _buildPromoAppliedCard(context),

                        // Restore purchases button
                        _buildRestoreButton(context),
                        // Manual code entry for everyone else — small, out of
                        // the purchase path.
                        _buildHaveCodeEntry(context),
                        const SizedBox(height: 16),

                        // Terms and privacy
                        _buildLegalLinks(context),

                        // Error message if any
                        if (subscriptionState.errorMessage != null) ...[
                          const SizedBox(height: 16),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.errorContainer,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              subscriptionState.errorMessage!,
                              style: TextStyle(
                                color: theme.colorScheme.onErrorContainer,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildHeroSection(BuildContext context) {
    final theme = Theme.of(context);
    // Actual trial length from the store products (e.g. "7 days") — never
    // hardcoded, so a store-side trial change can't make this copy lie.
    // Null when no eligible FREE trial exists (none configured, already
    // used, or the intro offer is a paid one).
    final trialPhrase = _eligibleTrialPhrase();
    // Which plan carries that trial ("Yearly"): the headline names it, so
    // nobody picks another plan expecting free days.
    final trialPlan = _eligibleTrialPlan();
    final hasUsedTrialBefore = _anyPackageHasIntroOfferButIneligible();
    final isTrialExpired = widget.trigger == PaywallTrigger.trialExpired;
    final isPlaceLimit = widget.trigger == PaywallTrigger.placeLimit;

    final isAutoPlan = widget.trigger == PaywallTrigger.autoPlan;
    final isFirstOptimize = widget.trigger == PaywallTrigger.firstOptimize;

    final String headline;
    final String subheadline;
    final IconData heroIcon;
    if (isAutoPlan) {
      // They've SEEN their plan — the preview is the pitch; frame Pro as
      // the one tap that makes it real.
      headline = 'Let VoyZa plan your days';
      subheadline = trialPhrase != null
          ? 'Your plan is ready — apply it with Pro, free for $trialPhrase '
              'on the $trialPlan plan.'
          : 'Your plan is ready — apply it and every day falls into place.';
      heroIcon = Icons.auto_awesome_rounded;
    } else if (isPlaceLimit) {
      // They tapped Add past the free places: frame Pro around finishing
      // the trip they came for.
      headline = 'Add more places with VoyZa Pro';
      subheadline = trialPhrase != null
          ? 'The free plan holds 5 places. Pro saves every stop and routes '
              'your days — free for $trialPhrase on the $trialPlan plan.'
          : 'The free plan holds 5 places. Pro saves every stop and routes '
              'your days.';
      heroIcon = Icons.add_location_alt_rounded;
    } else if (isFirstOptimize) {
      // They have just watched Optimize plan a day.
      headline = 'Plan your whole trip like this';
      subheadline = trialPhrase != null
          ? 'Pro adds every stop and Auto-plan spreads them across your '
              'days — free for $trialPhrase on the $trialPlan plan.'
          : 'Pro adds every stop and Auto-plan spreads them across your days.';
      heroIcon = Icons.route_rounded;
    } else if (isTrialExpired || hasUsedTrialBefore) {
      headline = 'Your free trial has ended';
      subheadline =
          'Go Pro to keep adding places, apply Auto-plan and copy shared trips.';
      heroIcon = Icons.lock_clock;
    } else if (trialPhrase != null) {
      headline = 'Try VoyZa Pro free for $trialPhrase';
      subheadline =
          'The free trial comes with the $trialPlan plan. Cancel anytime in your store account.';
      heroIcon = Icons.card_giftcard;
    } else {
      headline = 'Upgrade to VoyZa Pro';
      subheadline =
          'Unlock all premium features and take your trip planning to the next level';
      heroIcon = Icons.star_rounded;
    }

    return Column(
      children: [
        Container(
          width: 100,
          height: 100,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                theme.colorScheme.primary,
                theme.colorScheme.secondary,
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Icon(
            heroIcon,
            size: 56,
            color: Theme.of(context).colorScheme.onPrimary,
          ),
        ),
        const SizedBox(height: 24),
        Text(
          headline,
          style: theme.textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.bold,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          subheadline,
          style: theme.textTheme.bodyLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }

  /// On a trial-expired (or trial-already-used) paywall, recap the value the
  /// user has already created so the decision is framed as "keep what you
  /// built," not an abstract upsell. Returns an empty box for first-time /
  /// trial-eligible users, or when there's nothing meaningful to recap.
  Widget _buildTrialValueRecap(BuildContext context) {
    final theme = Theme.of(context);
    final isTrialExpired = widget.trigger == PaywallTrigger.trialExpired;
    final hasUsedTrialBefore = _anyPackageHasIntroOfferButIneligible();
    if (!isTrialExpired && !hasUsedTrialBefore) return const SizedBox.shrink();

    final tripCount = ref.watch(userTripsProvider).asData?.value.length ?? 0;
    final placeCount =
        ref.watch(savedLocationsProvider).asData?.value.length ?? 0;
    if (tripCount == 0 && placeCount == 0) return const SizedBox.shrink();

    final parts = <String>[];
    if (tripCount > 0) {
      parts.add('$tripCount ${tripCount == 1 ? 'trip' : 'trips'}');
    }
    if (placeCount > 0) {
      parts.add('$placeCount ${placeCount == 1 ? 'place' : 'places'}');
    }
    final summary = parts.join(' and ');

    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: theme.colorScheme.primaryContainer.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: theme.colorScheme.primary.withValues(alpha: 0.3),
          ),
        ),
        child: Row(
          children: [
            Icon(Icons.luggage_rounded, color: theme.colorScheme.primary),
            const SizedBox(width: 12),
            Expanded(
              child: RichText(
                text: TextSpan(
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurface,
                  ),
                  children: [
                    const TextSpan(text: "You've already planned "),
                    TextSpan(
                      text: summary,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const TextSpan(
                      text: '. Go Pro to keep adding places.',
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The Android (Play new-model) free-trial phase for a package, if present.
  /// Android exposes trials via the default subscription option's `freePhase`,
  /// NOT `introductoryPrice` (which is iOS-only and always null on Android).
  PricingPhase? _androidFreePhase(Package? package) {
    return package?.storeProduct.defaultOption?.freePhase;
  }

  /// Whether [package] carries a FREE introductory period at all — iOS: a
  /// zero-price intro offer; Android: a free phase on the default option.
  bool _packageHasFreeIntro(Package package) {
    if (Platform.isAndroid) return _androidFreePhase(package) != null;
    final intro = package.storeProduct.introductoryPrice;
    return intro != null && intro.price == 0;
  }

  /// The trial decision for [package] — see [decideTrialOffer]. Pending
  /// until StoreKit AND the app's own sources (RevenueCat history, our
  /// database, this device) have answered; "used" the moment any of them
  /// says so. The paywall never promises a trial it is not sure of.
  TrialOffer _trialOfferFor(Package? package) {
    if (package == null) return TrialOffer.used;
    final storeAsync = ref.watch(introEligibilityProvider);
    final IntroEligibilityStatus? storeStatus = storeAsync.hasError
        ? IntroEligibilityStatus.introEligibilityStatusUnknown
        : storeAsync.asData?.value[package.storeProduct.identifier] ??
            // Loaded with no entry for this product = the store had no
            // answer (Android, or no subscription-group info on iOS).
            (storeAsync.hasValue
                ? IntroEligibilityStatus.introEligibilityStatusUnknown
                : null);
    final usedAsync = ref.watch(trialUsedProvider);
    final bool? usedElsewhere =
        usedAsync.hasError ? false : usedAsync.asData?.value;
    return decideTrialOffer(
      hasFreeIntro: _packageHasFreeIntro(package),
      storeStatus: storeStatus,
      usedElsewhere: usedElsewhere,
    );
  }

  /// True when this device can still claim the free trial for [package].
  bool _packageHasEligibleTrial(Package? package) =>
      _trialOfferFor(package) == TrialOffer.available;

  /// The subscription packages the paywall can sell, in display priority
  /// order (the preselected annual first). Lifetime is deliberately absent —
  /// a one-time purchase has no trial semantics.
  List<Package> _subscriptionPackages() => [
        ref.watch(yearlyPackageProvider).asData?.value,
        ref.watch(monthlyPackageProvider).asData?.value,
        ref.watch(weeklyPackageProvider).asData?.value,
      ].whereType<Package>().toList();

  /// Trial length phrase (e.g. "7 days") from the first plan with an
  /// eligible FREE trial, for headline copy. Null when nothing free is
  /// claimable — including paid intro offers, which must never be
  /// advertised as "free".
  String? _eligibleTrialPhrase() {
    for (final p in _subscriptionPackages()) {
      final label = _trialLabelFor(p); // e.g. "7 days free"
      if (label != null && label.endsWith(' free')) {
        return label.substring(0, label.length - ' free'.length);
      }
    }
    return null;
  }

  /// Display name of the plan that carries the eligible free trial (in the
  /// same priority order as [_eligibleTrialPhrase]); 'Yearly' when unknown,
  /// since that is where the stores put it.
  String _eligibleTrialPlan() {
    for (final p in _subscriptionPackages()) {
      final label = _trialLabelFor(p);
      if (label != null && label.endsWith(' free')) {
        return switch (p.packageType) {
          PackageType.monthly => 'Monthly',
          PackageType.weekly => 'Trip Pass',
          _ => 'Yearly',
        };
      }
    }
    return 'Yearly';
  }

  /// True when the plans do carry a free trial but this person or device
  /// has already had it — every free plan decides "used" while at least
  /// one of them is settled, not merely pending. Swaps the hero to "trial
  /// has ended" copy so no benefit is dangled that cannot be claimed.
  bool _anyPackageHasIntroOfferButIneligible() {
    final withFree = _subscriptionPackages().where(_packageHasFreeIntro);
    if (withFree.isEmpty) return false;
    final offers = withFree.map(_trialOfferFor).toList();
    return offers.every((o) => o == TrialOffer.used) &&
        !offers.contains(TrialOffer.pending);
  }

  /// Human-readable label for an intro offer, e.g. "3 days free".
  /// Falls back to the store-provided priceString for paid intro offers.
  String _introOfferLabel(IntroductoryPrice intro) {
    final isFree = intro.price == 0;
    final unit = intro.periodUnit;
    final count = intro.periodNumberOfUnits;
    if (!isFree)
      return '${intro.priceString} for ${count > 1 ? '$count ' : ''}${unit.name}${count > 1 ? 's' : ''}';
    final unitLabel = switch (unit) {
      PeriodUnit.day => count == 1 ? 'day' : 'days',
      PeriodUnit.week => count == 1 ? 'week' : 'weeks',
      PeriodUnit.month => count == 1 ? 'month' : 'months',
      PeriodUnit.year => count == 1 ? 'year' : 'years',
      _ => 'days',
    };
    return '$count $unitLabel free';
  }

  /// Human-readable label for an Android free-trial phase, e.g. "3 days free".
  String _androidTrialLabel(PricingPhase free) {
    final period = free.billingPeriod;
    if (period == null) return 'Free trial';
    final count = period.value;
    final unitLabel = switch (period.unit) {
      PeriodUnit.day => count == 1 ? 'day' : 'days',
      PeriodUnit.week => count == 1 ? 'week' : 'weeks',
      PeriodUnit.month => count == 1 ? 'month' : 'months',
      PeriodUnit.year => count == 1 ? 'year' : 'years',
      _ => 'days',
    };
    return '$count $unitLabel free';
  }

  /// Cross-platform "X days free" trial label for a package, or null when the
  /// package has no eligible trial. iOS reads `introductoryPrice`; Android
  /// reads the subscription option's free phase.
  String? _trialLabelFor(Package package) {
    if (!_packageHasEligibleTrial(package)) return null;
    if (Platform.isAndroid) {
      final free = _androidFreePhase(package);
      return free != null ? _androidTrialLabel(free) : null;
    }
    final intro = package.storeProduct.introductoryPrice;
    return intro != null ? _introOfferLabel(intro) : null;
  }

  Widget _buildFeaturesList(BuildContext context) {
    final theme = Theme.of(context);

    // What Pro actually unlocks (2026-11-29): places past the free 5,
    // applying an Auto-plan proposal, and more than one copy of a shared
    // trip.
    // Optimization, multi-day itineraries, collaboration, sync and trip
    // creation are free for everyone, so they are not listed here (listing
    // them as Pro was misleading, and an App Store 2.3.1 risk).
    final features = [
      (
        'Unlimited places',
        Icons.add_location_alt_rounded,
        'The free plan holds 5 — Pro adds as many as your trip needs',
      ),
      (
        'Auto-plan your days',
        Icons.auto_awesome_rounded,
        'Apply a day-by-day plan across the whole trip in one tap',
      ),
      (
        'Copy any shared trip',
        Icons.copy_all_rounded,
        'The free plan includes one copy — Pro removes the limit',
      ),
      (
        'Back an independent travel app',
        Icons.favorite_rounded,
        'Pro keeps VoyZa growing — new features land here first',
      ),
    ];

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Pro Features',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 16),
          ...features.map((feature) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        feature.$2,
                        size: 20,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            feature.$1,
                            style: theme.textTheme.bodyLarge,
                          ),
                          Text(
                            feature.$3,
                            style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.check_circle,
                      size: 20,
                      color: theme.colorScheme.primary,
                    ),
                  ],
                ),
              )),
          const SizedBox(height: 4),
          Text(
            'Route optimization, multi-day itineraries, collaboration and '
            'cross-device sync are free for everyone.',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _buildSubscriptionOptions(BuildContext context) {
    final monthlyPackageAsync = ref.watch(monthlyPackageProvider);
    final yearlyPackageAsync = ref.watch(yearlyPackageProvider);
    final weeklyPackageAsync = ref.watch(weeklyPackageProvider);
    final lifetimePackageAsync = ref.watch(lifetimePackageProvider);

    // Auto-select yearly package if nothing is selected
    yearlyPackageAsync.whenData((package) {
      if (package != null && _selectedPackage == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _selectedPackage == null) {
            setState(() {
              _selectedPackage = package;
            });
          }
        });
      }
    });

    // One slot per plan. A plan the offering doesn't carry renders nothing,
    // so this screen works unchanged before/after the store gains the
    // weekly Trip Pass and lifetime products.
    Widget slot(AsyncValue<Package?> async, Widget Function(Package) build) =>
        async.when(
          data: (package) => package != null
              ? Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: build(package),
                )
              : const SizedBox.shrink(),
          loading: () => Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _buildLoadingCard(),
          ),
          error: (_, __) => const SizedBox.shrink(),
        );

    return Column(
      children: [
        // Yearly — the anchor, preselected, carries the trial.
        slot(
          yearlyPackageAsync,
          (package) => _buildPackageCard(
            context,
            package: package,
            isRecommended: true,
            title: 'Yearly',
            subtitle: _yearlySavingsLabel(
              monthlyPackageAsync.asData?.value,
              weeklyPackageAsync.asData?.value,
              package,
            ),
          ),
        ),
        // Weekly "Trip Pass" — the episodic-traveler plan: one week of Pro
        // sized to a single trip.
        slot(
          weeklyPackageAsync,
          (package) => _buildPackageCard(
            context,
            package: package,
            isRecommended: false,
            title: 'Trip Pass',
            subtitle: '1 week of Pro — perfect for a single trip',
          ),
        ),
        // Monthly — the flexible middle option.
        slot(
          monthlyPackageAsync,
          (package) => _buildPackageCard(
            context,
            package: package,
            isRecommended: false,
            title: 'Monthly',
            subtitle: 'Flexible billing',
          ),
        ),
        // Lifetime — one-time purchase, always last (the "never subscribe"
        // escape hatch).
        slot(
          lifetimePackageAsync,
          (package) => _buildPackageCard(
            context,
            package: package,
            isRecommended: false,
            title: 'Lifetime',
            subtitle: 'Pay once, keep Pro forever',
          ),
        ),
      ],
    );
  }

  /// Computes the real annual saving vs the cheapest shorter plan on offer
  /// (12 × monthly or 52 × weekly), from the live store prices — never
  /// hardcoded (which drifts when prices change and risks a
  /// misleading-pricing rejection). Falls back to "Best value" when no
  /// baseline exists or the annual plan isn't actually cheaper.
  String _yearlySavingsLabel(
      Package? monthly, Package? weekly, Package yearly) {
    final pct = annualSavingsPercent(
      annualPrice: yearly.storeProduct.price,
      monthlyPrice: monthly?.storeProduct.price,
      weeklyPrice: weekly?.storeProduct.price,
    );
    if (pct == null) return 'Best value';
    return 'Best value · Save $pct%';
  }

  /// Small-unit price anchor for the annual package: per WEEK when the
  /// offering also sells the weekly Trip Pass (so the yearly card undercuts
  /// its headline price directly), per month otherwise. Null when it can't
  /// be computed safely.
  String? _annualAnchorLine(Package package) {
    if (package.packageType != PackageType.annual) return null;
    final price = package.storeProduct.price;
    final code = package.storeProduct.currencyCode;
    final hasWeekly = ref.watch(weeklyPackageProvider).asData?.value != null;
    if (hasWeekly) {
      final perWeek = perWeekOfAnnual(annualPrice: price, currencyCode: code);
      return perWeek == null ? null : 'Just $perWeek/week, billed annually';
    }
    final perMonth = perMonthOfAnnual(annualPrice: price, currencyCode: code);
    return perMonth == null ? null : 'Just $perMonth/mo, billed annually';
  }

  Widget _buildPackageCard(
    BuildContext context, {
    required Package package,
    required bool isRecommended,
    required String title,
    required String subtitle,
  }) {
    final theme = Theme.of(context);
    final priceString = package.storeProduct.priceString;
    final period = switch (package.packageType) {
      PackageType.annual => '/year',
      PackageType.weekly => '/week',
      PackageType.lifetime => 'one-time',
      _ => '/month',
    };
    final isSelected = _selectedPackage?.identifier == package.identifier;
    // Cross-platform trial label (iOS introductoryPrice / Android free phase),
    // null when there's no eligible trial — so we never dangle "3 days free"
    // at a user who can't actually claim it.
    final trialLabel = _trialLabelFor(package);
    final effectiveSubtitle =
        trialLabel != null ? '$trialLabel, then $priceString$period' : subtitle;
    final anchorLine = _annualAnchorLine(package);

    return GestureDetector(
      onTap: () {
        if (_selectedPackage?.identifier != package.identifier) {
          AnalyticsService.instance
              .planSelected(_source, package.storeProduct.identifier);
        }
        setState(() {
          _selectedPackage = package;
        });
      },
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: isSelected
              ? theme.colorScheme.primaryContainer
              : (isRecommended
                  ? theme.colorScheme.primaryContainer.withValues(alpha: 0.3)
                  // Translucent so the ambient globe shows through.
                  : theme.colorScheme.surfaceContainerHighest
                      .withValues(alpha: 0.55)),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected
                ? theme.colorScheme.primary
                : (isRecommended
                    ? theme.colorScheme.primary.withValues(alpha: 0.5)
                    : theme.colorScheme.outline.withValues(alpha: 0.3)),
            width: isSelected ? 2 : (isRecommended ? 2 : 1),
          ),
        ),
        child: Row(
          children: [
            // Selection indicator
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: isSelected
                      ? theme.colorScheme.primary
                      : theme.colorScheme.outline,
                  width: 2,
                ),
                color:
                    isSelected ? theme.colorScheme.primary : Colors.transparent,
              ),
              child: isSelected
                  ? Icon(
                      Icons.check,
                      size: 16,
                      color: theme.colorScheme.onPrimary,
                    )
                  : null,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (isRecommended) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primary,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            'BEST VALUE',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onPrimary,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    effectiveSubtitle,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (anchorLine != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      anchorLine,
                      style: theme.textTheme.labelSmall?.copyWith(
                        // Selected card's fill is primaryContainer — primary
                        // text vanished into it (cyan on cyan). Use the
                        // Material pair color on the filled state.
                        color: isSelected
                            ? theme.colorScheme.onPrimaryContainer
                            : theme.colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  priceString,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                Text(
                  period,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoadingCard() {
    return Container(
      height: 80,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
      ),
      child: const Center(
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
    );
  }

  Widget _buildPendingCodeBanner(BuildContext context) {
    final code = _pendingReferralCode;
    if (code == null || _promoExpiresAt != null) {
      return const SizedBox.shrink();
    }
    // Guest with a code saved at sign-up: they CAN buy here (RevenueCat
    // anonymous ids), so before showing them prices, say the free month is
    // one sign-in away. Redemption itself still requires the session — the
    // CTA routes to auth, and main.dart auto-redeems right after sign-in.
    if (!_signedIn) {
      return _pendingBannerShell(
        context,
        title: 'Your free month is waiting',
        body: 'Code $code from your sign-up gives you 30 days of Pro, '
            'free. Sign in to claim it — no need to pay anything today.',
        button: FilledButton.icon(
          onPressed: () => showSignUpRequiredSheet(
            context,
            icon: Icons.redeem_rounded,
            title: 'Sign in to claim your free month',
            message: 'Your referral code $code is saved on this device. '
                'Signing in redeems it automatically — 30 days of Pro, '
                'no payment, no card.',
          ),
          icon: const Icon(Icons.login_rounded, size: 18),
          label: const Text('Sign in to claim it'),
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFFF5A623),
            foregroundColor: Colors.black,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
      );
    }
    return _pendingBannerShell(
      context,
      title: 'Your referral code is ready',
      body: 'Code $code from your sign-up gives you 30 days of Pro, free — '
          'no payment needed.',
      button: FilledButton.icon(
        onPressed: _redeemingCode ? null : () => _applyReferralCode(code),
        icon: _redeemingCode
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.card_giftcard_rounded, size: 18),
        label: Text(_redeemingCode ? 'Applying…' : 'Redeem my 30 free days'),
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xFFF5A623),
          foregroundColor: Colors.black,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
    );
  }

  /// Shared amber shell for both pending-code banners (guest and signed-in)
  /// so the two states can't drift visually.
  Widget _pendingBannerShell(
    BuildContext context, {
    required String title,
    required String body,
    required Widget button,
  }) {
    final theme = Theme.of(context);
    const amber = Color(0xFFF5A623);
    return Container(
      margin: const EdgeInsets.only(top: 20),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: amber.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: amber.withValues(alpha: 0.55)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.redeem_rounded, color: amber, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            body,
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          SizedBox(width: double.infinity, child: button),
        ],
      ),
    );
  }

  Widget _buildPromoAppliedCard(BuildContext context) {
    final theme = Theme.of(context);
    const green = Color(0xFF23A55A);
    final until = _promoExpiresAt!;
    final days = until.difference(DateTime.now()).inDays;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: green.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: green.withValues(alpha: 0.55)),
      ),
      child: Column(
        children: [
          const Icon(Icons.check_circle_rounded, color: green, size: 40),
          const SizedBox(height: 10),
          Text(
            'Code applied — Pro is yours, free',
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Text(
            'Everything is unlocked until '
            '${DateFormat('MMM d, yyyy').format(until)} '
            '(${days <= 0 ? 'today' : '$days days'}). No payment, no card — '
            'nothing starts automatically when it ends.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            height: 52,
            child: FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              style: FilledButton.styleFrom(
                backgroundColor: green,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                textStyle: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              child: const Text('Start exploring'),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'Subscribing is always available in Settings. Billing starts '
            'when you subscribe — it does not wait for your free days to '
            'end, so most people enjoy those first.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _buildHaveCodeEntry(BuildContext context) {
    // Signed-in only: redemption is an authenticated server call. Guests
    // already get the code field on the sign-up screen itself.
    if (!_signedIn || _promoExpiresAt != null || _pendingReferralCode != null) {
      return const SizedBox.shrink();
    }
    if (!_showCodeField) {
      return Center(
        child: TextButton.icon(
          onPressed: () => setState(() => _showCodeField = true),
          icon: const Icon(Icons.redeem_rounded, size: 18),
          label: const Text('Have a referral code?'),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              cursorOpacityAnimates: false,
              controller: _codeController,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Referral code',
                suffixIcon: IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () => setState(() {
                    _showCodeField = false;
                    _codeController.clear();
                  }),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          FilledButton(
            onPressed: _redeemingCode
                ? null
                : () => _applyReferralCode(_codeController.text),
            child: _redeemingCode
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Apply'),
          ),
        ],
      ),
    );
  }

  Widget _buildSubscribeButton(BuildContext context) {
    final theme = Theme.of(context);
    final selected = _selectedPackage;
    // Only label the CTA "Start free trial" when the device is actually
    // eligible. If they've used the trial before, subscribing charges them
    // immediately — the label needs to reflect that.
    final selectedHasEligibleTrial = _packageHasEligibleTrial(selected);
    final String label;
    if (selected == null) {
      label = 'Select a Plan';
    } else if (selected.packageType == PackageType.lifetime) {
      label = 'Get lifetime access';
    } else if (selectedHasEligibleTrial) {
      label = 'Start free trial';
    } else if (selected.packageType == PackageType.weekly) {
      label = 'Start my Trip Pass';
    } else {
      final planName =
          selected.packageType == PackageType.annual ? 'Yearly' : 'Monthly';
      label = 'Subscribe to $planName Plan';
    }

    return SizedBox(
      width: double.infinity,
      height: 56,
      child: ElevatedButton(
        onPressed: selected != null ? _purchaseSelectedPackage : null,
        style: ElevatedButton.styleFrom(
          backgroundColor: theme.colorScheme.primary,
          foregroundColor: theme.colorScheme.onPrimary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          elevation: 2,
        ),
        child: Text(
          label,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.bold,
            color: theme.colorScheme.onPrimary,
          ),
        ),
      ),
    );
  }

  /// Trust microcopy directly under the CTA. For an eligible trial it makes the
  /// "no charge today" promise explicit (the single biggest trial-start lever);
  /// otherwise it reassures on cancellation.
  Widget _buildReassuranceLine(BuildContext context) {
    final theme = Theme.of(context);
    final isLifetime = _selectedPackage?.packageType == PackageType.lifetime;
    final hasTrial = !isLifetime && _packageHasEligibleTrial(_selectedPackage);
    final text = isLifetime
        ? 'One-time payment · no subscription, yours forever'
        : hasTrial
            ? 'No payment due now · Cancel anytime'
            : 'Cancel anytime · billed through your store account';
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(
          Icons.lock_outline_rounded,
          size: 14,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRestoreButton(BuildContext context) {
    return TextButton(
      onPressed: _restorePurchases,
      child: const Text('Restore Purchases'),
    );
  }

  Widget _buildLegalLinks(BuildContext context) {
    final theme = Theme.of(context);

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        TextButton(
          onPressed: () => _openUrl('https://voyza.xtremon.com/terms'),
          child: Text(
            'Terms of Service',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Text(
          ' | ',
          style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
        ),
        TextButton(
          onPressed: () => _openUrl('https://voyza.xtremon.com/privacy'),
          child: Text(
            'Privacy Policy',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _purchaseSelectedPackage() async {
    if (_selectedPackage == null) return;

    setState(() => _isLoading = true);

    final pkg = _selectedPackage!;
    debugPrint(
      '[Paywall diag] purchasing: id=${pkg.storeProduct.identifier} '
      'introductoryPrice=${pkg.storeProduct.introductoryPrice == null ? "null" : "present"}',
    );

    final success =
        await ref.read(subscriptionProvider.notifier).purchasePackage(pkg);

    final entAfter = ref
        .read(subscriptionProvider)
        .customerInfo
        ?.entitlements
        .all[RevenueCatConfig.entitlementVoyZaPro];
    debugPrint(
      '[Paywall diag] post-purchase: success=$success '
      'entitlement.isActive=${entAfter?.isActive} '
      'periodType=${entAfter?.periodType} '
      'expires=${entAfter?.expirationDate}',
    );

    setState(() => _isLoading = false);

    if (success) {
      _bought = true;
    } else {
      final code =
          ref.read(subscriptionProvider.notifier).lastPurchaseErrorCode;
      final product = pkg.storeProduct.identifier;
      if (code == null) {
        AnalyticsService.instance.purchaseCancelled(_source, product);
      } else {
        AnalyticsService.instance.purchaseFailed(_source, product, code);
      }
    }

    if (success && mounted) {
      // Funnel analytics: trial start vs paid purchase (feeds ad-platform
      // value events so campaigns can optimize for payers, not installs).
      if (_packageHasEligibleTrial(_selectedPackage)) {
        AnalyticsService.instance.trialStarted(pkg.storeProduct.identifier);
      } else {
        AnalyticsService.instance.purchase(
          pkg.storeProduct.identifier,
          pkg.storeProduct.price,
          pkg.storeProduct.currencyCode,
        );
      }

      final user = SupabaseService.instance.client.auth.currentUser;

      // Log trial start if this is a trial offer (app-side logging, not webhook)
      // Only authenticated users can start trials (webhook skips anonymous for this)
      if (_packageHasEligibleTrial(_selectedPackage) && user != null) {
        try {
          final repo = UserProfileRepository();
          // iOS vendor id / Android ID; the account id when neither exists.
          final deviceId = await abuseCheckDeviceId() ?? user.id;
          final productId = _selectedPackage!.storeProduct.identifier;

          await repo.logTrialStart(
            userId: user.id,
            deviceId: deviceId,
          );
          debugPrint('PaywallScreen: ✅ Trial logged to trial_devices table');
          // This device has had its trial — the paywall never offers
          // another, whatever the store says while it catches up.
          await rememberTrialUsed();
          ref.invalidate(trialUsedProvider);

          // Sync trial subscription record as fallback for webhook delays
          final trialExpiryStr = entAfter?.expirationDate;
          final trialExpiry =
              trialExpiryStr != null ? DateTime.tryParse(trialExpiryStr) : null;
          final rcOriginalId =
              ref.read(subscriptionProvider).customerInfo?.originalAppUserId;
          await repo.syncTrialSubscription(
            userId: user.id,
            productIdentifier: productId,
            revenueCatAppUserId: rcOriginalId,
            trialExpiresAt: trialExpiry,
          );
          debugPrint(
              'PaywallScreen: ✅ Trial subscription synced for user ${user.id}');
        } catch (e) {
          debugPrint('PaywallScreen: ⚠️ Failed to log trial start: $e');
        }
      }

      // Force a refresh to ensure all providers update
      debugPrint('PaywallScreen: Forcing subscription refresh after purchase');
      await ref.read(subscriptionProvider.notifier).refresh();

      // Invalidate customer info provider to force rebuild
      debugPrint('PaywallScreen: Invalidating customer info provider');
      ref.invalidate(customerInfoProvider);

      // Small delay to ensure state propagates
      await Future.delayed(const Duration(milliseconds: 300));

      debugPrint(
          'PaywallScreen: Current isPro state: ${ref.read(isProProvider)}');

      // Post-purchase referral prompt — the happiest moment, and the
      // reward cost is offset by their payment. Only on a fresh purchase
      // (not restore), and only for signed-in users (anonymous purchasers
      // have no referral code to share). Shown before we pop the paywall.
      if (mounted && SupabaseService.instance.client.auth.currentUser != null) {
        await showReferralAfterPurchase(context, ref);
      }

      if (mounted) Navigator.of(context).pop(true);

      if (mounted) {
        AppToast.success(context, 'Welcome to VoyZa Pro!');
      }
    }
  }

  Future<void> _restorePurchases() async {
    setState(() => _isLoading = true);

    final success =
        await ref.read(subscriptionProvider.notifier).restorePurchases();

    setState(() => _isLoading = false);

    if (success) _bought = true;
    if (mounted) {
      if (success) {
        AppToast.success(context, 'Purchases restored successfully!');
        Navigator.of(context).pop(true);
      } else {
        AppToast.warning(context, 'No purchases found to restore.');
      }
    }
  }

  Future<void> _openUrl(String url) async {
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }
}

/// Shows the custom paywall screen.
///
/// Flips [paywallVisibleProvider] for the duration of the route so app-level
/// chrome (the trial banner) can hide while the paywall is up. The try/finally
/// ensures the flag clears on system-back/gesture dismissal too.
Future<bool?> showCustomPaywall(
  BuildContext context, {
  PaywallTrigger trigger = PaywallTrigger.upgradePrompt,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  if (container.read(paywallVisibleProvider)) {
    // Already showing — don't stack a second paywall.
    return null;
  }
  container.read(paywallVisibleProvider.notifier).state = true;
  try {
    return await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (context) => PaywallScreen(trigger: trigger),
      ),
    );
  } finally {
    container.read(paywallVisibleProvider.notifier).state = false;
  }
}

/// The one paywall entry: the custom paywall, never stacked twice.
Future<bool> showPaywall(
  BuildContext context, {
  PaywallTrigger trigger = PaywallTrigger.upgradePrompt,
}) async {
  return await showCustomPaywall(context, trigger: trigger) ?? false;
}
