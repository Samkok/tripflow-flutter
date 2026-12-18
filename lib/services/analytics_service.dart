import 'dart:async';

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

import '../core/measurement_config.dart';
import 'measurement_consent_service.dart';
import 'test_traffic_service.dart';

/// Funnel instrumentation — the master unblock from the marketing plan.
///
/// Without these events the team cannot see where users leak (activation is
/// invisible) and the ad platforms cannot optimize for PAYERS instead of cheap
/// installs. Event names mirror the AARRR funnel exactly:
///   signup → trip_created → place_added → route_optimized (the activation aha)
///   → trial_started → purchase.
///
/// Safe to call from any path: every method is fire-and-forget and never throws.
/// Firebase initializes POST-first-frame (see main.dart), so calls before that
/// are silently dropped rather than crashing the caller — critically, we must
/// NOT touch `FirebaseAnalytics.instance` until the default app exists, because
/// that getter throws synchronously (`core/no-app`) and the throw would escape
/// into flows like signup or post-purchase navigation.
class AnalyticsService {
  AnalyticsService._();
  static final instance = AnalyticsService._();

  /// Tests watch what is fired through this. Never set in the app.
  @visibleForTesting
  static void Function(String name, Map<String, Object>? params)? debugOnFire;

  void _fire(String name, [Map<String, Object>? params]) {
    // Advertising SDKs hear about a short, fixed list of these events, and
    // only while ads measurement is on (see adsEventFor). Independent of
    // Firebase, so it runs before the Firebase guard below. Never throws.
    if (MeasurementConfig.adsMeasurement) {
      MeasurementConsentService.instance.logAdsEvent(name, params);
    }
    // Test devices are labelled on every event (also set as a default
    // parameter once Firebase is up; this covers the moments before).
    if (TestTrafficService.instance.isInternal) {
      params = {
        ...?params,
        TestTrafficService.param: TestTrafficService.value,
      };
    }
    debugOnFire?.call(name, params);
    // `Firebase.apps` never throws; `FirebaseAnalytics.instance` does (before
    // init). Resolve lazily inside the guard + try/catch so nothing escapes.
    if (Firebase.apps.isEmpty) return;
    try {
      unawaited(
        FirebaseAnalytics.instance
            .logEvent(name: name, parameters: params)
            .catchError((Object e) {
          debugPrint('AnalyticsService $name: $e');
        }),
      );
    } catch (e) {
      debugPrint('AnalyticsService $name (pre-init): $e');
    }
  }

  /// A new account was created. [method] = 'email', 'google' or 'apple'.
  void signup(String method) => _fire('signup', {'method': method});

  /// "Continue with Google / Apple" was tapped on the Sign in or Sign up
  /// screen ([source] = login | signup). New accounts then also fire
  /// [signup] with that method.
  void socialSignInTapped(String provider, {required String source}) =>
      _fire('social_sign_in_tapped', {'provider': provider, 'source': source});

  /// A Google / Apple sign-in failed (closing the sheet is not a failure).
  /// [code] is the provider's or Supabase's error name, never a message.
  void socialSignInFailed(String provider, {required String code}) =>
      _fire('social_sign_in_failed', {'provider': provider, 'code': code});

  /// A trip was created (first real activation step). [copied] marks a trip
  /// that came from someone else's shared code or link: it counts the same,
  /// and the marker lets the two be told apart in Firebase. Ad platforms
  /// are told only that a trip was created (see adsEventFor).
  ///
  /// A new trip carries the button it was started from as [source] (see
  /// [TripEntrySource]), so each "create a trip" door can be measured to
  /// the end. Copies always say 'copy'.
  void tripCreated({bool copied = false, String? source}) => _fire(
      'trip_created',
      copied
          ? {'source': 'copy'}
          : source != null
              ? {'source': source}
              : null);

  /// A place was saved. [totalPlaces] feeds the 3–5 "aha" threshold analysis
  /// (approximate — derived from the current in-memory list).
  void placeAdded(int totalPlaces) =>
      _fire('place_added', {'total_places': totalPlaces});

  /// One of Google's own places (a shop, a temple) was tapped on the map
  /// and its sheet opened.
  void mapPlaceTapped() => _fire('map_place_tapped');

