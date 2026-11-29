import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/trip.dart';
import '../services/anonymous_user_service.dart';
import '../services/onboarding_service.dart';
import 'auth_provider.dart';
import 'local_active_trip_provider.dart';

/// The four getting-started steps, in order.
enum ChecklistStep { createTrip, addLocations, activateTrip, optimizeRoute }

/// Checklist steps that another screen finishes: trip details opens Add
/// place, the map opens Plan. [suggestOptimize] is the hand-on after
/// "Open it on the map": the map offers Optimize in a message instead of
/// opening Plan over the pins the person just came to see.
enum ChecklistGuide { addLocations, optimizeRoute, suggestOptimize }

/// Cross-screen guide bus. Set by a checklist tap, consumed by the screen
/// that owns the action. Offstage IndexedStack tabs
/// must use watch-and-compare, not ref.listen (see riverpod-offstage-listen).
final checklistGuideRequestProvider =
    StateProvider<ChecklistGuide?>((_) => null);

/// Bumped once when the 4th step completes → MainScreen shows the
/// celebration dialog.
final checklistCelebrationTrigger = StateProvider<int>((_) => 0);

class ChecklistState {
  final Set<ChecklistStep> done;
  final bool loaded;
  final bool celebrated;

  /// User opted out (skip button), or joined via a trip invite — their aha
  /// is the shared trip, not building one. Hides every checklist surface.
  final bool skipped;

  /// Highest location count reported for any single trip (badge shows n/3).
  final int locCount;

  const ChecklistState({
    this.done = const {},
    this.loaded = false,
    this.celebrated = false,
    this.skipped = false,
    this.locCount = 0,
  });

  bool isDone(ChecklistStep s) => done.contains(s);
  bool get isComplete => done.length == ChecklistStep.values.length;
  double get progress => done.length / ChecklistStep.values.length;

  /// Steps unlock in order: 2 and 3 open once a trip exists; 4 needs a trip
  /// on the map (its spotlight targets the map sheet, which only renders
  /// with one). A step that's already done never needs its guide.
  bool isEnabled(ChecklistStep s) {
    if (isDone(s)) return false;
    switch (s) {
      case ChecklistStep.createTrip:
        return true;
      case ChecklistStep.addLocations:
      case ChecklistStep.activateTrip:
        return isDone(ChecklistStep.createTrip);
      case ChecklistStep.optimizeRoute:
        return isDone(ChecklistStep.activateTrip);
    }
  }

  ChecklistState copyWith({
    Set<ChecklistStep>? done,
    bool? loaded,
    bool? celebrated,
    bool? skipped,
    int? locCount,
  }) =>
      ChecklistState(
        done: done ?? this.done,
        loaded: loaded ?? this.loaded,
        celebrated: celebrated ?? this.celebrated,
        skipped: skipped ?? this.skipped,
        locCount: locCount ?? this.locCount,
      );
}

class ChecklistNotifier extends StateNotifier<ChecklistState> {
  ChecklistNotifier(this._ref) : super(const ChecklistState()) {
    _load();
  }

  final Ref _ref;
  String? _userId;

  // Reconciliation calls that arrive before _load() finishes are stashed
  // and replayed right after it. Without this, an early trips emission was
  // silently dropped ("user has trips but 'Create a trip' is unchecked") —
  // the derive raced the async prefs load and lost.
  List<Trip>? _pendingDeriveTrips;
  int _pendingLocCount = 0;

  Future<String> _resolveUserId() async =>
      _ref.read(currentUserIdProvider) ?? await AnonymousUserService.id;

  String _key(ChecklistStep s, String uid) => 'checklist_${s.name}_$uid';

  Future<void> _load() async {
    try {
      _userId = await _resolveUserId();
      final prefs = await SharedPreferences.getInstance();
      final done = <ChecklistStep>{
        for (final s in ChecklistStep.values)
          if (prefs.getBool(_key(s, _userId!)) ?? false) s,
      };
      // The checklist teaches the HUMAN, not the account: steps finished on
      // this device as a guest stay finished after signing in. Union the
      // anonymous id's flags so the list never pops back up post-auth.
      final anonId = await AnonymousUserService.id;
      if (anonId != _userId) {
        for (final s in ChecklistStep.values) {
          if (prefs.getBool(_key(s, anonId)) ?? false) {
            if (done.add(s)) {
              await prefs.setBool(_key(s, _userId!), true);
            }
          }
        }
      }
      // First optimize predates the checklist as a milestone — honor it.
      if (!done.contains(ChecklistStep.optimizeRoute) &&
          await OnboardingService.instance
              .hasCelebrated(_userId!, OnboardingMilestone.firstOptimize)) {
        done.add(ChecklistStep.optimizeRoute);
        await prefs.setBool(_key(ChecklistStep.optimizeRoute, _userId!), true);
      }
      // Celebrated-as-guest carries over too — the same person should
      // never be celebrated twice, and a carried-over complete list is
      // silenced rather than re-celebrated.
      var celebrated =
          (prefs.getBool('checklist_celebrated_${_userId!}') ?? false) ||
              (prefs.getBool('checklist_celebrated_$anonId') ?? false);
      if (done.length == ChecklistStep.values.length && !celebrated) {
        celebrated = true;
      }
      if (celebrated) {
        await prefs.setBool('checklist_celebrated_${_userId!}', true);
      }
      final skipped =
          (prefs.getBool('checklist_skipped_${_userId!}') ?? false) ||
              (prefs.getBool('checklist_skipped_$anonId') ?? false);
      if (!mounted) return;
      state = state.copyWith(
          done: done, loaded: true, celebrated: celebrated, skipped: skipped);

      // Replay reconciliation that arrived while we were still loading.
      final pendingTrips = _pendingDeriveTrips;
      _pendingDeriveTrips = null;
      if (pendingTrips != null) await deriveFromTrips(pendingTrips);
      if (_pendingLocCount > 0) {
        final pendingCount = _pendingLocCount;
        _pendingLocCount = 0;
        await reportTripLocationCount(pendingCount, silent: true);
      }
    } catch (e) {
      debugPrint('ChecklistNotifier: load failed: $e');
      if (mounted) state = state.copyWith(loaded: true);
    }
  }

