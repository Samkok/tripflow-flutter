import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:voyza/core/lines.dart';
import 'package:voyza/providers/auth_provider.dart';
import 'package:voyza/providers/location_provider.dart';
import 'package:voyza/providers/onboarding_provider.dart';
import 'package:voyza/services/trip_link_service.dart';
import 'package:voyza/services/trip_rollover_service.dart';
import 'package:voyza/services/traveller_milestones.dart';
import 'package:voyza/widgets/app_toast.dart';
import 'package:voyza/screens/trip_screen.dart';
import 'package:voyza/screens/map_screen.dart';
import 'package:voyza/screens/settings_screen.dart';
import 'package:voyza/core/measurement_config.dart';
import 'package:voyza/models/optimize_result.dart';
import 'package:voyza/utils/paywall_copy.dart';
import 'package:voyza/utils/trip_dates.dart';
import 'package:voyza/services/first_run_coordinator.dart';
import 'package:voyza/services/analytics_service.dart';
import 'package:voyza/services/anonymous_user_service.dart';
import 'package:voyza/services/notification_service.dart';
import 'package:voyza/services/onboarding_service.dart';
import 'package:voyza/services/trip_reminders.dart';
import 'package:voyza/providers/day_plan_provider.dart';
import 'package:voyza/widgets/keep_trip_sheet.dart';
import 'package:voyza/widgets/reminders_sheet.dart';
import 'package:voyza/providers/subscription_provider.dart';
import 'package:voyza/screens/paywall_screen.dart';
import 'package:voyza/providers/trip_provider.dart';
import 'package:voyza/providers/user_trip_provider.dart';
import 'package:voyza/models/saved_location.dart';
import 'package:voyza/models/trip.dart';
import 'package:voyza/utils/open_trip_on_map.dart';
import 'package:voyza/providers/trip_listener_provider.dart';
import 'package:voyza/widgets/analytics_consent_dialog.dart';
import 'package:voyza/widgets/measurement_consent_dialog.dart';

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

  /// Coming back to the app: the morning reminders are worked out again
  /// (the phone may be in another time zone now).
  late final AppLifecycleListener _lifecycle = AppLifecycleListener(
    onResume: () => _queueReminderSync(force: true),
  );

  /// Gathers a burst of changes (a sync, an Optimize) into one
  /// rescheduling of the morning reminders.
  Timer? _reminderSyncTimer;

  void _queueReminderSync({bool force = false}) {
    final wasForced = _reminderSyncForced;
    _reminderSyncForced = force || wasForced;
    _reminderSyncTimer?.cancel();
    _reminderSyncTimer = Timer(const Duration(seconds: 2), () {
      if (!mounted) return;
      final forced = _reminderSyncForced;
      _reminderSyncForced = false;
      syncTripReminders(ref, force: forced);
    });
  }

  bool _reminderSyncForced = false;

  @override
  void initState() {
    super.initState();
    _lifecycle; // Start listening.
    // Someone with morning reminders: start the local notifications now, so
    // a reminder that opened the app opens its day, and the reminders are
    // brought up to date. Nobody else starts them (see main.dart).
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!await anyTripRemindersOn()) return;
      await NotificationService().startLocal();
      _queueReminderSync(force: true);
    });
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
      // Who goes first — see FirstRunCoordinator. The consent/notice only
      // once a route has been made; until then it waits for the first one
      // (_runAfterRoute). Then, on ads builds, Apple's tracking question —
      // never in the session that just asked consent, and never before the
      // first route.
      final firstRun = FirstRunCoordinator.instance;
      final hasTrip =
          ref.read(userTripsProvider).valueOrNull?.isNotEmpty ?? false;
      // Flow plan 4.3: the privacy prompt is never on the way to the first
      // route; until someone has made one it waits for it (see
      // _runAfterRoute). Measurement stays off until it is answered.
      final hasRoute = await TravellerMilestones.hasMadeRoute();
      if (mounted && context.mounted) {
        if (FirstRunCoordinator.shouldAskConsentAtStartup(
            hasTrip: hasTrip, hasMadeRoute: hasRoute)) {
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
            hasMadeRoute: hasRoute,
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

  /// The map's day was moved to the trip's own day this session (once,
  /// at the start; see [alignMapDayAtStart]).
  bool _mapDayAligned = false;

  /// Watched only until done: the map's trip and the places, then moves
  /// the map's day to the trip's own day.
  void _alignMapDayOnce() {
    if (_mapDayAligned) return;
    final trip = ref.watch(realtimeActiveTripProvider).valueOrNull;
    final rows = ref.watch(savedLocationsProvider).valueOrNull;
    if (trip == null || rows == null) return;
    _mapDayAligned = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) alignMapDayAtStart(ref, trip);
    });
  }

  /// The prompts after a route, while they run (one run at a time).
  Future<void>? _afterRoute;

  /// After a route (flow plan 4.3, "one thing at a time after the first
  /// Optimize"; 4.4, no dialog before the first route): the result card is
  /// answered first, then, one at a time, the privacy question if it was
  /// waiting for the first route, then the paywall (free plan, once per
  /// person). The paywall comes after the result, never over it.
  void _onRouteMade() {
    _afterRoute ??= _runAfterRoute().whenComplete(() => _afterRoute = null);
  }

  Future<void> _runAfterRoute() async {
    // Let the new route be seen first.
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    // What Optimize found, read before the card is answered (answering
    // clears it): the paywall after the first Optimize leads with it.
    final result = ref.read(optimizeResultProvider);
    await _untilResultCardAnswered();
    if (!mounted || !context.mounted) return;

    final firstRun = FirstRunCoordinator.instance;
    var asked = false;
    if (FirstRunCoordinator.shouldAskConsentAfterRoute(
        armed: firstRun.consentArmedForFirstTrip,
        alreadyAsked: firstRun.firstTripConsentAsked)) {
      firstRun.firstTripConsentAsked = true;
      final shown = await _askConsent();
      firstRun.consentShown = firstRun.consentShown || shown;
      asked = shown;
      if (!mounted || !context.mounted) return;
      if (shown) await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    if (!mounted || !context.mounted) return;
    asked = await _maybeShowOptimizeUpsell(result) || asked;
    // Still nothing asked: the morning reminders, once per dated trip.
    if (!asked && mounted && context.mounted) {
      asked = await _maybeOfferReminders();
    }
    // Nothing asked: the reward may take the slot (the map's plan card).
    if (!asked && mounted) {
      ref.read(afterRouteSlotProvider.notifier).state++;
    }
  }

  /// "Remind me on the morning of each day?" (flow plan 4.3, "Account,
  /// prompts and paywall", point 4): after a route on a trip with dates and
  /// a morning still ahead, once per trip, not when VoyZa's notifications
  /// were switched off in Settings. Guests too. True when it was shown.
  Future<bool> _maybeOfferReminders() async {
    final trip = ref.read(realtimeActiveTripProvider).valueOrNull;
    if (trip == null) return false;
    final now = DateTime.now();
    if (!tripRemindersWorthOffering(trip, now)) return false;
    if (ref.read(tripRemindersProvider).contains(trip.id) ||
        await tripRemindersOffered(trip.id) ||
        await NotificationService.isOptedOut()) {
      return false;
    }
    if (!mounted || !context.mounted) return false;
    await markTripRemindersOffered(trip.id);
    final preview = remindersForTrip(
      trip,
      ref.read(savedLocationsProvider).valueOrNull ?? const [],
      now: now,
      plans: ref.read(mapTripDayPlansProvider),
    ).firstOrNull;
    AnalyticsService.instance.remindersOffered();
    if (!mounted || !context.mounted) return false;
    final yes =
        await showRemindersOfferSheet(context, trip: trip, preview: preview);
    if (!mounted || !context.mounted) return true;
    if (yes != true) {
      AnalyticsService.instance
          .remindersAnswered(answer: 'not_now', source: 'offer');
      return true;
    }
    await turnOnTripReminders(context, ref, trip, source: 'offer');
    return true;
  }

  /// "Keep this trip" is on its way (one at a time).
  bool _keepTripBusy = false;

  /// "Keep this trip" (once per phone, signed out): when a place added
  /// takes a trip to three or more.
  void _onPlacesChanged(List<SavedLocation>? before, List<SavedLocation>? now) {
    if (before == null || now == null || _keepTripBusy) return;
    Map<String, int> perTrip(List<SavedLocation> rows) {
      final out = <String, int>{};
      for (final l in rows) {
        final id = l.tripId;
        if (id != null) out[id] = (out[id] ?? 0) + 1;
      }
      return out;
    }

    final signedIn = ref.read(currentUserIdProvider) != null;
    final was = perTrip(before);
    String? tripId;
    for (final e in perTrip(now).entries) {
      if (shouldOfferKeepTrip(
        signedIn: signedIn,
        alreadyShown: false,
        placesBefore: was[e.key] ?? 0,
        placesNow: e.value,
      )) {
        tripId = e.key;
        break;
      }
    }
    if (tripId == null) return;
    _keepTripBusy = true;
    unawaited(_offerKeepTrip(tripId).whenComplete(() => _keepTripBusy = false));
  }

  /// Nothing (sheet, dialog, page) is open over this screen, and no prompt
  /// after a route is running.
  bool get _quietForPrompt =>
      (ModalRoute.of(context)?.isCurrent ?? true) && _afterRoute == null;

  Future<void> _offerKeepTrip(String tripId) async {
    if (await keepTripSheetShown()) return;
    // Let the new place be seen, then wait (up to a minute) until nothing
    // is open over this screen; otherwise the next place added tries again.
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    for (var i = 0; i < 60 && mounted && !_quietForPrompt; i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    if (!mounted || !context.mounted || !_quietForPrompt) return;
    if (ref.read(currentUserIdProvider) != null) return;
    final trip = (ref.read(userTripsProvider).valueOrNull ?? const <Trip>[])
        .where((t) => t.id == tripId)
        .firstOrNull;
    final places = (ref.read(savedLocationsProvider).valueOrNull ?? const [])
        .where((l) => l.tripId == tripId)
        .length;
    if (trip == null || places < 3) return;
    await markKeepTripSheetShown();
    if (!mounted || !context.mounted) return;
    await showKeepTripSheet(context, tripName: trip.name, places: places);
  }

  /// Waits while the card after Optimize is on screen (until "Keep this
  /// route", "Keep my order", its close, or a change that takes it away).
  Future<void> _untilResultCardAnswered() async {
    if (ref.read(optimizeResultProvider) == null) return;
    final answered = Completer<void>();
    final sub =
        ref.listenManual<OptimizeResult?>(optimizeResultProvider, (prev, next) {
      if (next == null && !answered.isCompleted) answered.complete();
    });
    try {
      await answered.future;
    } finally {
      sub.close();
    }
  }

  /// Once per person, after a route by someone without Pro: the paywall
  /// they can close, headed with what they just saw ([result], board
  /// UX-2b). Marked as shown only when it is shown.
  /// True when it was shown.
  Future<bool> _maybeShowOptimizeUpsell(OptimizeResult? result) async {
    if (ref.read(isProProvider)) return false;
    final userId =
        ref.read(currentUserIdProvider) ?? await AnonymousUserService.id;
    final service = OnboardingService.instance;
    if (await service.hasCelebrated(
        userId, OnboardingMilestone.optimizeUpsell)) {
      return false;
    }
    if (!mounted || !context.mounted || ref.read(isProProvider)) return false;
    await service.markCelebrated(userId, OnboardingMilestone.optimizeUpsell);
    AnalyticsService.instance.paywallViewed('first_optimize');
    final moment = await _optimizedDayMoment(result);
    if (!mounted || !context.mounted) return false;
    await showPaywall(context,
        trigger: PaywallTrigger.firstOptimize, moment: moment);
    return true;
  }

  /// The headline's facts after an Optimize: the time saved only when the
  /// day kept the new route ("Keep my order" or Undo save nothing), and
  /// nothing at all when the day is no longer in order.
  Future<PaywallMoment?> _optimizedDayMoment(OptimizeResult? result) async {
    if (result == null) return null;
    try {
      final plan = await ref
          .read(dayPlanRepositoryProvider)
          .get(result.tripId, result.day);
      if (plan == null || !plan.routed) return null;
      final kept = listEquals(plan.stopOrder, result.savedOrder);
      final trip = ref.read(realtimeActiveTripProvider).valueOrNull;
      final start = trip?.id == result.tripId ? trip?.startDate : null;
      final n = start == null ? null : daySpanDays(start, result.day) + 1;
      return OptimizedDayMoment(
        saved: kept ? result.saved : Duration.zero,
        dayNumber: n != null && n >= 1 ? n : null,
      );
    } catch (_) {
      return null;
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
    _lifecycle.dispose();
    _reminderSyncTimer?.cancel();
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
    if (!TripLinkService.instance.hasPending) return;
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
    _alignMapDayOnce();
    // Watch the sync manager so it re-evaluates when connectivity/auth changes,
    // ensuring the realtime subscription is re-established after reconnects.
    ref.watch(syncManagerProvider);

    // A route was made: the prompts that follow it, one at a time (see
    // _onRouteMade). The finished checklist has no dialog of its own any
    // more: the result card is the reward (flow plan, section 2 row 9).
    // The morning reminders follow the places, the trips and the map
    // trip's day orders (dates moved, stops added, a day re-ordered).
    ref.listen(savedLocationsProvider, (prev, next) {
      _queueReminderSync();
      _onPlacesChanged(prev?.valueOrNull, next.valueOrNull);
    });
    ref.listen(userTripsProvider, (_, __) => _queueReminderSync());
    ref.listen(mapTripDayPlansProvider, (_, __) => _queueReminderSync());

    ref.listen<int>(routeMadeTriggerProvider, (prev, next) {
      if (next <= (prev ?? 0)) return;
      _onRouteMade();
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

    // The system bars follow the theme on every tab, not only on screens
    // with an app bar: the white tab bar gets a white navigation bar with
    // dark buttons on Android versions that still colour it.
    final barStyle = Theme.of(context).appBarTheme.systemOverlayStyle;
    final scaffold = Scaffold(
      extendBody: true, // Allows body to extend behind the bottom nav
      // TickerMode per tab: IndexedStack keeps offstage tabs alive but does
      // NOT mute their tickers, so any animation left running on a hidden
      // tab keeps the whole app rendering at vsync (measured: a single
      // hidden spinner held every tab at ~45 fps / ~50 % CPU). Gating here
      // makes that class of bug impossible rather than fixing it per widget.
      // Toasts from the tabs sit above the tab bar, not on it.
      body: ToastClearance(
        bottom: _barHeight,
        child: IndexedStack(
          index: _selectedIndex,
          children: [
            for (var i = 0; i < _widgetOptions.length; i++)
              TickerMode(
                  enabled: i == _selectedIndex, child: _widgetOptions[i]),
          ],
        ),
      ),
      bottomNavigationBar: _buildCustomBottomNavBar(),
    );
    return barStyle == null
        ? scaffold
        : AnnotatedRegion<SystemUiOverlayStyle>(
            value: barStyle, child: scaffold);
  }

  // --- Lines tab bar -------------------------------------------------------
  // A full-width bar in the screen colour with a hairline on top (colour B):
  // icon over a capital label in each slot, the active one blue with a blue
  // bar along its top edge, the others slate (docs/redesign/looks, Lines).

  static const double _barHeight = 58;

  static const List<({IconData icon, String label})> _tabs = [
    (icon: Icons.work_outline, label: 'Trips'),
    (icon: Icons.map_outlined, label: 'Map'),
    (icon: Icons.person_outline_rounded, label: 'You'),
  ];

  Widget _buildCustomBottomNavBar() {
    final p = LinesPalette.of(context);
    // Add system navigation bar height so the tab bar sits above it on all
    // Android versions (gesture nav on Android 10+, 3-button nav on older).
    final bottomInset = MediaQuery.of(context).padding.bottom;

    return Container(
      height: _barHeight + bottomInset,
      padding: EdgeInsets.only(left: 20, right: 20, bottom: bottomInset),
      decoration: BoxDecoration(
        color: p.tabBar,
        border: Border(top: BorderSide(color: p.rule)),
      ),
      child: Row(
        children: [
          for (var i = 0; i < _tabs.length; i++)
            Expanded(child: _buildNavSlot(i)),
        ],
      ),
    );
  }

  Widget _buildNavSlot(int index) {
    final p = LinesPalette.of(context);
    final isSelected = _selectedIndex == index;
    final tab = _tabs[index];
    // Blue when active, slate otherwise (both above 4.5 to 1 on the bar).
    final color = isSelected ? p.actionText : p.quiet;

    return Semantics(
      selected: isSelected,
      button: true,
      label: tab.label,
      child: GestureDetector(
        onTap: () => _onItemTapped(index),
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                color: isSelected ? p.actionLine : Colors.transparent,
                width: 4,
              ),
            ),
          ),
          child: ExcludeSemantics(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(tab.icon, size: 22, color: color),
                const SizedBox(height: 2),
                Text(
                  tab.label.toUpperCase(),
                  style: LinesType.eyebrow(color, size: 15)
                      .copyWith(letterSpacing: 0.9),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