  /// A place tapped on the map was added from its sheet (place_added fires
  /// too; this one tells the door).
  void mapPlaceAdded() => _fire('map_place_added');

  /// THE ACTIVATION AHA: a multi-stop route was optimized. [stops] = stop
  /// count; [minutesSaved] = travel time saved vs the user's original order
  /// (0 = no saving or baseline unavailable). Ad platforms are told only
  /// that it happened, once per install, without either number (see
  /// adsEventFor).
  void routeOptimized(int stops, {int minutesSaved = 0}) =>
      _fire('route_optimized', {'stops': stops, 'minutes_saved': minutesSaved});

  /// Auto-plan preview computed and shown (free — the aha before the gate).
  void autoPlanPreviewed(
          {required int stops,
          required int cities,
          required int days,
          required int unscheduled}) =>
      _fire('auto_plan_previewed', {
        'stops': stops,
        'cities': cities,
        'days': days,
        'unscheduled': unscheduled,
      });

  /// Auto-plan applied (Pro): [moved] date writes, [toBucket] parked.
  void autoPlanApplied(
          {required int moved, required int toBucket, int optimizedDays = 0}) =>
      _fire('auto_plan_applied', {
        'moved': moved,
        'to_bucket': toBucket,
        'optimized_days': optimizedDays,
      });

  void autoPlanUndone() => _fire('auto_plan_undone', {});

  /// The >25-stops-per-day dialog redirected into Auto-plan.
  void autoPlanOvercapRedirect(int stops) =>
      _fire('auto_plan_overcap_redirect', {'stops': stops});

  /// A free trial was started.
  void trialStarted(String product) =>
      _fire('trial_started', {'product': product});

  /// A paid purchase completed (no eligible trial). [price]/[currency] come
  /// from the store product so ad-platform ROAS optimization gets real values.
  void purchase(String product, double price, String currency) => _fire(
        'purchase',
        {'product': product, 'value': price, 'currency': currency},
      );

  /// The paywall was shown to the user. [source] identifies the trigger
  /// (e.g. 'place_limit') so funnel analysis can tell gate-driven views
  /// apart from voluntary upgrade taps.
  void paywallViewed(String source) =>
      _fire('paywall_viewed', {'source': source});

  /// The Plan Card dialog was shown (plan-complete moment: every trip day
  /// with places has an optimized route).
  void planCardShown() => _fire('plan_card_shown');

  /// "Almost ready" after an Optimize left one day out of order (board
  /// UX-1c), and its button to put that day in order.
  void tripAlmostReadyShown() => _fire('trip_almost_ready_shown');
  void tripAlmostReadyGo() => _fire('trip_almost_ready_go');

  /// A door on the trip-ready sheet (build step 8): share_plan,
  /// plan_together or export.
  void tripReadyDoor(String door) => _fire('trip_ready_door', {
        'door': switch (door) {
          'sharePlan' => 'share_plan',
          'planTogether' => 'plan_together',
          _ => door,
        }
      });

  /// The Plan Card was shared (the pre-trip social-currency artifact).
  /// Organic — never imported into Google Ads.
  void planCardShared() => _fire('plan_card_shared');

  /// The post-trip recap dialog was shown (T+1..T+3 after a trip ended).
  void tripRecapShown() => _fire('trip_recap_shown');

  /// Share recap on the recap page (build step 8). [source]: trip_card or
  /// auto.
  void recapShared(String source) => _fire('recap_shared', {'source': source});

  /// The post-trip recap card was shared (behavioral residue at the
  /// photo-posting moment). Organic — never imported into Google Ads.
  void tripRecapShared() => _fire('trip_recap_shared');

  /// The referral share sheet was opened. Organic channel — NEVER imported
  /// into Google Ads (see marketing/analytics-events.md).
  void referralShare() => _fire('referral_share');

  /// A referral code was successfully redeemed (client-observed).
  void referralCodeRedeemed() => _fire('referral_code_redeemed');

  /// The referrer noticed a new earned month. [monthsTotal] = trailing-365d
  /// rewarded count at observation time.
  void referralRewardEarned(int monthsTotal) =>
      _fire('referral_reward_earned', {'months_total': monthsTotal});

