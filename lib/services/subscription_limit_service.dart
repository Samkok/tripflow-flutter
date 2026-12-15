import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../providers/location_provider.dart';
import '../providers/subscription_provider.dart';
import '../providers/trip_invite_provider.dart';
import '../screens/paywall_screen.dart';
import 'analytics_service.dart';
import '../models/saved_location.dart';

/// Gate for adding places. The free plan holds [freePlaceAllowance] places
/// the person added themselves, across all their trips; removing one frees
/// its slot. Past that, adding needs VoyZa Pro ("Pro" includes the store
/// trial, so one isPro check covers both).
///
/// History: 10 free places, then none from 2026-11-10 (paywall on the first
/// add), then 5 from 2026-11-29 so people can plan a day and see Optimize
/// before they are asked to pay. Referral bonus slots stay retired.
///
/// The rule follows the PERSON ADDING: a Pro member can add to anyone's
/// trip they may edit; a free member uses their own 5. One exception (build
/// step 7): in a trip whose OWNER has Pro, every buddy adds without the
/// limit, and places there don't use their free ones
/// ([proOwnerTripIdsProvider]).
///
/// Not counted: creating trips, the one free copy of a shared trip, and
/// everything done with places that already exist (reorder, move, schedule,
/// optimize, mark done, share). Copying places to another day and
/// duplicating a trip with its places do count. The Terms (Subscriptions
/// section) say the same in words; change both together.
class SubscriptionLimitService {
  final WidgetRef _ref;

  SubscriptionLimitService(this._ref);

  /// Places the free plan holds.
  static const freePlaceAllowance = 5;

  /// Test seam: stands in for the paywall route.
  @visibleForTesting
  static Future<bool> Function(BuildContext context)? paywallOverride;

  /// The one decision, for doors that only have a context: true when the
  /// person is Pro, adds to [tripId] whose owner has Pro, has room for
  /// [count] more free places, or became Pro at the paywall just now.
  static Future<bool> ensureCanAdd(BuildContext context,
      {int count = 1, String? tripId}) async {
    final container = ProviderScope.containerOf(context, listen: false);
    if (container.read(isProProvider)) return true;
    final proOwned = await _proOwnerTrips(container);
    if (tripId != null && proOwned.contains(tripId)) return true;
    if (!context.mounted) return false;
    final left = freePlacesLeft(
      container.read(savedLocationsProvider).valueOrNull,
      container.read(currentUserIdProvider),
      unlimitedTripIds: proOwned,
    );
    if (count <= left) return true;
    AnalyticsService.instance.paywallViewed('place_limit');
    final override = paywallOverride;
    if (override != null) return override(context);
    return await showPaywall(context, trigger: PaywallTrigger.placeLimit);
  }

  /// The trips with a Pro owner, waiting briefly for the first answer so a
  /// buddy's add right after launch isn't stopped by a list still loading.
  static Future<Set<String>> _proOwnerTrips(ProviderContainer c) async {
    final now = c.read(proOwnerTripIdsProvider);
    if (now.hasValue) return now.value!;
    try {
      return await c
          .read(proOwnerTripIdsProvider.future)
          .timeout(const Duration(seconds: 3));
    } catch (_) {
      return const {};
    }
  }

  /// True when adding a NEW place to [tripId] may proceed; false when the
  /// free places are used up and the paywall was dismissed without
  /// subscribing.
  Future<bool> canAddPlace(BuildContext context, {String? tripId}) async =>
      await canAddPlaces(context, 1, tripId: tripId) == 1;

  /// Batch variant (nearby picker, duplicate, copy to another day): ONE
  /// decision — and at most one paywall — for the whole selection. Returns
  /// [count] when the adds may proceed, else 0 (all or nothing).
  Future<int> canAddPlaces(BuildContext context, int count,
      {String? tripId}) async {
    if (count <= 0) return 0;
    if (_ref.read(isProProvider)) return count;
    if (!context.mounted) return 0;
    return await ensureCanAdd(context, count: count, tripId: tripId)
        ? count
        : 0;
  }

  /// Free places still open for [userId] given the saved [rows] (null while
  /// they load: counted as none used). Signed-out guests own every row.
  /// Places in [unlimitedTripIds] (trips whose owner has Pro) don't count.
  static int freePlacesLeft(List<SavedLocation>? rows, String? userId,
      {Set<String> unlimitedTripIds = const {}}) {
    final all = (rows ?? const <SavedLocation>[])
        .where((l) => !unlimitedTripIds.contains(l.tripId));
    final used = userId == null
        ? all.length
        : all.where((l) => countsAsOwnPlace(l, userId)).length;
    return math.max(0, freePlaceAllowance - used);
  }

  /// Live count of places the current user created themselves. Anonymous
  /// users have no collaborator rows, so the raw count is already correct;
  /// authenticated rows are stamped with the creator's id on write. Places
  /// HANDED OVER from a member who left (see SavedLocation.handedOver) are
  /// the owner's now but were never added by them.
  static int ownPlaceCount(WidgetRef ref) {
    final all = ref.read(savedLocationsProvider).asData?.value ?? const [];
    final userId = ref.read(currentUserIdProvider);
    if (userId == null) return all.length;
    return all.where((l) => countsAsOwnPlace(l, userId)).length;
  }

  static bool countsAsOwnPlace(SavedLocation l, String userId) =>
      l.userId == userId && !l.handedOver;
}

/// Free places left for the person using the app; null for Pro (no limit).
final freePlacesLeftProvider = Provider<int?>((ref) {
  if (ref.watch(isProProvider)) return null;
  return SubscriptionLimitService.freePlacesLeft(
    ref.watch(savedLocationsProvider).valueOrNull,
    ref.watch(currentUserIdProvider),
    unlimitedTripIds: ref.watch(proOwnerTripIdsNowProvider),
  );
});

/// The same for adding to one trip: null (no limit) too when the trip's
/// owner has Pro. Watched by the add-place sheet's header.
final freePlacesLeftForTripProvider =
    Provider.family<int?, String?>((ref, tripId) {
  if (tripId != null &&
      ref.watch(proOwnerTripIdsNowProvider).contains(tripId)) {
    return null;
  }
  return ref.watch(freePlacesLeftProvider);
});

final subscriptionLimitServiceProvider =
    Provider.family<SubscriptionLimitService, WidgetRef>(
        (ref, widgetRef) => SubscriptionLimitService(widgetRef));
