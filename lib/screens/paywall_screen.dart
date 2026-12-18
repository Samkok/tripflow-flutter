import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:intl/intl.dart';
import 'dart:io';
import '../core/lines.dart';
import '../providers/subscription_provider.dart';
import '../providers/trial_offer_provider.dart';
import '../services/analytics_service.dart';
import '../services/abuse_check_device_id.dart';
import '../services/revenuecat_service.dart';
import '../services/referral_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/subscription_limit_service.dart';
import '../services/supabase_service.dart';
import '../utils/plan_pricing.dart';
import '../utils/paywall_copy.dart';
import '../utils/pro_status_copy.dart';
import '../widgets/purchase_progress_panel.dart';
import '../widgets/app_toast.dart';
import '../widgets/paywall_lines.dart';
import '../widgets/pro_member_panel.dart';
import '../widgets/referral_prompt.dart';
import '../widgets/sign_up_required_sheet.dart';
import '../repositories/user_profile_repository.dart';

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
  firstOptimize,

  /// The You tab's Pro row: a free user opening Pro themselves, or a
  /// member looking at their plan.
  proRow;

  /// The name analytics uses for this trigger (matches paywall_viewed).
  String get analyticsSource => switch (this) {
        PaywallTrigger.trialExpired => 'trial_expired',
        PaywallTrigger.upgradePrompt => 'upgrade',
        PaywallTrigger.placeLimit => 'place_limit',
        PaywallTrigger.autoPlan => 'auto_plan',
        PaywallTrigger.firstOptimize => 'first_optimize',
        PaywallTrigger.proRow => 'pro_row',
      };
}

/// True while a paywall route is on the Navigator stack. Lets app-level
/// chrome (e.g. the trial countdown banner mounted above the Navigator)
/// hide itself so it can't be tapped to push a duplicate paywall.
final paywallVisibleProvider = StateProvider<bool>((_) => false);

/// The paywall in the Lines look (board PW-3g, "Pro for the way you
/// travel"): one general screen for every door, with no trip, city or
/// country named. Three plans by how often people travel; the button and
/// the small print follow the picked one.
class PaywallScreen extends ConsumerStatefulWidget {
  /// What triggered this paywall presentation (analytics).
  final PaywallTrigger trigger;

  /// What just happened at the door, for the headline (boards UX-2b,
  /// UX-2c); null keeps "Pro for the way you travel".
  final PaywallMoment? moment;

  const PaywallScreen({
    super.key,
    this.trigger = PaywallTrigger.upgradePrompt,
    this.moment,
  });

  @override
  ConsumerState<PaywallScreen> createState() => _PaywallScreenState();
}

class _PaywallScreenState extends ConsumerState<PaywallScreen> {
  /// A purchase or restore under way: what it is and where it is. The
  /// paywall shows [PurchaseProgressPanel] instead of the plans meanwhile.
  PurchaseKind _kind = PurchaseKind.subscribe;
  PurchaseStep? _step;
  Package? _selectedPackage;

  /// Opened by someone who already has Pro (a trial included): the screen
  /// shows their plan and how to manage it instead of the plans. Fixed
  /// when the screen opens, so a purchase made here does not flip it.
  late final bool _member = ref.read(proStatusProvider).tier != ProTier.free;

  late final PaywallHeadline _headline = paywallHeadline(widget.moment,
      freePlaces: SubscriptionLimitService.freePlaceAllowance);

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

  bool get _signedIn {
    try {
      return SupabaseService.instance.client.auth.currentSession != null;
    } catch (_) {
      return false; // no client yet (or in a widget test): signed out
    }
  }

  @override
  void initState() {
    super.initState();
    AnalyticsService.instance.enter(_member ? 'subscription' : 'paywall');
    if (!_member) _loadPendingReferralCode();
  }