  /// A referral invite action was taken from a specific surface. [source] =
  /// celebration | post_purchase | home_banner | collab_invite | settings.
  /// Lets us measure share-rate per placement. Organic — never Ads.
  void referralPromptShown(String source) =>
      _fire('referral_prompt_shown', {'source': source});

  /// The before/after route card was shared (share sheet opened). The
  /// artifact that carries the aha outside the app. Organic — never Ads.
  void routeCardShared({required bool anonymous, String format = 'story'}) =>
      _fire('route_card_shared',
          {'anonymous': anonymous ? 'yes' : 'no', 'format': format});

  /// The route card was saved to the photo library instead of shared.
  void routeCardSaved({String format = 'story'}) =>
      _fire('route_card_saved', {'format': format});

  // ── Screens ──────────────────────────────────────────────────────────
  // Flutter draws every screen inside one native view, so Firebase's own
  // screen tracking only ever sees "FlutterViewController" or
  // "MainActivity". Screens and sheets name themselves here instead: the
  // tab at the bottom of a small stack, pushed screens and sheets above it.
  // Leaving one re-reports the screen underneath, so time on screen lands
  // where the person actually is.
  final List<String> _screens = [];

  /// The screen on top, for events that say where something happened.
  String? get currentScreen => _screens.isEmpty ? null : _screens.last;

  /// A bottom tab came forward ('trips', 'map', 'settings').
  void tab(String name) {
    if (_screens.isEmpty) {
      _screens.add(name);
    } else {
      _screens[0] = name;
    }
    if (_screens.length == 1) _logScreen(name);
  }

  /// A screen or sheet opened over the tabs.
  void enter(String name) {
    _screens.add(name);
    _logScreen(name);
  }

  /// That screen or sheet closed.
  void leave(String name) {
    final i = _screens.lastIndexOf(name);
    if (i <= 0) return;
    _screens.removeAt(i);
    if (i == _screens.length) _logScreen(_screens.last);
  }

  @visibleForTesting
  void debugResetScreens() => _screens.clear();

  void _logScreen(String name) {
    final params = TestTrafficService.instance.isInternal
        ? <String, Object>{TestTrafficService.param: TestTrafficService.value}
        : null;
    debugOnFire?.call('screen_view', {'screen_name': name, ...?params});
    if (Firebase.apps.isEmpty) return;
    try {
      unawaited(
        FirebaseAnalytics.instance
            .logScreenView(
                screenName: name, screenClass: name, parameters: params)
            .catchError((Object e) {
          debugPrint('AnalyticsService screen $name: $e');
        }),
      );
    } catch (e) {
      debugPrint('AnalyticsService screen $name (pre-init): $e');
    }
  }

  // ── Paywall ──────────────────────────────────────────────────────────

  /// The paywall closed without a purchase. [source] as in [paywallViewed];
  /// [seconds] on screen.
  void paywallClosed(String source, int seconds) =>
      _fire('paywall_closed', {'source': source, 'seconds': seconds});

  /// A plan was tapped on the paywall.
  void planSelected(String source, String product) =>
      _fire('plan_selected', {'source': source, 'product': product});

  /// The store sheet was dismissed without buying.
  void purchaseCancelled(String source, String product) =>
      _fire('purchase_cancelled', {'source': source, 'product': product});

  /// The store refused or the purchase failed. [code] is the store's error
  /// name (no personal data).
  void purchaseFailed(String source, String product, String code) => _fire(
      'purchase_failed', {'source': source, 'product': product, 'code': code});

  // ── Getting a trip ───────────────────────────────────────────────────

  /// The Trips tab's floating Add trip button opened its menu. What was
  /// picked from it arrives as [createTripTapped] / [copyTripTapped] with
  /// source 'add_trip_menu'; opens minus those = menus closed unused.
  void addTripMenuOpened({required bool hasTrips}) =>
      _fire('add_trip_menu_opened', {'has_trips': hasTrips ? 1 : 0});

  /// A "create a trip" button was tapped. [source]: a [TripEntrySource].
  /// The matching trip_created carries the same source.
  void createTripTapped(String source) =>
      _fire('create_trip_tapped', {'source': source});

