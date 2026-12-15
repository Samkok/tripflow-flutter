import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:voyza/core/theme.dart';
import 'package:voyza/providers/auth_provider.dart';
import 'package:voyza/providers/location_provider.dart';
import 'package:voyza/providers/onboarding_provider.dart';
import 'package:voyza/services/trip_link_service.dart';
import 'package:voyza/services/trip_rollover_service.dart';
import 'package:voyza/services/traveller_milestones.dart';
import 'package:voyza/widgets/app_toast.dart';
import 'dart:ui';
import 'package:voyza/screens/trip_screen.dart';
import 'package:voyza/screens/map_screen.dart';
import 'package:voyza/screens/settings_screen.dart';
import 'package:voyza/core/measurement_config.dart';
import 'package:voyza/models/trip.dart';
import 'package:voyza/services/first_run_coordinator.dart';
import 'package:voyza/services/analytics_service.dart';
import 'package:voyza/services/anonymous_user_service.dart';
import 'package:voyza/services/onboarding_service.dart';
import 'package:voyza/providers/subscription_provider.dart';
import 'package:voyza/screens/paywall_screen.dart';
import 'package:voyza/providers/user_trip_provider.dart';
import 'package:voyza/widgets/analytics_consent_dialog.dart';
import 'package:voyza/widgets/measurement_consent_dialog.dart';
import 'package:voyza/providers/onboarding_checklist_provider.dart';
import 'package:voyza/widgets/onboarding_checklist.dart';

class MainScreen extends ConsumerStatefulWidget {
  const MainScreen({super.key});