  /// Idempotent. Persists, and fires the celebration exactly once when the
  /// set becomes complete.
  ///
  /// [silent] marks are RECONCILIATION — the system noticing work the user
  /// already did (on this device pre-feature, or on another device), not a
  /// step just performed. If a silent mark completes the set, the list is
  /// acknowledged without the seal celebration — same rule as a
  /// complete-at-load list. Celebrating a background sync would read as a
  /// random popup, which is exactly the inconsistency it used to cause.
  Future<void> mark(ChecklistStep step, {bool silent = false}) async {
    if (state.isDone(step)) return;
    final done = {...state.done, step};
    state = state.copyWith(done: done);
    try {
      final uid = _userId ?? await _resolveUserId();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_key(step, uid), true);

      if (state.isComplete && !state.celebrated && !state.skipped) {
        state = state.copyWith(celebrated: true);
        await prefs.setBool('checklist_celebrated_$uid', true);
        if (!silent) {
          // The checklist celebration REPLACES the generic first-optimize
          // one when they'd land on the same moment — two stacked dialogs
          // is spam.
          await OnboardingService.instance
              .markCelebrated(uid, OnboardingMilestone.firstOptimize);
          _ref.read(checklistCelebrationTrigger.notifier).state++;
        }
      }
    } catch (e) {
      debugPrint('ChecklistNotifier: mark($step) failed: $e');
    }
  }

  /// Opt out — via the Skip button, or automatically when the user joined
  /// through a trip invite. Persisted per identity; steps keep recording
  /// silently underneath (no celebration) in case analytics ever care.
  Future<void> skip() async {
    if (state.skipped) return;
    state = state.copyWith(skipped: true, celebrated: true);
    try {
      final uid = _userId ?? await _resolveUserId();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('checklist_skipped_$uid', true);
      await prefs.setBool('checklist_celebrated_$uid', true);
    } catch (e) {
      debugPrint('ChecklistNotifier: skip failed: $e');
    }
  }

  /// Derivation from data already on screen — makes the checklist truthful
  /// for users who did steps before the feature existed (or outside the
  /// guided path). Called by trip_screen whenever trips or locations load.
  /// Always silent: reconciliation never pops the celebration.
  Future<void> deriveFromTrips(List<Trip> trips) async {
    if (trips.isEmpty) return;
    if (!state.loaded) {
      _pendingDeriveTrips = trips; // replayed at the end of _load()
      return;
    }
    await mark(ChecklistStep.createTrip, silent: true);
    // Step 3 is "a trip is on the map"; the device-local map trip is the
    // only truth for that (the server's is_active column is never written
    // by the client any more).
    if (_ref.read(localActiveTripIdProvider) != null) {
      await mark(ChecklistStep.activateTrip, silent: true);
    }
  }

  /// Screens that know a trip's location count report it here (trip details
  /// list live, home reconciliation). Reaching 3 completes step 2. Live
  /// paths keep the default (celebration allowed); reconciliation passes
  /// [silent].
  Future<void> reportTripLocationCount(int count, {bool silent = false}) async {
    if (!state.loaded) {
      if (count > _pendingLocCount) _pendingLocCount = count;
      return;
    }
    if (count > state.locCount) {
      state = state.copyWith(locCount: count);
    }
    // Mirrors TripBottomSheet.ahaThreshold (2): the step completes exactly
    // when Optimize unlocks, so the checklist never asks for more places
    // than the aha needs.
    if (count >= 2) await mark(ChecklistStep.addLocations, silent: silent);
  }
}

final checklistProvider =
    StateNotifierProvider<ChecklistNotifier, ChecklistState>((ref) {
  // Rebuild per identity: guests and each account track their own list.
  ref.watch(currentUserIdProvider);
  return ChecklistNotifier(ref);
});
