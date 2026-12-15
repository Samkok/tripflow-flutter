import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/trip.dart';
import '../services/supabase_service.dart';
import '../services/time_saved_ledger_service.dart';
import '../utils/passport.dart';
import 'auth_provider.dart';
import 'location_provider.dart';
import 'onboarding_checklist_provider.dart';
import 'trip_collaborator_provider.dart';
import 'user_trip_provider.dart';

/// Bumped when Optimize credits the time-saved ledger, so the passport
/// (and the recap) read the new total.
final timeSavedVersionProvider = StateProvider<int>((ref) => 0);

/// Lifetime time saved on this phone.
final lifetimeTimeSavedProvider = FutureProvider<Duration>((ref) {
  ref.watch(timeSavedVersionProvider);
  return TimeSavedLedgerService.instance.total();
});

/// Test seam and the one server question the passport asks: does anyone
/// else sit on one of the caller's own trips? (Trips the caller joined are
/// known from [sharedTripsProvider].)
final ownTripsHaveBuddyProvider = FutureProvider<bool>((ref) async {
  final me = ref.watch(currentUserIdProvider);
  if (me == null) return false;
  try {
    final rows = await SupabaseService.instance.client
        .from('trip_collaborators')
        .select('id')
        .neq('user_id', me)
        .limit(1);
    return (rows as List).isNotEmpty;
  } on PostgrestException {
    return false;
  } catch (_) {
    return false;
  }
});

/// Every trip the passport reads: the caller's own (a guest's local ones)
/// and the ones they joined.
final passportTripsProvider = Provider<List<Trip>>((ref) {
  final own = ref.watch(userTripsProvider).valueOrNull ?? const <Trip>[];
  final shared = ref.watch(sharedTripsProvider).valueOrNull ??
      const <Map<String, dynamic>>[];
  final seen = {for (final t in own) t.id};
  return [
    ...own,
    for (final row in shared)
      if (row['trips'] case final Map<String, dynamic> json)
        if (_tripOrNull(json) case final Trip t)
          if (seen.add(t.id)) t,
  ];
});

Trip? _tripOrNull(Map<String, dynamic> json) {
  try {
    return Trip.fromJson(json);
  } catch (_) {
    return null;
  }
}

/// The traveller's passport (the You tab, the recap's last line).
final passportProvider = Provider<Passport>((ref) {
  final trips = ref.watch(passportTripsProvider);
  final places = ref.watch(savedLocationsProvider).valueOrNull ?? const [];
  final saved =
      ref.watch(lifetimeTimeSavedProvider).valueOrNull ?? Duration.zero;
  final optimized = ref.watch(
      checklistProvider.select((s) => s.isDone(ChecklistStep.optimizeRoute)));
  final joined =
      (ref.watch(sharedTripsProvider).valueOrNull ?? const []).isNotEmpty;
  final buddyOnOwn = ref.watch(ownTripsHaveBuddyProvider).valueOrNull ?? false;
  return buildPassport(
    trips: trips,
    places: places,
    saved: saved,
    hasRoute: optimized || saved > Duration.zero,
    hasBuddy: joined || buddyOnOwn,
    now: DateTime.now(),
  );
});