  /// A "copy a trip with a code" button was tapped. [source]: a
  /// [TripEntrySource].
  void copyTripTapped(String source) =>
      _fire('copy_trip_tapped', {'source': source});

  // ── Routes ───────────────────────────────────────────────────────────

  /// The map's Clear route button took the drawn route off the map.
  /// [preview]: a point-to-point route from a place's sheet (from your
  /// location, or From / To) rather than a day's optimized route.
  void routeCleared({required bool preview}) =>
      _fire('route_cleared', {'kind': preview ? 'point_to_point' : 'day'});

  // ── On the trip (flow plan, section 5) ───────────────────────────────

  /// [count] stops were marked done at once. [onTripDay]: it happened on
  /// one of the trip's own days. [source] = card, sheet, select, arrival.
  void stopDone(
          {required int count,
          required bool onTripDay,
          required String source}) =>
      _fire('stop_done', {
        'count': count,
        'on_trip_day': onTripDay ? 1 : 0,
        'source': source,
      });

  /// [count] stops lost their done tick (Undo or Unmark).
  void stopUndone(int count) => _fire('stop_undone', {'count': count});

  /// The travel sheet between two stops opened. [source] = map, list.
  void legOpened(String source) => _fire('leg_opened', {'source': source});

  /// Directions were handed to a maps app. [source] = place_sheet, go or
  /// leg_sheet; [app] = google or apple; [from] = me or stop.
  void directionsOpened(
          {required String source,
          required String app,
          required String from}) =>
      _fire('directions_opened', {'source': source, 'app': app, 'from': from});

  /// A stop was stamped on its day (flow plan, "On the trip"): [done] of
  /// [total] stops of the day; [source] = here, card, sheet, arrival.
  void stampShown(
          {required int done, required int total, required String source}) =>
      _fire('stamp_shown', {'done': done, 'total': total, 'source': source});

  /// The morning reminders were offered after a route (flow plan 4.3,
  /// "Account, prompts and paywall", point 4).
  void remindersOffered() => _fire('reminders_offered');

  /// An answer about a trip's morning reminders. [answer] = on, not_now,
  /// blocked (the phone has VoyZa's notifications off) or off; [source] =
  /// offer (after a route) or menu (the trip card's Options).
  void remindersAnswered({required String answer, required String source}) =>
      _fire('reminders_answered', {'answer': answer, 'source': source});

  /// "Keep this trip" was shown to someone signed out whose trip reached
  /// [places] places (once per phone).
  void keepTripOffered(int places) =>
      _fire('keep_trip_offered', {'places': places});

  /// An answer on "Keep this trip": email (went to Create account) or
  /// not_now. Apple and Google taps are social_sign_in_tapped with source
  /// keep_trip.
  void keepTripAnswered(String answer) =>
      _fire('keep_trip_answered', {'answer': answer});

  /// A notification was tapped and opened what it talks about. [type] =
  /// trip_reminder (the morning reminders) or the server push's type
  /// (trip_nudge, collaborator_added, location_added, trip_rollover).
  void notificationOpened(String type) =>
      _fire('notification_opened', {'type': type});

  /// The travel mode of one leg was changed. [mode] = walk, transit, drive,
  /// bike or moto.
  void legModeChanged(String mode) => _fire('leg_mode_changed', {'mode': mode});

  /// Another route option was picked for one leg.
  void legRouteChanged() => _fire('leg_route_changed');

  /// A buddy was asked to plan a trip together. [permission] = write or
  /// read; [result] = added (already had an account) or invited (email).
  void buddyInvited({required String permission, required String result}) =>
      _fire('buddy_invited', {'permission': permission, 'result': result});

  /// One of the Share control's three doors was opened (build step 7).
  /// [door] = plan_together, send_copy or export.
  void shareDoorOpened(String door) =>
      _fire('share_door_opened', {'door': door});

  /// The owner sent a Plan together invite link. [permission] = write or
  /// read (the role whoever joins gets).
  void inviteLinkSent(String permission) =>
      _fire('invite_link_sent', {'permission': permission});

  /// An invite link was opened in the app. [signedIn] = 0 when the person
  /// still has to sign in first.
  void inviteLinkOpened({required bool signedIn}) =>
      _fire('invite_link_opened', {'signed_in': signedIn ? 1 : 0});