  @override
  void dispose() {
    if (!_bought && !_member) {
      AnalyticsService.instance.paywallClosed(
          _source, DateTime.now().difference(_openedAt).inSeconds);
    }
    AnalyticsService.instance.leave(_member ? 'subscription' : 'paywall');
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

  /// Height kept free under the plans for the bottom box (button, small
  /// print, the Not now row); the plans can scroll up out from behind it.
  static const _boxHeight = 140.0;

  @override
  Widget build(BuildContext context) {
    final subscriptionState = ref.watch(subscriptionProvider);
    final p = LinesPalette.of(context);
    if (!_member) _logIntroOfferDiagnostic();
    final busy = subscriptionState.isLoading;
    final offerOpen = _promoExpiresAt == null;
    final status = ref.watch(proStatusProvider);

    final step = _step;
    return PopScope(
      // Not closed mid-purchase: it would leave the payment unexplained.
      canPop: step == null,
      child: Scaffold(
        backgroundColor: p.surface,
        body: step != null
            ? PurchaseProgressPanel(kind: _kind, step: step)
            : busy
                ? Center(child: CircularProgressIndicator(color: p.action))
                : Stack(
                    children: [
                      Positioned.fill(
                        child: SingleChildScrollView(
                          padding: EdgeInsets.only(
                              bottom: _boxHeight +
                                  MediaQuery.paddingOf(context).bottom),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              PaywallHeader(
                                onClose: () => Navigator.of(context).pop(),
                                chip: status.tier == ProTier.trial
                                    ? 'Trial'
                                    : 'Pro',
                                title: !_member
                                    ? _headline.title
                                    : status.tier == ProTier.trial
                                        ? 'Your Pro trial'
                                        : 'You have Pro',
                                line: _member ? null : _headline.line,
                              ),
                              Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(20, 14, 20, 12),
                                child: _member
                                    ? const ProMemberPanel()
                                    : Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          // A sign-up referral code that never got
                                          // redeemed: they may not need to pay at
                                          // all, so say so before the prices.
                                          _buildPendingCodeBanner(context),
                                          if (offerOpen) ...[
                                            Text(
                                              'HOW OFTEN DO YOU TRAVEL?',
                                              style: LinesType.heading(p.ink,
                                                  size: 20),
                                            ),
                                            const SizedBox(height: 10),
                                            _buildPlans(context),
                                          ] else
                                            // Code redeemed on this visit: the way
                                            // on is "use your free month", not
                                            // "pay".
                                            _buildPromoAppliedCard(context),
                                          _buildHaveCodeEntry(context),
                                        ],
                                      ),
                              ),
                              if (subscriptionState.errorMessage != null)
                                Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(20, 0, 20, 12),
                                  child: Text(
                                    subscriptionState.errorMessage!,
                                    textAlign: TextAlign.center,
                                    style: LinesType.body(p.error, size: 14),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      // A strip in the header's colour behind the clock, so the
                      // plans never scroll under the status bar.
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: MediaQuery.paddingOf(context).top,
                        child: ColoredBox(color: p.pale),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: _buildBottomBox(context, offerOpen: offerOpen),
                      ),
                    ],
                  ),
      ),
    );
  }

  /// The button and the words under it, over the bottom of the plans: low
  /// and see-through, so on most phones every plan shows without a scroll
  /// and on a small one the plans can be read through it while scrolling.
  Widget _buildBottomBox(BuildContext context, {required bool offerOpen}) {
    final p = LinesPalette.of(context);
    final selected = _selectedPackage;
    final status = ref.watch(proStatusProvider);
    // RevenueCat's link when it has one; else the store's own subscriptions
    // page, so a paying member always has a way to change or cancel (the
    // link is missing while the customer info loads, and for some plans).
    final manageUrl = _member && !status.isLifetime
        ? (ref.watch(managementUrlProvider).valueOrNull ??
            storeSubscriptionsUrl(ios: Platform.isIOS))
        : null;

    final Widget? action;
    if (_member) {
      action = manageUrl == null
          ? null
          : PaywallButton(
              label: Platform.isIOS
                  ? 'Manage in the App Store'
                  : 'Manage in Google Play',
              tapKey: const ValueKey('pro-manage'),
              onPressed: () => _openUrl(manageUrl),
            );
    } else if (offerOpen) {
      action = PaywallButton(
        label: selected == null
            ? 'Pick a plan'
            : paywallButtonLabel(
                _planOf(selected),
                price: selected.storeProduct.priceString,
                trial: _trialFor(selected),
              ),
        onPressed: selected == null ? null : _purchaseSelectedPackage,
      );
    } else {
      action = null;
    }

    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          key: const ValueKey('paywall-bottom'),
          decoration: BoxDecoration(
            color: p.surface.withValues(alpha: 0.82),
            border:
                Border(top: BorderSide(color: p.rule.withValues(alpha: 0.7))),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (action != null) action,
                  if (!_member && offerOpen && selected != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      paywallSmallPrint(
                        _planOf(selected),
                        price: selected.storeProduct.priceString,
                        trial: _trialFor(selected),
                        now: DateTime.now(),
                      ),
                      key: const ValueKey('paywall-small-print'),
                      textAlign: TextAlign.center,
                      style: LinesType.body(p.quiet, size: 12)
                          .copyWith(height: 16 / 12),
                    ),
                  ],
                  _buildLinks(context),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The plan a store package is sold as.
  PaywallPlan _planOf(Package package) => switch (package.packageType) {
        PackageType.weekly => PaywallPlan.tripPass,
        PackageType.monthly => PaywallPlan.monthly,
        PackageType.lifetime => PaywallPlan.lifetime,
        _ => PaywallPlan.yearly,
      };

  /// The free trial [package] would start, or null when it has none this
  /// person can claim (none set up, already used, or still unsure).
  TrialLength? _trialFor(Package? package) {
    if (package == null || !_packageHasEligibleTrial(package)) return null;
    if (Platform.isAndroid) {
      final period = _androidFreePhase(package)?.billingPeriod;
      return period == null ? null : TrialLength(period.value, period.unit);
    }
    final intro = package.storeProduct.introductoryPrice;
    return intro == null
        ? null
        : TrialLength(intro.periodNumberOfUnits, intro.periodUnit);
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

  /// The plan cards in the order that sells best (see [PaywallPlan]):
  /// Yearly, Monthly, the trip pass, Lifetime. A plan the store does not
  /// carry is left out. Yearly is picked first; Lifetime never is.
  Widget _buildPlans(BuildContext context) {
    final p = LinesPalette.of(context);
    final offerings = ref.watch(offeringsProvider);
    final yearly = ref.watch(yearlyPackageProvider).asData?.value;
    final monthly = ref.watch(monthlyPackageProvider).asData?.value;
    final pass = ref.watch(weeklyPackageProvider).asData?.value;
    final lifetime = ref.watch(lifetimePackageProvider).asData?.value;
    final packages =
        [yearly, monthly, pass, lifetime].whereType<Package>().toList();

    final preselect = yearly ?? monthly ?? pass;
    if (_selectedPackage == null && preselect != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _selectedPackage == null) {
          setState(() => _selectedPackage = preselect);
        }
      });
    }

