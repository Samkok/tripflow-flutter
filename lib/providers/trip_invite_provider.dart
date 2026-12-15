import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../repositories/trip_invite_repository.dart';
import 'auth_provider.dart';
import 'trip_collaborator_provider.dart';

final tripInviteRepositoryProvider =
    Provider<TripInviteRepository>((ref) => TripInviteRepository());

/// Trips this person is a buddy in whose owner has Pro: adding places
/// there does not use their own free places. Asked again whenever the
/// person's shared trips change (joining, leaving, a change by the owner).
final proOwnerTripIdsProvider = FutureProvider<Set<String>>((ref) async {
  if (ref.watch(currentUserIdProvider) == null) return const {};
  await ref.watch(sharedTripsProvider.future);
  return ref.watch(tripInviteRepositoryProvider).proOwnerTripIds();
});

/// The known answer so far; empty while it loads or offline.
final proOwnerTripIdsNowProvider = Provider<Set<String>>(
    (ref) => ref.watch(proOwnerTripIdsProvider).valueOrNull ?? const {});
