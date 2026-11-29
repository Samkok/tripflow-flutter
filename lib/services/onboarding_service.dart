import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Milestones that get a one-time celebration or prompt. Stored per-user in
/// SharedPreferences via [OnboardingService.markCelebrated].
enum OnboardingMilestone {
  firstTrip,
  firstOptimize,
  firstPlace,
  optimizeUpsell
}

/// Activation-milestone bookkeeping: each milestone is celebrated once.
///
/// Private ctor, singleton, SharedPreferences, every method swallows errors
/// and fails closed. Keys are per-user (`<base>_v1_<userId>`), so a second
/// account on the same device gets its own celebrations, while sign-out and
/// sign-in on the same account never repeat them. Guests use the persistent
/// anonymous device UUID as their user id.
class OnboardingService {
  OnboardingService._();
  static final instance = OnboardingService._();

  static String _milestoneKey(OnboardingMilestone m) => switch (m) {
        OnboardingMilestone.firstTrip => 'celebrated_first_trip_v1',
        OnboardingMilestone.firstOptimize => 'celebrated_first_optimize_v1',
        OnboardingMilestone.firstPlace => 'toasted_first_place_v1',
        // The paywall after a free user's first Optimize (2026-11-29).
        OnboardingMilestone.optimizeUpsell => 'shown_optimize_upsell_v1',
      };

  String _key(String base, String userId) => '${base}_$userId';

  /// True when [milestone] was already celebrated for [userId]. Fails closed
  /// (true) so a prefs error can never double-fire a celebration.
  Future<bool> hasCelebrated(
      String userId, OnboardingMilestone milestone) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_key(_milestoneKey(milestone), userId)) ?? false;
    } catch (e) {
      debugPrint('OnboardingService.hasCelebrated: $e');
      return true;
    }
  }

  Future<void> markCelebrated(
      String userId, OnboardingMilestone milestone) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_key(_milestoneKey(milestone), userId), true);
    } catch (e) {
      debugPrint('OnboardingService.markCelebrated: $e');
    }
  }
}