    if (packages.isEmpty) {
      if (offerings.isLoading) {
        return SizedBox(
          height: 120,
          child: Center(child: CircularProgressIndicator(color: p.action)),
        );
      }
      return Column(
        children: [
          Text(
            'The plans could not load. Check your connection and try again.',
            textAlign: TextAlign.center,
            style: LinesType.body(p.quiet, size: 14),
          ),
          TextButton(
            onPressed: () => ref.invalidate(offeringsProvider),
            child: Text('TRY AGAIN', style: LinesType.button(p.actionText)),
          ),
        ],
      );
    }

    // The yearly plan's second line: its price per month and what it
    // saves against twelve monthly payments, from the live store prices.
    String? perMonth;
    int? save;
    if (yearly != null) {
      final product = yearly.storeProduct;
      perMonth = perMonthOfAnnual(
          annualPrice: product.price, currencyCode: product.currencyCode);
      save = annualSavingsPercent(
        annualPrice: product.price,
        monthlyPrice: monthly?.storeProduct.price,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final package in packages)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: PaywallPlanCard(
              key: ValueKey('paywall-plan-${_planOf(package).name}'),
              copy: planCopy(
                _planOf(package),
                trial: _trialFor(package),
                perMonth: perMonth,
                savePercent: save,
              ),
              price: package.storeProduct.priceString,
              selected: _selectedPackage?.identifier == package.identifier,
              onTap: () {
                if (_selectedPackage?.identifier != package.identifier) {
                  AnalyticsService.instance
                      .planSelected(_source, package.storeProduct.identifier);
                }
                setState(() => _selectedPackage = package);
              },
            ),
          ),
      ],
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
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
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
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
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
    final p = LinesPalette.of(context);
    const amber = Color(0xFFF5A623);
    return Container(
      margin: const EdgeInsets.only(top: 20),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: amber.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(4),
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
                  style: LinesType.heading(p.ink, size: 18),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            body,
            style: LinesType.body(p.quiet, size: 14),
          ),
          const SizedBox(height: 12),
          SizedBox(width: double.infinity, child: button),
        ],
      ),
    );
  }

  Widget _buildPromoAppliedCard(BuildContext context) {
    final p = LinesPalette.of(context);
    const green = Color(0xFF23A55A);
    final until = _promoExpiresAt!;
    final days = until.difference(DateTime.now()).inDays;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: green.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: green.withValues(alpha: 0.55)),
      ),
      child: Column(
        children: [
          const Icon(Icons.check_circle_rounded, color: green, size: 40),
          const SizedBox(height: 10),
          Text(
            'Code applied — Pro is yours, free',
            textAlign: TextAlign.center,
            style: LinesType.heading(p.ink, size: 20),
          ),
          const SizedBox(height: 6),
          Text(
            'Everything is unlocked until '
            '${DateFormat('MMM d, yyyy').format(until)} '
            '(${days <= 0 ? 'today' : '$days days'}). No payment, no card — '
            'nothing starts automatically when it ends.',
            textAlign: TextAlign.center,
            style: LinesType.body(p.quiet, size: 14),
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
                    borderRadius: BorderRadius.circular(4)),
                textStyle: LinesType.button(Colors.white, size: 18),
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
            style: LinesType.body(p.quiet, size: 12),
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
    final p = LinesPalette.of(context);
    if (!_showCodeField) {
      return Center(
        child: TextButton.icon(
          onPressed: () => setState(() => _showCodeField = true),
          icon: Icon(Icons.redeem_rounded, size: 18, color: p.actionText),
          label: Text(
            'Have a referral code?',
            style:
                LinesType.body(p.actionText, size: 14, weight: FontWeight.w600),
          ),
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
            style: FilledButton.styleFrom(
              backgroundColor: p.action,
              foregroundColor: p.onAction,
              textStyle: LinesType.button(p.onAction, size: 16),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4)),
            ),
            onPressed: _redeemingCode
                ? null
                : () => _applyReferralCode(_codeController.text),
            child: _redeemingCode
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('APPLY'),
          ),
        ],
      ),
    );
  }

  /// Restore purchases, Terms and Privacy: small, under the button.
  /// One row under the button: Not now (Done for a member) on the left,
  /// Restore, Terms and Privacy on the right.
  Widget _buildLinks(BuildContext context) {
    final p = LinesPalette.of(context);
    Widget link(String label, VoidCallback onTap) => TextButton(
          onPressed: onTap,
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            minimumSize: const Size(40, 40),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: Text(
            label,
            style: LinesType.body(p.quiet, size: 12).copyWith(
              decoration: TextDecoration.underline,
              decorationColor: p.quiet,
            ),
          ),
        );
    return Row(
      children: [
        TextButton(
          key: const ValueKey('paywall-not-now'),
          onPressed: () => Navigator.of(context).pop(),
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            minimumSize: const Size(44, 40),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: Text(
            _member ? 'DONE' : 'NOT NOW',
            style: LinesType.button(p.ink, size: 16).copyWith(
              decoration: TextDecoration.underline,
              decorationColor: p.ink,
              decorationThickness: 2,
            ),
          ),
        ),
        const SizedBox(width: 8),
        // Shrinks rather than overflows on a narrow phone or large text.
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                link('Restore', _restorePurchases),
                link(
                    'Terms', () => _openUrl('https://voyza.xtremon.com/terms')),
                link('Privacy',
                    () => _openUrl('https://voyza.xtremon.com/privacy')),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _purchaseSelectedPackage() async {
    if (_selectedPackage == null) return;

    final pkg = _selectedPackage!;
    final trial = _packageHasEligibleTrial(pkg);
    setState(() {
      _kind = trial ? PurchaseKind.trial : PurchaseKind.subscribe;
      _step = PurchaseStep.store;
    });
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

    // Confirmed: on to turning Pro on. Cancelled or failed: back to the
    // plans (a failure says why under them).
    if (mounted) {
      setState(() => _step = success ? PurchaseStep.unlocking : null);
    }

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

      // "YOU'RE PRO" for a moment (it also lets the state settle).
      if (mounted) setState(() => _step = PurchaseStep.done);
      await Future.delayed(const Duration(milliseconds: 900));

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
    setState(() {
      _kind = PurchaseKind.restore;
      _step = PurchaseStep.store;
    });

    final success =
        await ref.read(subscriptionProvider.notifier).restorePurchases();

    if (success && mounted) {
      setState(() => _step = PurchaseStep.done);
      await Future.delayed(const Duration(milliseconds: 900));
    }
    if (mounted) setState(() => _step = null);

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
  PaywallMoment? moment,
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
        builder: (context) => PaywallScreen(trigger: trigger, moment: moment),
      ),
    );
  } finally {
    container.read(paywallVisibleProvider.notifier).state = false;
  }
}

/// The one paywall entry: the custom paywall, never stacked twice.
/// [moment] gives the headline what just happened (boards UX-2b, UX-2c).
Future<bool> showPaywall(
  BuildContext context, {
  PaywallTrigger trigger = PaywallTrigger.upgradePrompt,
  PaywallMoment? moment,
}) async {
  return await showCustomPaywall(context, trigger: trigger, moment: moment) ??
      false;
}

/// The store's own page of the person's subscriptions: where a plan is
/// changed or cancelled when RevenueCat sends no management link.
String storeSubscriptionsUrl({required bool ios}) => ios
    ? 'https://apps.apple.com/account/subscriptions'
    : 'https://play.google.com/store/account/subscriptions'
        '?package=com.superiordev.voyza';