  @override
  ConsumerState<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends ConsumerState<MainScreen> {
  // Everyone lands on HOME (the trips page) — owner call, Aug 2026. The old
  // map-first branches (guests always; anyone with an active trip) predate
  // guests being able to create trips, and opening on the map buried the
  // trip cards that are the app's front door.
  int _selectedIndex = 0;

  @override
  void initState() {
    super.initState();
    // Perform initial data fetch once at startup (not in build, to avoid
    // re-running on every auth-token refresh / connectivity change).
    // After sync completes, set initialSyncCompleteProvider so the map screen
    // can hide its loading overlay once marker bitmaps are also ready.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // Publish the initial tab so offstage IndexedStack children (MapScreen)
      // know whether they're actually visible. Post-frame: providers must
      // not be mutated during build/init.
      ref.read(selectedTabIndexProvider.notifier).state = _selectedIndex;
      AnalyticsService.instance.tab(_tabNames[_selectedIndex]);

      // A trip link that launched the app has been waiting for a screen it
      // can open over (the splash replaces itself). First thing, so the
      // tap is answered before the sync below.
      _registeredWithTripLinks = true;
      TripLinkService.instance.homeScreenMounted();

      // A carry-forward that ran before this screen existed (resume hook
      // while auth was up) still gets its one toast.
      final pendingRollover = ref.read(rolloverNoticeProvider);
      if (pendingRollover != null) _showRolloverNotice(pendingRollover);

      final repository = ref.read(locationRepositoryProvider);
      // Cap how long the loading overlay can block: if the fetch is slow, reveal
      // the map anyway (cached/empty) and let it populate reactively via the
      // location stream. The fetch keeps running; it just no longer holds the UI.
      try {
        await performInitialLocationSync(repository)
            .timeout(const Duration(seconds: 3));
      } catch (_) {
        // Timed out or failed — map is revealed; stream fills it in when ready.
      }
      if (mounted) {
        ref.read(initialSyncCompleteProvider.notifier).state = true;
      }
      // Ongoing trips with "carry unvisited places forward" on: move what
      // wasn't visited on past days to today (once per trip per day).
      if (mounted) unawaited(TripRolloverService.runIfDue(ref));
      // The app opened on one of a trip's own days (the on-trip traveller,
      // flow plan section 5). Resumes are counted in main.dart.
      if (mounted) {
        unawaited(TravellerMilestones.appOpened(
            ref.read(userTripsProvider).valueOrNull ?? const []));
      }
      // Who goes first — see FirstRunCoordinator. The consent/notice, but
      // only once there is a trip; on an empty home it waits for the first
      // one (the listener in build). Then, on ads builds, Apple's tracking
      // question — never in the session that just asked consent, and never
      // before a trip exists.
      final firstRun = FirstRunCoordinator.instance;
      final hasTrip =
          ref.read(userTripsProvider).valueOrNull?.isNotEmpty ?? false;
      if (mounted && context.mounted) {
        if (hasTrip) {
          final shown = await _askConsent();
          firstRun.consentShown = firstRun.consentShown || shown;
        } else {
          firstRun.consentArmedForFirstTrip = true;
        }
      }
      if (mounted &&
          context.mounted &&
          FirstRunCoordinator.shouldAskTracking(
            adsMeasurement: MeasurementConfig.adsMeasurement,
            hasTrip: hasTrip,
            consentShownThisSession: firstRun.consentShown,
          )) {
        await maybeAskTrackingPermission(context);
      }
      // Startup prompts resolved — a launch already on the Map tab may now
      // take its first location reading.
      if (mounted) {
        ref.read(startupPromptsResolvedProvider.notifier).state++;
      }
    });
  }

  /// Whether this screen has told the trip-link service it is mounted, so
  /// dispose only takes back what was given.
  bool _registeredWithTripLinks = false;

  /// Analytics names of the tabs, in [_widgetOptions] order.
  static const _tabNames = ['trips', 'map', 'settings'];

  /// The checklist celebration while it is on screen, so the Optimize
  /// paywall waits for it rather than stacking on top.
  Future<void>? _celebration;
  bool _upsellInFlight = false;

  /// Once per person, ~2 s after an Optimize by someone without Pro: the
  /// paywall they can close, framed on what they just saw.
  Future<void> _maybeShowOptimizeUpsell() async {
    if (_upsellInFlight) return;
    _upsellInFlight = true;
    try {
      final userId =
          ref.read(currentUserIdProvider) ?? await AnonymousUserService.id;
      final service = OnboardingService.instance;
      if (await service.hasCelebrated(
          userId, OnboardingMilestone.optimizeUpsell)) {
        return;
      }
      await service.markCelebrated(userId, OnboardingMilestone.optimizeUpsell);
      // Let the new route be seen first.
      await Future.delayed(const Duration(seconds: 2));
      final celebration = _celebration;
      if (celebration != null) {
        await celebration;
        await Future.delayed(const Duration(milliseconds: 400));
      }
      if (!mounted || !context.mounted || ref.read(isProProvider)) return;
      AnalyticsService.instance.paywallViewed('first_optimize');
      await showPaywall(context, trigger: PaywallTrigger.firstOptimize);
    } finally {
      _upsellInFlight = false;
    }
  }

  /// The one-time measurement prompt for this build: consent in the EEA,
  /// the UK and Switzerland, a notice elsewhere (ads builds), or the
  /// analytics opt-in (legacy builds). True when something was shown.
  Future<bool> _askConsent() async {
    if (MeasurementConfig.adsMeasurement) {
      return maybeShowMeasurementPrompts(context);
    }
    return maybeShowAnalyticsConsent(context);
  }

  @override
  void dispose() {
    if (_registeredWithTripLinks) {
      TripLinkService.instance.homeScreenDisposed();
    }
    super.dispose();
  }

  /// A trip link tapped while signed out waits for a sign-in. The sign-in
  /// happens on a screen ABOVE this one, which then closes — so wait until
  /// this screen is the visible one before opening the copy wizard, or the
  /// closing screen would take the wizard with it.
  Future<void> _openWaitingTripLinkWhenVisible() async {
    if (TripLinkService.instance.pendingCode == null) return;
    for (var i = 0; i < 40; i++) {
      if (!mounted) return;
      if (ModalRoute.of(context)?.isCurrent ?? false) {
        TripLinkService.instance.retryPending();
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }

  /// The single in-app alert for an automatic carry-forward run — same
  /// sentence the other members receive as a push.
  void _showRolloverNotice(RolloverNotice notice) {
    ref.read(rolloverNoticeProvider.notifier).state = null; // consume
    if (!mounted) return;
    AppToast.info(context, notice.message,
        duration: const Duration(seconds: 5));
  }

  static final List<Widget> _widgetOptions = <Widget>[
    const TripScreen(),
    const MapScreen(),
    const SettingsScreen(),
  ];

  void _onItemTapped(int index) {
    if (index == _selectedIndex) return;
    HapticFeedback.selectionClick();
    setState(() {
      _selectedIndex = index;
    });
    ref.read(selectedTabIndexProvider.notifier).state = index;
  }

  @override
  Widget build(BuildContext context) {
    // Watch the sync manager so it re-evaluates when connectivity/auth changes,
    // ensuring the realtime subscription is re-established after reconnects.
    ref.watch(syncManagerProvider);

    // Checklist completed (4/4) → celebrate once, wherever the user is.
    // MainScreen is always on stage, so a plain listen is safe here.
    ref.listen<int>(checklistCelebrationTrigger, (prev, next) {
      if (next <= (prev ?? 0)) return;
      Future.delayed(const Duration(milliseconds: 600), () {
        if (!mounted || !context.mounted) return;
        _celebration = showChecklistCompleteCelebration(context)
            .whenComplete(() => _celebration = null);
      });
    });

    // A free user's Optimize: show what Pro adds, once (see above).
    ref.listen<int>(optimizeUpsellTriggerProvider, (prev, next) {
      if (next <= (prev ?? 0)) return;
      unawaited(_maybeShowOptimizeUpsell());
    });

    // Analytics: which tab the person is on.
    ref.listen<int>(selectedTabIndexProvider, (prev, next) {
      if (next == prev || next < 0 || next >= _tabNames.length) return;
      AnalyticsService.instance.tab(_tabNames[next]);
    });

    // "Carry unvisited places forward" moved something on this device: ONE
    // toast here (the other members get one push each, server-side).
    // Consumed on show so nothing re-fires on rebuild.
    ref.listen<RolloverNotice?>(rolloverNoticeProvider, (prev, next) {
      if (next != null) _showRolloverNotice(next);
    });

    // The consent/notice that startup deferred (no trip then): ~0.6 s
    // after the trips list turns non-empty, once per session. MainScreen
    // is always on stage, so a plain listen is safe here.
    ref.listen<AsyncValue<List<Trip>>>(userTripsProvider, (prev, next) {
      final firstRun = FirstRunCoordinator.instance;
      final wasEmpty = !(prev?.valueOrNull?.isNotEmpty ?? false);
      final isNonEmpty = next.valueOrNull?.isNotEmpty ?? false;
      if (!FirstRunCoordinator.shouldAskConsentOnTrips(
        armed: firstRun.consentArmedForFirstTrip,
        wasEmpty: wasEmpty,
        isNonEmpty: isNonEmpty,
        alreadyAsked: firstRun.firstTripConsentAsked,
      )) {
        return;
      }
      firstRun.firstTripConsentAsked = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        Future.delayed(const Duration(milliseconds: 600), () async {
          if (!mounted || !context.mounted) return;
          final shown = await _askConsent();
          firstRun.consentShown = firstRun.consentShown || shown;
        });
      });
    });

    // One-shot tab-switch requests (e.g. trip activated → jump to Map).
    ref.listen<int?>(mainTabRequestProvider, (prev, next) {
      if (next == null) return;
      ref.read(mainTabRequestProvider.notifier).state = null; // consume
      if (next != _selectedIndex && next >= 0 && next < _widgetOptions.length) {
        setState(() => _selectedIndex = next);
        ref.read(selectedTabIndexProvider.notifier).state = next;
      }
    });

    // Re-run the location sync whenever the user logs in mid-session.
    // currentUserIdProvider is stable across token refreshes (only changes on
    // actual login / logout), so this only fires on a real sign-in event.
    // This is necessary because initState runs once at startup; after logout
    // the Hive cache is cleared, so we must re-fetch when the user signs back in.
    ref.listen<String?>(currentUserIdProvider, (previous, next) async {
      if (previous == null && next != null) {
        ref.read(initialSyncCompleteProvider.notifier).state = false;
        final repository = ref.read(locationRepositoryProvider);
        // Same overlay cap as initState: don't let a slow fetch make the map
        // hang on "Loading…" after sign-in. Reveal it; the stream populates it.
        try {
          await performInitialLocationSync(repository)
              .timeout(const Duration(seconds: 3));
        } catch (_) {
          // Timed out or failed — map is revealed; stream fills it in when ready.
        }
        if (mounted) {
          ref.read(initialSyncCompleteProvider.notifier).state = true;
        }
        if (mounted) {
          ref.read(startupPromptsResolvedProvider.notifier).state++;
        }
        // A trip link tapped before signing in opens now.
        if (mounted) unawaited(_openWaitingTripLinkWhenVisible());
      }
    });

    return Scaffold(
      extendBody: true, // Allows body to extend behind the bottom nav
      // TickerMode per tab: IndexedStack keeps offstage tabs alive but does
      // NOT mute their tickers, so any animation left running on a hidden
      // tab keeps the whole app rendering at vsync (measured: a single
      // hidden spinner held every tab at ~45 fps / ~50 % CPU). Gating here
      // makes that class of bug impossible rather than fixing it per widget.
      body: IndexedStack(
        index: _selectedIndex,
        children: [
          for (var i = 0; i < _widgetOptions.length; i++)
            TickerMode(enabled: i == _selectedIndex, child: _widgetOptions[i]),
        ],
      ),
      bottomNavigationBar: _buildCustomBottomNavBar(),
    );
  }

  // --- Floating-orb bottom nav ---------------------------------------------
  // Frosted glass pill pinned above the home indicator. The ACTIVE tab is
  // marked by a solid cyan orb that carries the tab's icon and physically
  // slides between slots with a springy overshoot; it rides slightly above
  // the pill's top edge so it reads as floating. Inactive tabs are plain
  // 60%-opacity icons with no label; only the active tab shows its label,
  // tucked under the orb.

  static const double _pillHeight = 70;
  static const double _orbSize = 52;
  // Headroom above the pill so the orb can break its top edge without being
  // clipped by the Scaffold's bottom-bar slot.
  static const double _orbLift = 8;

  static const List<({IconData icon, IconData activeIcon, String label})>
      _tabs = [
    (
      icon: Icons.route_outlined,
      activeIcon: Icons.route_rounded,
      label: 'Trips'
    ),
    (icon: Icons.map_outlined, activeIcon: Icons.map_rounded, label: 'Map'),
    (
      icon: Icons.settings_outlined,
      activeIcon: Icons.settings_rounded,
      label: 'Settings'
    ),
  ];

  Widget _buildCustomBottomNavBar() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // Add system navigation bar height so the tab bar sits above it on all
    // Android versions (gesture nav on Android 10+, 3-button nav on older).
    final bottomInset = MediaQuery.of(context).padding.bottom;

    return Container(
      margin: EdgeInsets.only(left: 20, right: 20, bottom: 5 + bottomInset),
      height: _pillHeight + _orbLift,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final slotWidth = constraints.maxWidth / _tabs.length;
          final orbLeft =
              slotWidth * _selectedIndex + (slotWidth - _orbSize) / 2;

          return Stack(
            children: [
              // Glass pill (identical treatment to the previous bar).
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: _pillHeight,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(35),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black
                            .withValues(alpha: isDark ? 0.35 : 0.12),
                        blurRadius: 24,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(35),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 40, sigmaY: 40),
                      child: Container(
                        decoration: BoxDecoration(
                          color: Colors.white
                              .withValues(alpha: isDark ? 0.07 : 0.25),
                          borderRadius: BorderRadius.circular(35),
                          border: Border.all(
                            color: Colors.white
                                .withValues(alpha: isDark ? 0.1 : 0.5),
                            width: 0.8,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // Tap slots: inactive icon + (active-only) label.
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: _pillHeight,
                child: Row(
                  children: [
                    for (var i = 0; i < _tabs.length; i++)
                      Expanded(child: _buildNavSlot(i)),
                  ],
                ),
              ),
              // The orb. Drawn last so it glides OVER inactive icons while in
              // flight; IgnorePointer keeps the slots tappable beneath it.
              AnimatedPositioned(
                duration: const Duration(milliseconds: 480),
                curve: Curves.easeOutBack,
                left: orbLeft,
                top: 0,
                width: _orbSize,
                height: _orbSize,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: AppTheme.primaryColor,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: AppTheme.primaryColor
                              .withValues(alpha: isDark ? 0.45 : 0.35),
                          blurRadius: 18,
                          offset: const Offset(0, 6),
                          spreadRadius: 1,
                        ),
                      ],
                    ),
                    child: Center(
                      // Crossfade the icon mid-flight when the orb changes tab.
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        switchInCurve: Curves.easeOutBack,
                        switchOutCurve: Curves.easeIn,
                        transitionBuilder: (child, animation) =>
                            ScaleTransition(
                          scale: animation,
                          child:
                              FadeTransition(opacity: animation, child: child),
                        ),
                        child: Icon(
                          _tabs[_selectedIndex].activeIcon,
                          key: ValueKey(_selectedIndex),
                          color: AppTheme.darkBackgroundColor,
                          size: 26,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildNavSlot(int index) {
    final isSelected = _selectedIndex == index;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tab = _tabs[index];

    return GestureDetector(
      onTap: () => _onItemTapped(index),
      behavior: HitTestBehavior.opaque,
      // Tight height: without it the Row centers a shrink-wrapped Stack and
      // the bottom-anchored label ends up hidden behind the orb.
      child: SizedBox(
        height: _pillHeight,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Inactive icon — fades out when the orb takes this slot.
            AnimatedOpacity(
              opacity: isSelected ? 0.0 : 1.0,
              duration: const Duration(milliseconds: 200),
              child: Icon(
                tab.icon,
                size: 24,
                color: isDark
                    ? Colors.white.withValues(alpha: 0.6)
                    : Colors.black.withValues(alpha: 0.6),
              ),
            ),
            // Label — active tab only, tucked under the orb.
            Positioned(
              left: 0,
              right: 0,
              bottom: 7,
              child: AnimatedOpacity(
                opacity: isSelected ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 250),
                child: Text(
                  tab.label,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppTheme.primaryColor,
                    fontWeight: FontWeight.w700,
                    fontSize: 11,
                    letterSpacing: 0.2,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