  /// Someone joined a trip through an invite link. [result] = joined or
  /// already (the owner, or already on the trip).
  void inviteLinkJoined(String result) =>
      _fire('invite_link_joined', {'result': result});

  /// The map started showing another trip. [source] = where the switch
  /// came from (open_on_map, switch_sheet, ...).
  void mapTripSwitched(String source) =>
      _fire('map_trip_switched', {'source': source});

  /// A stop was dragged to a new place inside its day. [screen] = trip_page
  /// or map; [routed] = the day was a route.
  void dayReordered({required String screen, required bool routed}) =>
      _fire('day_reordered', {'screen': screen, 'routed': routed ? 1 : 0});

  /// A day's order change was undone.
  void dayOrderUndone(String source) =>
      _fire('day_order_undone', {'source': source});

  /// A stop was held in place for Optimize (flow plan, step 4), or let go.
  /// [kind] = first, last, time or none; [screen] = trip_page or map.
  void stopHeld({required String kind, required String screen}) =>
      _fire('stop_held', {'kind': kind, 'screen': screen});

  /// The card after Optimize was answered. [choice] = route (kept the new
  /// route), your_order (went back to the traveller's order) or closed.
  void optimizeChoice(
          {required String choice,
          required String screen,
          required int minutesSaved}) =>
      _fire('optimize_choice', {
        'choice': choice,
        'screen': screen,
        'minutes_saved': minutesSaved,
      });

  /// The trip was exported. [format] = pdf or csv (route cards have their
  /// own events).
  void tripExported(String format) =>
      _fire('trip_exported', {'format': format});

  /// The app was opened on one of a trip's own days. Fired once per trip
  /// per calendar day; [dayNumber] is 1-based.
  void tripDayOpened(int dayNumber) =>
      _fire('trip_day_opened', {'day_number': dayNumber});

  /// THE ACTIVATED TRAVELLER: the first route came in the first session.
  /// Fired once per install (TravellerMilestones).
  void travellerActivated() => _fire('traveller_activated');

  /// THE ON-TRIP TRAVELLER: opened the app on two or more of one trip's
  /// days and marked a stop done there. Fired once per trip.
  void onTripTraveller() => _fire('on_trip_traveller');

  // ── Friction ─────────────────────────────────────────────────────────

  /// A getting-started checklist step was tapped. [step] = createTrip,
  /// addLocations, activateTrip or optimizeRoute.
  void checklistStepTapped(String step) =>
      _fire('checklist_step_tapped', {'step': step});

  /// The trip card's one button (flow plan step 8): [action] is add_place,
  /// sort_into_days, optimize_day, open_map or recap.
  void tripCardAction(String action) =>
      _fire('trip_card_action', {'action': action});

  /// The Celebrations switch on the You tab.
  void celebrationsSwitched(bool on) =>
      _fire('celebrations_switched', {'on': on ? 1 : 0});

  /// A place search came back empty. [surface] says which search; the
  /// query itself is never sent.
  void searchNoResults(String surface) =>
      _fire('search_no_results', {'surface': surface});

  /// The add-place sheet closed. [added] places were saved while it was
  /// open (0 = opened and left); [segment] it was on when closed.
  void addPlaceClosed({required int added, required String segment}) =>
      _fire('add_place_closed', {'added': added, 'segment': segment});

  /// An error message was shown, on [currentScreen]. The message text is
  /// never sent (it can contain trip or place names).
  void errorShown() =>
      _fire('error_shown', {'screen': currentScreen ?? 'unknown'});
}

/// Where a "create a trip" or "copy a trip" tap came from: the `source`
/// parameter of create_trip_tapped, copy_trip_tapped and trip_created.
abstract final class TripEntrySource {
  /// The menu of the Trips tab's floating Add trip button.
  static const addTripMenu = 'add_trip_menu';

  /// The "Plan your first trip" box shown while the trip list is empty.
  static const emptyList = 'empty_list';

  /// The map's Show on the map sheet.
  static const mapSheet = 'map_sheet';

  /// Step 1 of the getting-started checklist.
  static const checklist = 'checklist';
}
